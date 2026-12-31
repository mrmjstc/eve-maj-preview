//! Finding a character's newest logs among possibly tens of thousands, and noticing new ones.
const std = @import("std");
const folder_watch = @import("../platform/folder_watch.zig");
const matching_files = @import("../platform/matching_files.zig");
const alert_rules = @import("alert_rules.zig");
const lines = @import("lines.zig");
const utf16 = @import("utf16.zig");
const log_choice = @import("log_choice.zig");
const character_ids_mod = @import("character_ids.zig");
const log = @import("../log.zig");

const ChannelLog = log_choice.ChannelLog;
const LogKind = log_choice.LogKind;
const NewLogs = log_choice.NewLogs;
const Session = log_choice.Session;
const RuleSet = alert_rules.RuleSet;
const CharacterIds = character_ids_mod.CharacterIds;
const FolderWatch = folder_watch.FolderWatch;
const MatchingFiles = matching_files.MatchingFiles;
const slog = log.Scoped("chatlog");

/// Files checked by header when a character's ID isn't cached; a live character's log is always among the newest.
const MAX_HEADER_CHECKS = 64;

/// The files created in each folder since it was last rescanned, or null for none; free with deinit.
pub const Changes = struct {
    chatlogs: ?NewLogs = null,
    gamelogs: ?NewLogs = null,

    pub fn deinit(self: *Changes, allocator: std.mem.Allocator) void {
        if (self.chatlogs) |*chatlogs| chatlogs.deinit(allocator);
        if (self.gamelogs) |*gamelogs| gamelogs.deinit(allocator);
        self.* = .{};
    }

    pub fn hasAny(self: *const Changes) bool {
        return self.chatlogs != null or self.gamelogs != null;
    }

    /// For logs that may be new to the app without being new files, so every character's chatlogs are looked up.
    pub fn expectAnyChatlog(self: *Changes) void {
        if (self.chatlogs) |*chatlogs| chatlogs.is_complete = false else self.chatlogs = .{};
    }
};

