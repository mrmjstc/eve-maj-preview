//! Choosing which of a folder's logs to use for a character: the newest few to read headers from, each channel's newest, and whether a new one is theirs; no I/O.
const std = @import("std");
const alert_rules = @import("alert_rules.zig");
const lines = @import("lines.zig");

const RuleSet = alert_rules.RuleSet;

/// A character's time in the game, whose channel logs all start with it or later.
pub const Session = struct {
    character_name: []const u8,
    /// The character's.
    id: []const u8,
    /// See lines.logFileTimestamp.
    started_at: u64,
};

pub const ChannelLog = struct {
    session: *const Session,
    /// In the arena it was offered with.
    channel: []const u8,
    /// In the arena it was offered with.
    path: []const u8,
    timestamp: u64,
};

/// Which of a folder's logs to look for.
pub const LogKind = union(enum) {
    gamelog,
    local,
    /// A channel these rules follow.
    channel: *const RuleSet,

    fn includes(self: LogKind, name: []const u8) bool {
        return switch (self) {
            .gamelog => true,
            .local => std.mem.startsWith(u8, name, lines.LOCAL_FILE_PREFIX),
            .channel => |rules| if (lines.channelFile(name)) |file| rules.followsChannel(file.channel) else false,
        };
    }
};

/// The files created in a log folder since it was last rescanned, so characters none of them belongs to aren't looked up again.
pub const NewLogs = struct {
    /// Owned, each name too; freed in deinit.
    names: std.ArrayList([]const u8) = .empty,
    /// Whether `names` has every new file; if not, any character may have one.
    is_complete: bool = false,

    pub fn deinit(self: *NewLogs, allocator: std.mem.Allocator) void {
        for (self.names.items) |name| allocator.free(name);
        self.names.deinit(allocator);
    }

    /// `id`: the character's; null while it's unknown, when any character's log, of any kind, may lead to it.
    pub fn mayHaveOneOf(self: *const NewLogs, id: ?[]const u8, kind: LogKind) bool {
        if (!self.is_complete) return true;
        for (self.names.items) |name| {
            const file_id = lines.characterIdFromFileName(name) orelse continue;
            const known_id = id orelse return true;
            if (std.mem.eql(u8, file_id, known_id) and kind.includes(name)) return true;
        }
        return false;
    }
};

/// The newest `capacity` names offered, newest first, so a huge folder is never sorted or opened wholesale.
pub fn NewestNames(comptime capacity: usize) type {
    return struct {
        candidates: [capacity]Candidate = undefined,
        count: usize = 0,

        const Self = @This();

        pub const Candidate = struct {
            timestamp: u64,
            /// Owned; freed in deinit.
            name: []u8,
        };

        pub fn deinit(self: *Self, allocator: std.mem.Allocator) void {
            for (self.items()) |candidate| allocator.free(candidate.name);
            self.count = 0;
        }

        /// Whether a name with `timestamp` would be kept, so one that wouldn't isn't copied.
        pub fn wants(self: *const Self, timestamp: u64) bool {
            return self.count < capacity or timestamp > self.candidates[capacity - 1].timestamp;
        }

        /// Copies `name` in, dropping the oldest when full; does nothing unless `wants(timestamp)`.
        pub fn offer(self: *Self, allocator: std.mem.Allocator, timestamp: u64, name: []const u8) !void {
            if (!self.wants(timestamp)) return;
            const owned = try allocator.dupe(u8, name);
            if (self.count == capacity) {
                self.count -= 1;
                allocator.free(self.candidates[self.count].name);
            }
            var i = self.count;
            while (i > 0 and self.candidates[i - 1].timestamp < timestamp) : (i -= 1) self.candidates[i] = self.candidates[i - 1];
            self.candidates[i] = .{ .timestamp = timestamp, .name = owned };
            self.count += 1;
        }

        pub fn items(self: *const Self) []const Candidate {
            return self.candidates[0..self.count];
        }
    };
}

