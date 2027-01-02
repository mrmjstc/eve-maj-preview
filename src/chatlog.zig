//! Follows each logged-in character's chatlog and gamelog on a worker thread, and hands what they say to the main thread.
const std = @import("std");
const mailbox_mod = @import("platform/mailbox.zig");
const tracker = @import("activity/tracker.zig");
const scout = @import("clients/scout.zig");
const config = @import("config.zig");
const character_ids_mod = @import("chatlog/character_ids.zig");
const lines = @import("chatlog/lines.zig");
const tail = @import("chatlog/tail.zig");
const discovery = @import("chatlog/discovery.zig");
const log_choice = @import("chatlog/log_choice.zig");
const queue = @import("chatlog/queue.zig");
const interpret = @import("chatlog/interpret.zig");
const threads = @import("util/threads.zig");
const events = @import("events.zig");
const log = @import("log.zig");

const CharacterIds = character_ids_mod.CharacterIds;
const LogFile = tail.LogFile;
const slog = log.Scoped("chatlog");

/// Per worker loop, so a rescan of many characters doesn't keep commands waiting.
const RESCAN_BUDGET_NS = 100 * std.time.ns_per_ms;

/// What the worker found since the last drain, for the main thread to route to the clients; free with deinit and the monitor's allocator.
pub const Findings = struct {
    system_updates: std.ArrayList(queue.SystemUpdate) = .empty,
    notifications: std.ArrayList(queue.NotificationEvent) = .empty,
    session_starts: std.ArrayList(queue.SessionStart) = .empty,
    intel_sightings: std.ArrayList(queue.IntelSighting) = .empty,

    pub fn deinit(self: *Findings, allocator: std.mem.Allocator) void {
        freeAll(queue.SystemUpdate, allocator, &self.system_updates);
        freeAll(queue.NotificationEvent, allocator, &self.notifications);
        freeAll(queue.SessionStart, allocator, &self.session_starts);
        freeAll(queue.IntelSighting, allocator, &self.intel_sightings);
    }

    pub fn isEmpty(self: *const Findings) bool {
        return self.system_updates.items.len == 0 and self.notifications.items.len == 0 and self.session_starts.items.len == 0 and self.intel_sightings.items.len == 0;
    }
};

/// A worker Monitor.pauseWorker stopped, for the caller to start again.
pub const PausedWorker = struct {
    monitor: *Monitor,

    /// Logs its own failure.
    pub fn resumeWorker(self: PausedWorker) void {
        self.monitor.startWorkerThread() catch |err| {
            slog.err("Failed to restart the chatlog worker after pausing it: {}", .{err});
        };
    }
};