pub const LogFinder = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    /// Owned; freed in deinit.
    chatlog_dir: []const u8,
    /// Owned; freed in deinit.
    gamelog_dir: []const u8,
    /// Borrowed; outlives the finder.
    character_ids: ?*CharacterIds,
    chatlog_watcher: ?FolderWatch,
    gamelog_watcher: ?FolderWatch,
    /// Set when the watch starts late; rearm then skips it once, so a log made during its catch-up rescan stays signalled.
    is_chatlog_watch_new: bool = false,
    /// See is_chatlog_watch_new.
    is_gamelog_watch_new: bool = false,

    pub fn init(allocator: std.mem.Allocator, io: std.Io, chatlog_dir: []const u8, gamelog_dir: []const u8, character_ids: ?*CharacterIds) !LogFinder {
        if (!std.unicode.utf8ValidateSlice(chatlog_dir) or !std.unicode.utf8ValidateSlice(gamelog_dir)) {
            slog.err("Failed to watch log folders: a path contains invalid UTF-8", .{});
            return error.InvalidUtf8;
        }
        const owned_chatlog_dir = try allocator.dupe(u8, chatlog_dir);
        errdefer allocator.free(owned_chatlog_dir);
        const owned_gamelog_dir = try allocator.dupe(u8, gamelog_dir);
        const finder: LogFinder = .{
            .allocator = allocator,
            .io = io,
            .chatlog_dir = owned_chatlog_dir,
            .gamelog_dir = owned_gamelog_dir,
            .character_ids = character_ids,
            .chatlog_watcher = .open(allocator, chatlog_dir),
            .gamelog_watcher = .open(allocator, gamelog_dir),
        };
        if (finder.chatlog_watcher == null) slog.warn("Failed to watch '{s}', retrying until it exists", .{chatlog_dir});
        if (finder.gamelog_watcher == null) slog.warn("Failed to watch '{s}', retrying until it exists", .{gamelog_dir});
        return finder;
    }

    pub fn deinit(self: *LogFinder) void {
        if (self.chatlog_watcher) |*watcher| watcher.close();
        if (self.gamelog_watcher) |*watcher| watcher.close();
        self.allocator.free(self.chatlog_dir);
        self.allocator.free(self.gamelog_dir);
    }

    /// Without waiting; a folder whose watch only just started counts as changed, for logs made while it wasn't watched.
    pub fn changes(self: *LogFinder) Changes {
        return .{
            .chatlogs = self.newLogs(&self.chatlog_watcher, &self.is_chatlog_watch_new, self.chatlog_dir),
            .gamelogs = self.newLogs(&self.gamelog_watcher, &self.is_gamelog_watch_new, self.gamelog_dir),
        };
    }

    fn newLogs(self: *const LogFinder, watcher: *?FolderWatch, is_new: *bool, dir: []const u8) ?NewLogs {
        if (watcher.*) |*watch| {
            if (!watch.hasChanged()) return null;
            var new_logs: NewLogs = .{};
            new_logs.is_complete = watch.addCreated(self.allocator, &new_logs.names) catch |err| blk: {
                slog.warn("Failed to read which logs are new in '{s}', looking for every character's: {}", .{ dir, err });
                break :blk false;
            };
            return new_logs;
        }
        watcher.* = FolderWatch.open(self.allocator, dir) orelse return null;
        is_new.* = true;
        slog.info("Watching '{s}' for new logs", .{dir});
        return .{};
    }

    /// Whether `new_logs` may hold one of this character's.
    pub fn mayHaveNew(self: *const LogFinder, new_logs: *const NewLogs, character_name: []const u8, kind: LogKind) bool {
        const id = self.cachedId(self.allocator, character_name);
        defer if (id) |owned| self.allocator.free(owned);
        return new_logs.mayHaveOneOf(id, kind);
    }

    /// Resumes watching the folders in `done`, once their changes have been rescanned.
    pub fn rearm(self: *LogFinder, done: *const Changes) void {
        if (done.chatlogs != null) rewatch(&self.chatlog_watcher, &self.is_chatlog_watch_new, self.chatlog_dir);
        if (done.gamelogs != null) rewatch(&self.gamelog_watcher, &self.is_gamelog_watch_new, self.gamelog_dir);
    }

    /// Owned by the caller.
    pub fn find(self: *const LogFinder, character_name: []const u8, is_chatlog: bool) ?[]u8 {
        const dir = if (is_chatlog) self.chatlog_dir else self.gamelog_dir;
        if (self.cachedId(self.allocator, character_name)) |id| {
            defer self.allocator.free(id);
            if (self.findById(dir, is_chatlog, id)) |path| return path;
            // Stale: the cached ID matched nothing.
        }
        return self.findByHeader(dir, is_chatlog, character_name);
    }

    /// The session `local_log_name` began, with the ID in `arena`; null while the character's ID is unknown.
    pub fn sessionOf(self: *const LogFinder, arena: std.mem.Allocator, character_name: []const u8, local_log_name: []const u8) ?Session {
        const started_at = lines.logFileTimestamp(local_log_name, true);
        if (started_at == 0) return null;
        const id = self.cachedId(arena, character_name) orelse return null;
        return .{ .character_name = character_name, .id = id, .started_at = started_at };
    }

    /// The newest log of each channel `rules` follow, from each session on, so one left long ago isn't followed; in `arena`, borrowing `sessions`.
    pub fn findChannels(self: *const LogFinder, arena: std.mem.Allocator, sessions: []const Session, rules: *const RuleSet) []const ChannelLog {
        if (sessions.len == 0) return &.{};
        const now_seconds = std.math.lossyCast(u64, std.Io.Timestamp.now(self.io, .real).toSeconds());
        var pattern_buffer: [64]u8 = undefined;
        const pattern = log_choice.channelLogPattern(&pattern_buffer, sessions, lines.logDate(now_seconds)) catch |err| {
            slog.warn("Failed to build the channel log search: {}", .{err});
            return &.{};
        };

        var files = MatchingFiles.open(self.allocator, self.io, self.chatlog_dir, pattern) orelse return &.{};
        defer files.close();
        var logs: std.ArrayList(ChannelLog) = .empty;
        while (files.next()) |name| {
            log_choice.offerChannelLog(arena, &logs, sessions, rules, self.chatlog_dir, name) catch |err| {
                slog.warn("Failed to remember the channel log '{s}': {}", .{ name, err });
            };
        }
        return logs.items;
    }

    /// Allocated with `allocator`.
    fn cachedId(self: *const LogFinder, allocator: std.mem.Allocator, character_name: []const u8) ?[]const u8 {
        const ids = self.character_ids orelse return null;
        return ids.get(allocator, character_name) catch |err| {
            slog.warn("Failed to look up cached character ID for '{s}': {}", .{ character_name, err });
            return null;
        };
    }

    /// Lists only this ID's files, then keeps the newest.
    fn findById(self: *const LogFinder, dir: []const u8, is_chatlog: bool, id: []const u8) ?[]u8 {
        var pattern_buffer: [64]u8 = undefined;
        const pattern = std.mem.print(&pattern_buffer, "{s}*_{s}.txt", .{ if (is_chatlog) lines.LOCAL_FILE_PREFIX else "", id }) catch |err| {
            slog.warn("Failed to build log search for character ID '{s}': {}", .{ id, err });
            return null;
        };

        var best_timestamp: u64 = 0;
        var best_buffer: [matching_files.MAX_NAME_LENGTH]u8 = undefined;
        var best: []const u8 = "";

        var files = MatchingFiles.open(self.allocator, self.io, dir, pattern) orelse return null;
        defer files.close();
        while (files.next()) |name| {
            if (!is_chatlog and std.mem.startsWith(u8, name, lines.LOCAL_FILE_PREFIX)) continue;
            const file_id = lines.characterIdFromFileName(name) orelse continue;
            if (!std.mem.eql(u8, file_id, id)) continue;
            const timestamp = lines.logFileTimestamp(name, is_chatlog);
            if (timestamp <= best_timestamp) continue;
            best_timestamp = timestamp;
            @memcpy(best_buffer[0..name.len], name);
            best = best_buffer[0..name.len];
        }

        if (best.len == 0) return null;
        return self.joinPath(dir, best);
    }

    fn findByHeader(self: *const LogFinder, dir: []const u8, is_chatlog: bool, character_name: []const u8) ?[]u8 {
        var newest: log_choice.NewestNames(MAX_HEADER_CHECKS) = .{};
        defer newest.deinit(self.allocator);

        var files = MatchingFiles.open(self.allocator, self.io, dir, if (is_chatlog) lines.LOCAL_FILE_PREFIX ++ "*.txt" else "*.txt") orelse return null;
        defer files.close();
        while (files.next()) |name| {
            if (!is_chatlog and std.mem.startsWith(u8, name, lines.LOCAL_FILE_PREFIX)) continue;
            // A client launch writes an ID-less gamelog with no listener, so it can never match.
            if (!is_chatlog and lines.characterIdFromFileName(name) == null) continue;
            const timestamp = lines.logFileTimestamp(name, is_chatlog);
            if (timestamp == 0) continue;
            newest.offer(self.allocator, timestamp, name) catch |err| {
                slog.warn("Failed to copy log candidate name '{s}': {}", .{ name, err });
            };
        }

        for (newest.items()) |candidate| {
            const path = self.joinPath(dir, candidate.name) orelse continue;
            if (self.isListener(path, is_chatlog, character_name)) {
                if (lines.characterIdFromFileName(candidate.name)) |id| self.cacheId(character_name, id);
                return path;
            }
            self.allocator.free(path);
        }
        return null;
    }

    fn cacheId(self: *const LogFinder, character_name: []const u8, id: []const u8) void {
        const ids = self.character_ids orelse return;
        ids.put(character_name, id) catch |err| {
            slog.warn("Failed to cache character ID for '{s}': {}", .{ character_name, err });
        };
    }

    fn isListener(self: *const LogFinder, path: []const u8, is_chatlog: bool, character_name: []const u8) bool {
        const file = std.Io.Dir.cwd().openFile(self.io, path, .{}) catch |err| {
            slog.warn("Failed to open '{s}' to read its listener: {}", .{ path, err });
            return false;
        };
        defer file.close(self.io);

        var header: [512]u8 = undefined;
        const bytes_read = file.readPositionalAll(self.io, &header, 0) catch |err| {
            slog.warn("Failed to read the header of '{s}': {}", .{ path, err });
            return false;
        };

        var units: [header.len / 2]u16 = undefined;
        var decoded: [units.len * 3]u8 = undefined;
        const text = if (is_chatlog) (utf16.decodeInto(&units, &decoded, header[0..bytes_read]) orelse return false) else header[0..bytes_read];
        const listener = lines.listenerName(text) orelse return false;
        return std.mem.eql(u8, listener, character_name);
    }

    fn joinPath(self: *const LogFinder, dir: []const u8, name: []const u8) ?[]u8 {
        return std.Io.Dir.path.join(self.allocator, &.{ dir, name }) catch |err| {
            slog.warn("Failed to build path for log file '{s}': {}", .{ name, err });
            return null;
        };
    }
};

/// Drops a watch that can't be rearmed, e.g. its folder was deleted, so newLogs starts a new one once the folder exists again.
fn rewatch(watcher: *?FolderWatch, is_new: *bool, dir: []const u8) void {
    if (is_new.*) {
        is_new.* = false;
        return;
    }
    const watch = if (watcher.*) |*active| active else return;
    if (watch.rearm()) return;
    watch.close();
    watcher.* = null;
    slog.warn("Failed to keep watching '{s}', retrying until it exists", .{dir});
}