/// Keeps `name` in `dir` if it's the newest log of a channel `rules` follow in one of `sessions`.
/// `logs`: searched linearly, as a session has a few dozen at most; it and what it keeps are in `arena`.
pub fn offerChannelLog(arena: std.mem.Allocator, logs: *std.ArrayList(ChannelLog), sessions: []const Session, rules: *const RuleSet, dir: []const u8, name: []const u8) !void {
    const file = lines.channelFile(name) orelse return;
    const id = lines.characterIdFromFileName(name) orelse return;
    const session = for (sessions) |*session| {
        if (std.mem.eql(u8, session.id, id)) break session;
    } else return;
    if (file.timestamp < session.started_at) return;
    if (std.mem.eql(u8, file.channel, lines.LOCAL_CHANNEL) or !rules.followsChannel(file.channel)) return;

    for (logs.items) |*kept| {
        if (kept.session != session or !std.mem.eql(u8, kept.channel, file.channel)) continue;
        if (file.timestamp <= kept.timestamp) return;
        kept.path = try std.Io.Dir.path.join(arena, &.{ dir, name });
        kept.timestamp = file.timestamp;
        return;
    }

    try logs.append(arena, .{
        .session = session,
        .channel = try arena.dupe(u8, file.channel),
        .path = try std.Io.Dir.path.join(arena, &.{ dir, name }),
        .timestamp = file.timestamp,
    });
}

/// A wildcard for every channel log `sessions` may have, of which there's at least one.
/// `today`: a lines.logDate.
pub fn channelLogPattern(buffer: []u8, sessions: []const Session, today: u64) ![]const u8 {
    // Quicker to list than a date, but only one character's.
    if (sessions.len == 1) return try std.mem.print(buffer, "*_{s}.txt", .{sessions[0].id});
    // Today can come first, if the clock was set back since a session began.
    var first = today;
    var last = today;
    for (sessions) |session| {
        const date = lines.dateOfTimestamp(session.started_at);
        first = @min(first, date);
        last = @max(last, date);
    }
    // Down to the leading digits every date between them shares.
    while (first != last) {
        first /= 10;
        last /= 10;
    }
    return if (first == 0) "*.txt" else try std.mem.print(buffer, "*_{d}*.txt", .{first});
}

const testing = std.testing;

test "newest names keep the newest few, newest first, whatever order they come in" {
    var newest: NewestNames(3) = .{};
    defer newest.deinit(testing.allocator);
    const offered = [_]struct { u64, []const u8 }{ .{ 20, "b" }, .{ 50, "e" }, .{ 10, "a" }, .{ 40, "d" }, .{ 30, "c" } };
    for (offered) |entry| try newest.offer(testing.allocator, entry[0], entry[1]);

    const expected = [_][]const u8{ "e", "d", "c" };
    try testing.expectEqual(expected.len, newest.items().len);
    for (expected, newest.items()) |name, candidate| try testing.expectEqualStrings(name, candidate.name);
}

test "full newest names don't want a name older than all they hold" {
    var newest: NewestNames(2) = .{};
    defer newest.deinit(testing.allocator);
    try newest.offer(testing.allocator, 20, "b");
    try testing.expect(newest.wants(5));
    try newest.offer(testing.allocator, 30, "c");
    try testing.expect(!newest.wants(20));
    try testing.expect(newest.wants(25));
}

test "a name as new as the oldest kept one doesn't push it out" {
    var newest: NewestNames(1) = .{};
    defer newest.deinit(testing.allocator);
    try newest.offer(testing.allocator, 20, "first");
    try newest.offer(testing.allocator, 20, "second");
    try testing.expectEqualStrings("first", newest.items()[0].name);
}