pub const Monitor = struct {
    /// Thread-safe, as both threads allocate from it.
    allocator: std.mem.Allocator,
    /// Set by create and never changed, so both threads read it unlocked.
    io: std.Io,
    /// Worker only, but for its folder paths, which never change after init.
    finder: discovery.LogFinder,
    /// Borrowed, outliving the monitor; shared by both threads, as it locks its own map.
    character_ids: ?*CharacterIds,
    /// Worker only, but for its set functions, which run only while the worker is stopped.
    interpreter: interpret.Interpreter,
    /// Set with the interpreter's alert rules; the worker clears it once it has followed the channels they name.
    has_stale_channels: bool = false,
    /// Read by the worker; set by applySettings only while it's stopped.
    idle_poll_threshold: u32 = 20,
    /// Read by the worker; set by applySettings only while it's stopped.
    max_poll_multiplier: u8 = 8,
    /// Read by the worker; set by applySettings only while it's stopped.
    poll_interval_ms: u32 = 50,

    /// Main thread only.
    worker_thread: ?std.Thread = null,
    /// Set by the main thread to stop the worker, which clears it as it stops.
    should_exit: std.atomic.Value(bool) = .init(false),
    /// Set by the main thread to stop the worker or hand it a command; reset by the worker as it wakes.
    wake_event: std.Io.Event = .unset,
    /// Posted chatlog_findings once the worker queues findings, so they show before the next tick.
    mailbox: ?mailbox_mod.Mailbox,
    /// Worker only: a worker-to-main queue was pushed to since the last post.
    has_unposted_findings: bool = false,
    /// Set by the worker as it posts and cleared by drain, so one post covers everything until the main thread takes it.
    is_post_pending: std.atomic.Value(bool) = .init(false),
    /// Main thread to worker; each queue locks itself.
    commands: queue.Queue(queue.Command),
    /// Worker to main thread.
    system_updates: queue.Queue(queue.SystemUpdate),
    /// Worker to main thread.
    notifications: queue.Queue(queue.NotificationEvent),
    /// Worker to main thread.
    session_starts: queue.Queue(queue.SessionStart),
    /// Worker to main thread.
    intel_sightings: queue.Queue(queue.IntelSighting),

    /// Main thread only: characters added and not yet removed, so each is sent to the worker once.
    requested: std.StringHashMapUnmanaged(void),

    /// Worker only.
    log_files: std.ArrayList(LogFile) = .empty,
    /// Worker only.
    poll_count: usize = 0,
    /// Set as the followed logs, the alert rules or the poll interval change; the worker clears it by giving the logs their turns again.
    has_stale_turns: bool = false,
    /// Worker only.
    monitored_paths: std.StringHashMapUnmanaged(void),
    /// Worker only: every added character, including ones with no logs yet, so folder changes keep looking for them.
    wanted: std.StringHashMapUnmanaged(void),
    /// Worker only: which logs are new, for a rescan in progress.
    rescan_changes: discovery.Changes = .{},
    /// Worker only: the characters a rescan in progress still has to check.
    rescan_names: std.ArrayList([]u8) = .empty,
    /// Worker only.
    rescan_index: usize = 0,

    const LineHandler = struct {
        monitor: *Monitor,
        file: *LogFile,

        pub fn onLine(self: LineHandler, line: []const u8) void {
            const trimmed = std.mem.trim(u8, line, " \r\t");
            if (trimmed.len > 0) self.monitor.interpreter.interpret(self.file, trimmed, .now());
        }

        pub fn onLongLine(self: LineHandler, line_length: usize) void {
            interpret.Interpreter.warnLongLine(self.file, line_length);
        }
    };

    /// `mailbox`: see the field; null leaves findings for the tick alone.
    pub fn create(allocator: std.mem.Allocator, io: std.Io, chatlog_config: *const config.Chatlog, global_settings: ?*config.Global, character_ids: ?*CharacterIds, mailbox: ?mailbox_mod.Mailbox) !*Monitor {
        const monitor = try allocator.create(Monitor);
        errdefer allocator.destroy(monitor);
        monitor.* = .{
            .allocator = allocator,
            .io = io,
            .mailbox = mailbox,
            .finder = try .init(allocator, io, chatlog_config.chatlog_dir, chatlog_config.gamelog_dir, character_ids),
            .character_ids = character_ids,
            .interpreter = .{
                .allocator = allocator,
                .outbox = .{
                    .system_updates = &monitor.system_updates,
                    .notifications = &monitor.notifications,
                    .intel_sightings = &monitor.intel_sightings,
                },
                .own_characters = &monitor.wanted,
                .global_settings = global_settings,
            },
            .commands = .init(allocator, io),
            .system_updates = .init(allocator, io),
            .notifications = .init(allocator, io),
            .session_starts = .init(allocator, io),
            .intel_sightings = .init(allocator, io),
            .requested = .empty,
            .monitored_paths = .empty,
            .wanted = .empty,
        };
        monitor.system_updates.pushed = &monitor.has_unposted_findings;
        monitor.notifications.pushed = &monitor.has_unposted_findings;
        monitor.session_starts.pushed = &monitor.has_unposted_findings;
        monitor.intel_sightings.pushed = &monitor.has_unposted_findings;
        monitor.applySettings(chatlog_config);
        return monitor;
    }

    pub fn destroy(self: *Monitor) void {
        self.stopWorkerThread();
        self.commands.deinit();
        self.system_updates.deinit();
        self.notifications.deinit();
        self.session_starts.deinit();
        self.intel_sightings.deinit();
        freeKeys(self.allocator, &self.requested);
        freeKeys(self.allocator, &self.wanted);
        freeKeys(self.allocator, &self.monitored_paths);
        self.clearRescanNames();
        self.rescan_names.deinit(self.allocator);
        self.rescan_changes.deinit(self.allocator);
        self.finder.deinit();
        for (self.log_files.items) |*file| file.deinit(self.allocator, self.io);
        self.log_files.deinit(self.allocator);
        self.interpreter.deinit();
        self.allocator.destroy(self);
    }

    /// Whether this monitor already watches what `chatlog_config` asks for, so a reload can keep it and its scan state.
    pub fn runsWith(self: *const Monitor, chatlog_config: *const config.Chatlog) bool {
        return chatlog_config.enabled and
            std.mem.eql(u8, chatlog_config.chatlog_dir, self.finder.chatlog_dir) and
            std.mem.eql(u8, chatlog_config.gamelog_dir, self.finder.gamelog_dir);
    }

    /// The polling settings a profile reload can change without rebuilding the monitor; only while the worker is stopped.
    pub fn applySettings(self: *Monitor, chatlog_config: *const config.Chatlog) void {
        if (!self.isWorkerStopped("polling settings")) return;
        self.idle_poll_threshold = chatlog_config.idle_poll_threshold;
        self.max_poll_multiplier = chatlog_config.max_poll_multiplier;
        self.poll_interval_ms = chatlog_config.poll_interval_ms;
        self.has_stale_turns = true;
    }

    /// The profile's chat-alert rules and Taking Damage weapon filter; only while the worker is stopped.
    pub fn applyProfile(self: *Monitor, settings: *const config.Config) void {
        if (!self.isWorkerStopped("chat alerts and weapon filter")) return;
        self.interpreter.setDamageAlertExcludedWeapons(settings.combat.damage_alert_excluded_weapons);
        if (!self.interpreter.setChatAlerts(settings.chat_alerts.items, settings.characters.items)) return;
        self.has_stale_channels = true;
        self.has_stale_turns = true;
    }

    /// Borrows the trackers; only while the worker is stopped.
    pub fn setTrackers(self: *Monitor, combat: ?*tracker.CombatTracker, mining: ?*tracker.MiningTracker, bounty: ?*tracker.BountyTracker) void {
        if (!self.isWorkerStopped("trackers")) return;
        self.interpreter.setTrackers(combat, mining, bounty);
    }

    /// Logs rather than asserts when it's running, so a misordered call costs a setting instead of the app.
    pub fn isWorkerStopped(self: *const Monitor, setting: []const u8) bool {
        if (self.worker_thread == null) return true;
        slog.err("Failed to change chatlog {s}: the worker thread is running", .{setting});
        return false;
    }

    /// Pauses the worker; what it follows, and any rescan in progress, carry on when it's started again.
    pub fn stopWorkerThread(self: *Monitor) void {
        const thread = self.worker_thread orelse return;
        _ = self.should_exit.swap(true, .acq_rel);
        self.wake_event.set(self.io);
        thread.join();
        self.worker_thread = null;
    }

    pub fn startWorkerThread(self: *Monitor) !void {
        if (self.worker_thread != null) return error.AlreadyRunning;
        self.wake_event.reset();
        self.worker_thread = try threads.spawn(workerMain, .{self});
    }

    /// Stops the worker while the main thread changes what it reads; null if it wasn't running.
    pub fn pauseWorker(self: *Monitor) ?PausedWorker {
        if (self.worker_thread == null) return null;
        self.stopWorkerThread();
        return .{ .monitor = self };
    }

    /// Main thread only.
    pub fn addCharacter(self: *Monitor, character_name: []const u8) !void {
        if (scout.isGenericCharacterName(character_name) or self.requested.contains(character_name)) return;
        const key = try self.allocator.dupe(u8, character_name);
        errdefer self.allocator.free(key);
        try self.queueCommand(.{ .add_character = try self.allocator.dupe(u8, character_name) });
        try self.requested.put(self.allocator, key, {});
        slog.debug("Queued character for worker: {s}", .{character_name});
    }

    /// Main thread only: backfills each character's ID from its existing logs without following them, unlike addCharacter.
    pub fn resolveCharacterIds(self: *Monitor, characters: []const config.Character) void {
        for (characters) |character| self.resolveCharacterId(character.name) catch |err| {
            slog.warn("Failed to queue ID backfill for '{s}': {}", .{ character.name, err });
        };
    }

    pub fn update(self: *Monitor, scout_result: *const scout.UpdateResult) !void {
        for (scout_result.closed_windows.items) |closed| try self.removeCharacter(closed.character_name);
        for (scout_result.name_changes.items) |change| {
            if (scout.isGenericCharacterName(change.new_name) and !scout.isGenericCharacterName(change.old_name)) {
                try self.removeCharacter(change.old_name);
            }
        }
        for (scout_result.windows) |window| {
            if (window.is_eve_client) try self.addCharacter(window.character_name);
        }
    }

    /// Takes what the worker has found since the last call; a queue that fails to drain keeps its events for the next one.
    pub fn drain(self: *Monitor) Findings {
        // Before draining, so findings queued meanwhile are posted again.
        self.is_post_pending.store(false, .release);
        var findings: Findings = .{};
        drainLogged(queue.SystemUpdate, &self.system_updates, &findings.system_updates, "system updates");
        drainLogged(queue.NotificationEvent, &self.notifications, &findings.notifications, "notifications");
        drainLogged(queue.SessionStart, &self.session_starts, &findings.session_starts, "session starts");
        drainLogged(queue.IntelSighting, &self.intel_sightings, &findings.intel_sightings, "intel sightings");
        return findings;
    }

    fn freeKeys(allocator: std.mem.Allocator, map: *std.StringHashMapUnmanaged(void)) void {
        var keys = map.keyIterator();
        while (keys.next()) |key| allocator.free(key.*);
        map.deinit(allocator);
    }

    fn removeCharacter(self: *Monitor, character_name: []const u8) !void {
        if (!self.requested.contains(character_name)) return;
        // Queued first, so a failed push leaves the character still requested, matching what the worker follows.
        try self.queueCommand(.{ .remove_character = try self.allocator.dupe(u8, character_name) });
        const entry = self.requested.fetchRemove(character_name) orelse return;
        self.allocator.free(entry.key);
    }

    fn resolveCharacterId(self: *Monitor, character_name: []const u8) !void {
        try self.queueCommand(.{ .resolve_character_id = try self.allocator.dupe(u8, character_name) });
    }

    /// Wakes the worker, which sleeps while it has nothing to follow.
    fn queueCommand(self: *Monitor, command: queue.Command) !void {
        try self.commands.push(command);
        self.wake_event.set(self.io);
    }

    fn workerMain(self: *Monitor) void {
        slog.info("Chatlog worker thread started (TID: {})", .{std.Thread.getCurrentId()});
        var loop_count: u64 = 0;
        // Swapped here and in stopWorkerThread, since a plain load could run before sleep's reset, which would then drop the stop's wake.
        while (!self.should_exit.swap(false, .acq_rel)) : (loop_count += 1) {
            self.processCommands() catch |err| slog.err("Failed to process worker commands: {}", .{err});
            self.pollLogFiles();
            self.rescanForNewLogs() catch |err| slog.err("Failed to rescan for new logs: {}", .{err});
            self.postFindings();
            self.sleep();
        }
        slog.info("Chatlog worker thread exiting (processed {} loops)", .{loop_count});
    }

    /// Until woken, or for a poll interval while there are logs to follow.
    fn sleep(self: *Monitor) void {
        const timeout: std.Io.Timeout = if (self.isIdle()) .none else .{ .duration = .{ .raw = .fromMilliseconds(self.poll_interval_ms), .clock = .awake } };
        self.wake_event.waitTimeout(self.io, timeout) catch |err| switch (err) {
            error.Timeout => {},
            error.Canceled => slog.debug("Chatlog worker's wait was canceled", .{}),
        };
        // Before the loop drains the commands, so a wake for one queued after this isn't lost.
        self.wake_event.reset();
    }

    fn postFindings(self: *Monitor) void {
        if (!self.has_unposted_findings) return;
        self.has_unposted_findings = false;
        const mailbox = self.mailbox orelse return;
        if (self.is_post_pending.swap(true, .acq_rel)) return;
        events.AppEvent.post(.chatlog_findings, mailbox) catch |err| {
            self.is_post_pending.store(false, .release);
            slog.debug("Failed to wake the main thread for new chatlog findings, leaving them for the next tick: {}", .{err});
        };
    }

    /// Worker only; with no characters, folder changes have no one to find logs for.
    fn isIdle(self: *const Monitor) bool {
        return self.wanted.count() == 0 and self.log_files.items.len == 0;
    }

    fn processCommands(self: *Monitor) !void {
        var commands: std.ArrayList(queue.Command) = .empty;
        defer freeAll(queue.Command, self.allocator, &commands);
        try self.commands.drain(&commands);

        for (commands.items) |command| switch (command) {
            .add_character => |name| self.follow(name),
            .remove_character => |name| self.unfollow(name),
            .resolve_character_id => |name| self.resolveId(name),
        };

        // Shown before the channels are looked for, which can take longer than all of the above.
        self.postFindings();
        var added: std.ArrayList([]const u8) = .empty;
        defer added.deinit(self.allocator);
        for (commands.items) |command| switch (command) {
            .add_character => |name| try added.append(self.allocator, name),
            .remove_character, .resolve_character_id => {},
        };
        self.followChannels(added.items);
    }

    fn follow(self: *Monitor, character_name: []const u8) void {
        slog.debug("Worker: Add character {s}", .{character_name});
        self.want(character_name);
        self.followNewestLog(character_name, true);
        self.followNewestLog(character_name, false);
    }

    fn want(self: *Monitor, character_name: []const u8) void {
        if (self.wanted.contains(character_name)) return;
        const owned = self.allocator.dupe(u8, character_name) catch |err| {
            slog.err("Failed to remember '{s}' to watch for its logs: {}", .{ character_name, err });
            return;
        };
        self.wanted.put(self.allocator, owned, {}) catch |err| {
            slog.err("Failed to remember '{s}' to watch for its logs: {}", .{ character_name, err });
            self.allocator.free(owned);
        };
    }

    fn followNewestLog(self: *Monitor, character_name: []const u8, is_chatlog: bool) void {
        const path = self.finder.find(character_name, is_chatlog) orelse return;
        defer self.allocator.free(path);
        self.addLogFile(path, character_name, if (is_chatlog) lines.LOCAL_CHANNEL else "", is_chatlog) catch |err| {
            slog.err("Failed to follow {s} '{s}' for '{s}': {}", .{ if (is_chatlog) "chatlog" else "gamelog", path, character_name, err });
        };
    }

    /// For the characters whose Local log is followed, which dates their session: EVE opens a character's channel logs as it opens Local.
    fn followChannels(self: *Monitor, character_names: []const []const u8) void {
        const rules = self.interpreter.alertRules() orelse return;
        if (rules.rules.len == 0) return;

        var arena_state: std.heap.ArenaAllocator = .init(self.allocator);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        var sessions: std.ArrayList(log_choice.Session) = .empty;
        for (character_names) |name| {
            const local_path = self.followedLogPath(name, true) orelse continue;
            const session = self.finder.sessionOf(arena, name, std.Io.Dir.path.basename(local_path)) orelse continue;
            sessions.append(arena, session) catch |err| {
                slog.err("Failed to look for the channels of '{s}': {}", .{ name, err });
            };
        }
        for (self.finder.findChannels(arena, sessions.items, rules)) |channel_log| {
            const character_name = channel_log.session.character_name;
            self.addLogFile(channel_log.path, character_name, channel_log.channel, true) catch |err| {
                slog.err("Failed to follow channel '{s}' for '{s}': {}", .{ channel_log.channel, character_name, err });
            };
        }
    }

    /// The character's Local log, or its gamelog; borrows from the followed log.
    fn followedLogPath(self: *const Monitor, character_name: []const u8, is_chatlog: bool) ?[]const u8 {
        for (self.log_files.items) |*file| {
            if (file.is_chatlog == is_chatlog and !file.isChannelLog() and std.mem.eql(u8, file.character_name, character_name)) return file.path;
        }
        return null;
    }

    /// Whether `new_logs` may hold a character's newer Local log or gamelog; any may be the first of one with none, whose cached ID could be out of date.
    fn mayHaveNewer(self: *const Monitor, new_logs: *const log_choice.NewLogs, character_name: []const u8, is_chatlog: bool) bool {
        if (self.followedLogPath(character_name, is_chatlog) == null) return true;
        return self.finder.mayHaveNew(new_logs, character_name, if (is_chatlog) .local else .gamelog);
    }

    /// After the rules change, as nothing else lets go of a channel that's still written to.
    fn dropUnfollowedChannels(self: *Monitor) void {
        var index = self.log_files.items.len;
        while (index > 0) {
            index -= 1;
            const file = &self.log_files.items[index];
            if (!file.isChannelLog()) continue;
            if (self.interpreter.alertRules()) |rules| {
                if (rules.followsChannel(file.channel_name)) continue;
            }
            slog.info("Stopped monitoring channel '{s}' for {s}", .{ file.channel_name, file.character_name });
            self.dropLogFile(index);
        }
    }

    fn unfollow(self: *Monitor, character_name: []const u8) void {
        slog.debug("Worker: Remove character {s}", .{character_name});
        if (self.wanted.fetchRemove(character_name)) |entry| self.allocator.free(entry.key);

        var index = self.log_files.items.len;
        while (index > 0) {
            index -= 1;
            const file = &self.log_files.items[index];
            if (!std.mem.eql(u8, file.character_name, character_name)) continue;
            slog.info("Stopped monitoring {s} for {s}: {s}", .{ if (file.is_chatlog) "chatlog" else "gamelog", character_name, file.path });
            self.dropLogFile(index);
        }

        self.interpreter.forget(character_name);
    }

    fn resolveId(self: *const Monitor, character_name: []const u8) void {
        const ids = self.character_ids orelse return;
        const cached = ids.contains(character_name) catch |err| blk: {
            slog.err("Failed to check character ID cache for '{s}': {}", .{ character_name, err });
            break :blk false;
        };
        if (cached) return;

        slog.debug("Worker: Resolving character ID for {s}", .{character_name});
        // Finding a log by its header caches the ID; the path itself isn't needed.
        const path = self.finder.find(character_name, true) orelse self.finder.find(character_name, false) orelse return;
        self.allocator.free(path);
    }

    fn dropLogFile(self: *Monitor, index: usize) void {
        self.has_stale_turns = true;
        var removed = self.log_files.orderedRemove(index);
        if (self.monitored_paths.fetchRemove(removed.path)) |entry| self.allocator.free(entry.key);
        removed.deinit(self.allocator, self.io);
    }

    fn addLogFile(self: *Monitor, path: []const u8, character_name: []const u8, channel_name: []const u8, is_chatlog: bool) !void {
        if (self.monitored_paths.contains(path)) return;

        // A newer file for the same character and channel replaces the old one: EVE started a new session.
        var index = self.log_files.items.len;
        while (index > 0) {
            index -= 1;
            const file = &self.log_files.items[index];
            if (file.is_chatlog != is_chatlog or !std.mem.eql(u8, file.character_name, character_name) or !std.mem.eql(u8, file.channel_name, channel_name)) continue;
            slog.info("Log rotated for {s} ({s}): {s} -> {s}", .{ character_name, if (is_chatlog) "chatlog" else "gamelog", file.path, path });
            self.dropLogFile(index);
        }

        {
            var file: LogFile = try .init(self.allocator, path, character_name, channel_name, is_chatlog);
            errdefer file.deinit(self.allocator, self.io);
            try self.log_files.append(self.allocator, file);
            self.has_stale_turns = true;
        }
        const new_file = &self.log_files.items[self.log_files.items.len - 1];
        {
            // The map owns its own copy of the key.
            const key = try self.allocator.dupe(u8, new_file.path);
            errdefer self.allocator.free(key);
            try self.monitored_paths.put(self.allocator, key, {});
        }

        const initial_system = new_file.start(self.allocator, self.io) catch |err| blk: {
            slog.warn("Failed to read the current system from '{s}' for '{s}', following it from its end: {}", .{ path, character_name, err });
            break :blk null;
        };
        if (initial_system) |match| {
            slog.debug("Initial system for {s}: {s} (event_timestamp={})", .{ character_name, match.system, match.event_timestamp });
            // Not a jump: it's where the character already was.
            self.interpreter.queueSystemUpdate(character_name, match.system, match.event_timestamp, false);
        }
        if (!is_chatlog) self.queueSessionStart(character_name, std.Io.Dir.path.basename(path));

        slog.info("Monitoring {s} for {s}: {s}", .{ if (is_chatlog) "chatlog" else "gamelog", character_name, path });
    }

    fn pollLogFiles(self: *Monitor) void {
        if (self.has_stale_turns) self.assignTurns();
        for (self.log_files.items) |*file| {
            // Its turns already make it wait that many polls.
            const max_multiplier = @max(1, self.max_poll_multiplier / file.turn.count);
            const backoff: tail.Backoff = .{ .idle_threshold = self.idle_poll_threshold, .max_multiplier = @intCast(max_multiplier) };
            file.poll(self.allocator, self.io, self.poll_count, backoff, LineHandler{ .monitor = self, .file = file });
        }
        self.poll_count +%= 1;
    }

    /// Gamelogs are read on every poll, and the rest at least once a second.
    fn assignTurns(self: *Monitor) void {
        self.has_stale_turns = false;
        const polls_per_second = @max(1, std.time.ms_per_s / self.poll_interval_ms);
        const alerts_on_local = if (self.interpreter.alertRules()) |rules| rules.followsChannel(lines.LOCAL_CHANNEL) else false;
        const files = self.log_files.items;
        for (files, 0..) |*file, file_index| {
            file.turn = .{};
            if (!file.is_chatlog) continue;
            var copy_count: usize = 0;
            for (files, 0..) |*other, other_index| {
                if (!other.is_chatlog or !std.mem.eql(u8, other.channel_name, file.channel_name)) continue;
                if (other_index < file_index) file.turn.index += 1;
                copy_count += 1;
            }
            if (file.isChannelLog()) {
                // The copies get the same messages, so one read on each poll finds an alert as soon as reading them all.
                file.turn.count = @min(copy_count, polls_per_second);
            } else if (!alerts_on_local) {
                // Without alerts it only names the system, which the gamelog usually does first.
                file.turn.count = polls_per_second;
            }
        }
    }

    fn clearRescanNames(self: *Monitor) void {
        for (self.rescan_names.items) |name| self.allocator.free(name);
        self.rescan_names.clearRetainingCapacity();
    }

    /// Once EVE creates files in a log folder, checks every wanted character for a newer log there; spread over several loops past RESCAN_BUDGET_NS.
    fn rescanForNewLogs(self: *Monitor) !void {
        const start_time_ns = std.Io.Timestamp.now(self.io, .awake).toNanoseconds();

        if (!self.rescan_changes.hasAny()) {
            var changes = self.finder.changes();
            if (self.has_stale_channels) {
                self.has_stale_channels = false;
                self.dropUnfollowedChannels();
                // The logs of a newly named channel already exist, so the folder won't signal them.
                changes.expectAnyChatlog();
            }
            if (!changes.hasAny()) return;
            self.rescan_changes = changes;
            self.rescan_index = 0;

            // Copied, since remove commands can change `wanted` while the rescan spans several loops.
            self.clearRescanNames();
            var names = self.wanted.keyIterator();
            while (names.next()) |name| {
                const copy = try self.allocator.dupe(u8, name.*);
                errdefer self.allocator.free(copy);
                try self.rescan_names.append(self.allocator, copy);
            }
            slog.debug("New log file scan started (chatlog={}, gamelog={})", .{ changes.chatlogs != null, changes.gamelogs != null });
        }

        const names = self.rescan_names.items;
        while (self.rescan_index < names.len) : (self.rescan_index += 1) {
            if (std.Io.Timestamp.now(self.io, .awake).toNanoseconds() - start_time_ns > RESCAN_BUDGET_NS) {
                slog.debug("Log file scan paused at character {}/{}, continuing next loop", .{ self.rescan_index, names.len });
                return;
            }
            const name = names[self.rescan_index];
            if (!self.wanted.contains(name)) continue;
            // addLogFile skips a file already followed.
            if (self.rescan_changes.chatlogs) |*new_logs| {
                if (self.mayHaveNewer(new_logs, name, true)) self.followNewestLog(name, true);
            }
            if (self.rescan_changes.gamelogs) |*new_logs| {
                if (self.mayHaveNewer(new_logs, name, false)) self.followNewestLog(name, false);
            }
        }
        if (self.rescan_changes.chatlogs) |*new_logs| try self.followNewChannels(new_logs);

        self.finder.rearm(&self.rescan_changes);
        self.rescan_changes.deinit(self.allocator);
        self.rescan_index = 0;
        self.clearRescanNames();
        slog.debug("Log file scan completed", .{});
    }

    /// For the characters in the rescan with a new Local log, which starts a session, or a new log of a followed channel.
    fn followNewChannels(self: *Monitor, new_logs: *const log_choice.NewLogs) !void {
        const rules = self.interpreter.alertRules() orelse return;
        var names: std.ArrayList([]const u8) = .empty;
        defer names.deinit(self.allocator);
        for (self.rescan_names.items) |name| {
            if (!self.wanted.contains(name)) continue;
            if (self.finder.mayHaveNew(new_logs, name, .local) or self.finder.mayHaveNew(new_logs, name, .{ .channel = rules })) try names.append(self.allocator, name);
        }
        self.followChannels(names.items);
    }

    /// EVE starts a new gamelog at each login, named for when it did.
    fn queueSessionStart(self: *Monitor, character_name: []const u8, file_name: []const u8) void {
        const started_at_seconds = lines.logTimestampToUnixSeconds(lines.logFileTimestamp(file_name, false)) orelse return;
        const owned_name = self.allocator.dupe(u8, character_name) catch |err| {
            slog.err("Failed to copy session start for '{s}': {}", .{ character_name, err });
            return;
        };
        self.session_starts.push(.{ .character_name = owned_name, .started_at_seconds = started_at_seconds }) catch |err| {
            slog.err("Failed to queue session start for '{s}': {}", .{ character_name, err });
        };
    }
};

fn drainLogged(comptime T: type, from: *queue.Queue(T), to: *std.ArrayList(T), kind: []const u8) void {
    from.drain(to) catch |err| {
        slog.err("Failed to collect the chatlog worker's {s}, keeping them for the next tick: {}", .{ kind, err });
    };
}

fn freeAll(comptime T: type, allocator: std.mem.Allocator, list: *std.ArrayList(T)) void {
    for (list.items) |*item| item.deinit(allocator);
    list.deinit(allocator);
}