test "each session keeps the newest log of every channel its rules follow" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var rules: RuleSet = try .init(testing.allocator, &.{.{ .channels = "Corp, Intel*" }}, &.{});
    defer rules.deinit();
    const sessions = [_]Session{
        .{ .character_name = "Alpha", .id = "90000001", .started_at = 20261231_180000 },
        .{ .character_name = "Bravo", .id = "90000002", .started_at = 20261231_190000 },
    };
    const names = [_][]const u8{
        "Corp_20261231_180000_90000001.txt",
        "Corp_20261231_200000_90000001.txt",
        "Corp_20261231_190500_90000001.txt",
        "Intel North_20261231_180001_90000001.txt",
        "Corp_20261231_190000_90000002.txt",
        // From before Bravo's session, a channel no rule follows, a character not asked for, Local, and no channel's.
        "Intel North_20261231_185959_90000002.txt",
        "Fleet_20261231_190000_90000002.txt",
        "Corp_20261231_200000_90000003.txt",
        "Local_20261231_190000_90000002.txt",
        "20261231_190000_90000002.txt",
    };
    var logs: std.ArrayList(ChannelLog) = .empty;
    for (names) |name| try offerChannelLog(arena, &logs, &sessions, &rules, "logs", name);

    const expected = [_]struct { []const u8, []const u8 }{
        .{ "Alpha", "Corp_20261231_200000_90000001.txt" },
        .{ "Alpha", "Intel North_20261231_180001_90000001.txt" },
        .{ "Bravo", "Corp_20261231_190000_90000002.txt" },
    };
    try testing.expectEqual(expected.len, logs.items.len);
    for (expected, logs.items) |wanted, kept| {
        try testing.expectEqualStrings(wanted[0], kept.session.character_name);
        try testing.expect(std.mem.endsWith(u8, kept.path, wanted[1]));
    }
}

test "channel logs are listed by ID for one character and by date for more" {
    var buffer: [64]u8 = undefined;
    const late: Session = .{ .character_name = "Alpha", .id = "90000001", .started_at = 20261231_180000 };
    const early: Session = .{ .character_name = "Bravo", .id = "90000002", .started_at = 20261229_090000 };
    try testing.expectEqualStrings("*_90000001.txt", try channelLogPattern(&buffer, &.{late}, 20261231));
    try testing.expectEqualStrings("*_20261231*.txt", try channelLogPattern(&buffer, &.{ late, late }, 20261231));
    try testing.expectEqualStrings("*_202612*.txt", try channelLogPattern(&buffer, &.{ late, early }, 20261231));
    // Across a new year, and with a clock set back since the sessions began.
    try testing.expectEqualStrings("*_202*.txt", try channelLogPattern(&buffer, &.{ late, early }, 20270101));
    try testing.expectEqualStrings("*_202612*.txt", try channelLogPattern(&buffer, &.{ late, early }, 20261220));
}

test "a new log is looked up only for the character whose ID it ends in, or for one whose ID is unknown" {
    var names = [_][]const u8{ "20261231_180000_90000001.txt", "20261231_175900.txt" };
    const new_logs: NewLogs = .{ .names = .fromOwnedSlice(&names), .is_complete = true };
    try testing.expect(new_logs.mayHaveOneOf("90000001", .gamelog));
    try testing.expect(!new_logs.mayHaveOneOf("90000002", .gamelog));
    try testing.expect(new_logs.mayHaveOneOf(null, .gamelog));
}

test "a new chatlog matters only as a Local log or one of a channel the rules follow" {
    var rules: RuleSet = try .init(testing.allocator, &.{.{ .channels = "Intel*" }}, &.{});
    defer rules.deinit();
    var names = [_][]const u8{ "Local_20261231_180000_90000001.txt", "Corp_20261231_180000_90000002.txt", "Intel North_20261231_180000_90000003.txt" };
    const new_logs: NewLogs = .{ .names = .fromOwnedSlice(&names), .is_complete = true };
    try testing.expect(new_logs.mayHaveOneOf("90000001", .local));
    try testing.expect(!new_logs.mayHaveOneOf("90000001", .{ .channel = &rules }));
    try testing.expect(!new_logs.mayHaveOneOf("90000002", .local));
    try testing.expect(!new_logs.mayHaveOneOf("90000002", .{ .channel = &rules }));
    try testing.expect(new_logs.mayHaveOneOf("90000003", .{ .channel = &rules }));
}

test "a log named without an ID is no character's" {
    var names = [_][]const u8{"20261231_175900.txt"};
    const new_logs: NewLogs = .{ .names = .fromOwnedSlice(&names), .is_complete = true };
    try testing.expect(!new_logs.mayHaveOneOf(null, .gamelog));
}

test "when some new logs weren't named, any character may have one" {
    const new_logs: NewLogs = .{};
    try testing.expect(new_logs.mayHaveOneOf("90000001", .local));
}
