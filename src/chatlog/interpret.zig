//! What the followed logs' lines mean: system changes, chat alerts, intel, game events and the activity trackers' entries.
const std = @import("std");
const clock = @import("../platform/clock.zig");
const notification_mod = @import("../notifications/notification.zig");
const gamelog_events = @import("../notifications/gamelog_events.zig");
const tracker_mod = @import("../activity/tracker.zig");
const activity_lines = @import("../activity/lines.zig");
const lasers = @import("../activity/lasers.zig");
const ores = @import("../activity/ores.zig");
const config = @import("../config.zig");
const linked_names = @import("../map/linked_names.zig");
const universe = @import("../map/universe.zig");
const lines = @import("lines.zig");
const alert_rules_mod = @import("alert_rules.zig");
const routing = @import("routing.zig");
const tail = @import("tail.zig");
const queue = @import("queue.zig");
const log = @import("../log.zig");

const LogFile = tail.LogFile;
const RuleSet = alert_rules_mod.RuleSet;
const slog = log.Scoped("chatlog");

/// Shorter lines can't hold a timestamp and a message.
const MIN_LINE_LENGTH = 25;

/// Where findings go for the main thread; each queue locks itself.
pub const Outbox = struct {
    system_updates: *queue.Queue(queue.SystemUpdate),
    notifications: *queue.Queue(queue.NotificationEvent),
    intel_sightings: *queue.Queue(queue.IntelSighting),
};

/// The chatlog worker's; its set functions run only while that worker is stopped.
pub const Interpreter = struct {
    allocator: std.mem.Allocator,
    /// Borrows the monitor's queues.
    outbox: Outbox,
    /// Borrows the monitor's set of followed characters, so their own chat never alerts; worker only.
    own_characters: *const std.StringHashMapUnmanaged(void),
    /// Read by the worker for ore prices, which only change while it's stopped.
    global_settings: ?*const config.Global,
    /// Read by the worker; set by setTrackers only while it's stopped.
    combat_tracker: ?*tracker_mod.CombatTracker = null,
    /// Read by the worker; set by setTrackers only while it's stopped.
    mining_tracker: ?*tracker_mod.MiningTracker = null,
    /// Read by the worker; set by setTrackers only while it's stopped.
    bounty_tracker: ?*tracker_mod.BountyTracker = null,
    /// Owned and freed in deinit; read by the worker, and set only while it's stopped.
    damage_alert_excluded_weapons: []const u8 = "",
    /// Owned and freed in deinit; read by the worker, and set only while it's stopped.
    alert_rules: ?RuleSet = null,
    /// Worker only.
    client_systems: routing.ClientSystems = .{},
    /// Worker only: chat alerts raised lately, so other clients' copies and cooldowns stay quiet.
    recent_hits: alert_rules_mod.RecentHits = .{},
    /// Worker only: intel lines seen lately, so other clients' copies aren't listed again.
    recent_sightings: alert_rules_mod.RecentHits = .{},
    /// Worker only.
    next_alert_group: u64 = 0,

    pub fn deinit(self: *Interpreter) void {
        if (self.damage_alert_excluded_weapons.len > 0) self.allocator.free(self.damage_alert_excluded_weapons);
        if (self.alert_rules) |*rules| rules.deinit();
        self.client_systems.deinit(self.allocator);
    }

    /// Owned, since the worker reads it while a dialog preview may replace the config's copy.
    pub fn setDamageAlertExcludedWeapons(self: *Interpreter, weapons: []const u8) void {
        const owned: []const u8 = if (weapons.len == 0) "" else self.allocator.dupe(u8, weapons) catch |err| {
            slog.err("Failed to copy damage alert weapon filter, keeping the previous one: {}", .{err});
            return;
        };
        if (self.damage_alert_excluded_weapons.len > 0) self.allocator.free(self.damage_alert_excluded_weapons);
        self.damage_alert_excluded_weapons = owned;
    }

    /// Copied, since the worker reads them while a dialog preview may replace the config's; false, keeping the previous ones, on failure.
    pub fn setChatAlerts(self: *Interpreter, chat_alerts: []const config.ChatAlert, characters: []const config.Character) bool {
        var muted: std.ArrayList([]const u8) = .empty;
        defer muted.deinit(self.allocator);
        for (characters) |character| {
            if (!character.mutesChatAlerts()) continue;
            muted.append(self.allocator, character.name) catch |err| {
                slog.err("Failed to copy chat alert rules, keeping the previous ones: {}", .{err});
                return false;
            };
        }
        const rules = RuleSet.init(self.allocator, chat_alerts, muted.items) catch |err| {
            slog.err("Failed to copy chat alert rules, keeping the previous ones: {}", .{err});
            return false;
        };
        if (self.alert_rules) |*previous| previous.deinit();
        self.alert_rules = rules;
        return true;
    }

    /// Borrows the trackers.
    pub fn setTrackers(self: *Interpreter, combat: ?*tracker_mod.CombatTracker, mining: ?*tracker_mod.MiningTracker, bounty: ?*tracker_mod.BountyTracker) void {
        self.combat_tracker = combat;
        self.mining_tracker = mining;
        self.bounty_tracker = bounty;
    }

    /// Null while there are none.
    pub fn alertRules(self: *const Interpreter) ?*const RuleSet {
        return if (self.alert_rules) |*alert_rules| alert_rules else null;
    }

    /// Drops what's known about a character whose logs are no longer followed.
    pub fn forget(self: *Interpreter, character_name: []const u8) void {
        self.client_systems.forget(self.allocator, character_name);
        if (self.combat_tracker) |tracker| tracker.removeCharacter(character_name);
        if (self.mining_tracker) |tracker| tracker.removeCharacter(character_name);
        if (self.bounty_tracker) |tracker| tracker.removeCharacter(character_name);
    }

    /// Only the first few and then every 100th, since a malformed log can produce thousands.
    pub fn warnLongLine(file: *LogFile, line_length: usize) void {
        file.long_line_warning_count += 1;
        if (file.long_line_warning_count <= 3 or file.long_line_warning_count % 100 == 0) {
            slog.warn("Dropping line ({} bytes, over the {}-byte cap) for '{s}' (warning #{})", .{ line_length, lines.MAX_LINE_LENGTH, file.character_name, file.long_line_warning_count });
        }
    }

    pub fn interpret(self: *Interpreter, file: *LogFile, line: []const u8, now: clock.Ticks) void {
        if (line.len < MIN_LINE_LENGTH) return;
        if (line.len > lines.MAX_LINE_LENGTH) {
            warnLongLine(file, line.len);
            return;
        }

        if (file.is_chatlog) {
            if (!file.isChannelLog()) {
                if (lines.parseChatLine(line)) |system| self.handleSystemChange(file, system, .chatlog, lines.leadingTimestamp(line));
            }
            self.handleChatMessage(file, line, now);
            return;
        }

        const parsed = lines.parseGameLine(line);
        if (parsed.system) |change| {
            // Undocking may be in another ship, with other lasers, even in the same system.
            if (change.source == .undock) self.forgetLasersAndShots(file);
            self.handleSystemChange(file, change.system, change.source, lines.leadingTimestamp(line));
        }
        if (parsed.activity) |activity| switch (activity) {
            .event => self.handleGamelogEvent(file, line, now),
            .mining => {
                file.is_hold_full = false;
                self.handleMiningEvent(file, line, now);
            },
            .bounty => self.handleBountyEvent(file, line, now),
        };
    }

    /// Also records the system chat alerts measure jumps from; `is_jump` is false for a line that only says where the character is.
    pub fn queueSystemUpdate(self: *Interpreter, character_name: []const u8, system_name: []const u8, event_timestamp: u64, is_jump: bool) void {
        self.client_systems.record(self.allocator, character_name, system_name, event_timestamp) catch |err| {
            slog.warn("Failed to remember where '{s}' is for chat alerts: {}", .{ character_name, err });
        };
        const system_update = self.copySystemUpdate(character_name, system_name, event_timestamp, is_jump) catch |err| {
            slog.err("Failed to copy system update for '{s}': {}", .{ character_name, err });
            return;
        };
        self.outbox.system_updates.push(system_update) catch |err| {
            slog.err("Failed to queue system update for '{s}': {}", .{ character_name, err });
        };
    }

    fn copySystemUpdate(self: *const Interpreter, character_name: []const u8, system_name: []const u8, event_timestamp: u64, is_jump: bool) !queue.SystemUpdate {
        const owned_name = try self.allocator.dupe(u8, character_name);
        errdefer self.allocator.free(owned_name);
        return .{
            .character_name = owned_name,
            .system_name = try self.allocator.dupe(u8, system_name),
            .event_timestamp = event_timestamp,
            .is_jump = is_jump,
        };
    }

    /// Gated by the type's settings in Notifier.notify, once the main thread delivers it.
    fn queueNotification(self: *Interpreter, character_name: []const u8, notification: notification_mod.Notification) void {
        var event: queue.NotificationEvent = .{
            .character_name = "",
            .notification = .{
                .notification_type = notification.notification_type,
                .state = notification.state,
                .chat_rule_index = notification.chat_rule_index,
                .alert_group = notification.alert_group,
            },
        };
        self.copyNotificationEvent(&event, character_name, notification) catch |err| {
            event.deinit(self.allocator);
            slog.err("Failed to copy {s} notification for '{s}': {}", .{ @tagName(notification.notification_type), character_name, err });
            return;
        };
        self.outbox.notifications.push(event) catch |err| {
            slog.err("Failed to queue {s} notification for '{s}': {}", .{ @tagName(notification.notification_type), character_name, err });
        };
    }

    /// Fills `event` field by field so a partial failure leaves it safe to deinit.
    fn copyNotificationEvent(self: *const Interpreter, event: *queue.NotificationEvent, character_name: []const u8, notification: notification_mod.Notification) !void {
        event.character_name = try self.allocator.dupe(u8, character_name);
        if (notification.source) |source| event.notification.source = try self.allocator.dupe(u8, source);
        if (notification.target) |target| event.notification.target = try self.allocator.dupe(u8, target);
        if (notification.channel) |channel| event.notification.channel = try self.allocator.dupe(u8, channel);
        if (notification.message) |message| event.notification.message = try self.allocator.dupe(u8, message);
        if (notification.jumps) |jumps| event.notification.jumps = try self.allocator.dupe(u8, jumps);
    }

    fn handleChatMessage(self: *Interpreter, file: *const LogFile, line: []const u8, now: clock.Ticks) void {
        const alert_rules = if (self.alert_rules) |*alert_rules| alert_rules else return;
        if (!alert_rules.followsChannel(file.channel_name)) return;
        var message = lines.parseChatMessage(line) orelse return;
        const logged_body = message.body;
        var body_buffer: [lines.MAX_LINE_LENGTH]u8 = undefined;
        message.body = lines.collapseSpaces(logged_body, &body_buffer);
        self.queueIntelSightings(alert_rules, file.channel_name, message, logged_body, now);

        var client_buffer: [alert_rules_mod.MAX_CLIENTS]alert_rules_mod.Client = undefined;
        const clients = self.client_systems.alertable(alert_rules, &client_buffer);
        var recipient_buffer: [alert_rules_mod.MAX_CLIENTS][]const u8 = undefined;
        const heard: routing.Heard = .{
            .channel = file.channel_name,
            .listener = file.character_name,
            .message = message,
            .is_own_character = self.own_characters.contains(message.speaker),
        };
        const alert = routing.route(alert_rules, &self.recent_hits, heard, clients, now.ms, &recipient_buffer) orelse return;
        const hit = alert.hit;

        var jumps_buffer: [3]u8 = undefined;
        // A u8 is at most three digits.
        const jumps: ?[]const u8 = if (hit.jumps) |count| std.mem.print(&jumps_buffer, "{d}", .{count}) catch unreachable else null;
        const notification: notification_mod.Notification = .{
            .notification_type = hit.notification_type,
            .source = message.speaker,
            .target = hit.term,
            .channel = file.channel_name,
            .message = message.body,
            .jumps = jumps,
            .chat_rule_index = hit.rule_index,
            .alert_group = self.next_alert_group,
        };
        self.next_alert_group += 1;
        slog.debug("Chat alert ({s}) in '{s}': {s}", .{ @tagName(hit.notification_type), file.channel_name, hit.term });
        for (alert.recipients) |character_name| self.queueNotification(character_name, notification);
    }

    /// One per system named, however far off: the map and Intel Panel show intel a client's alert range doesn't reach.
    /// `logged_body`: the body before its spaces were collapsed, since they show where its links end.
    fn queueIntelSightings(self: *Interpreter, alert_rules: *const RuleSet, channel: []const u8, message: lines.ChatMessage, logged_body: []const u8, now: clock.Ticks) void {
        const message_key = alert_rules_mod.messageKey(message);
        // Before reading the systems, as every client's log repeats the message.
        if (self.recent_sightings.contains(message_key, now.ms)) return;
        var mention_buffer: [alert_rules_mod.MAX_MENTIONS]universe.SystemIndex = undefined;
        const report = alert_rules.intelReport(channel, message, &mention_buffer);
        if (report.systems.len == 0) return;
        if (self.recent_sightings.isRepeat(message_key, now.ms, alert_rules_mod.DUPLICATE_WINDOW_MS)) return;
        const names = linked_names.parse(logged_body, self.own_characters);
        for (report.systems, 0..) |system, index| {
            const owned = self.allocator.dupe(u8, message.body) catch |err| {
                slog.warn("Failed to copy intel for the map: {}", .{err});
                return;
            };
            self.outbox.intel_sightings.push(.{
                .system = system,
                .message = owned,
                .is_clear = report.is_clear and index == 0,
                .is_pinned = index < report.pin_count,
                .is_message_first = index == 0,
                .linked_names = names,
            }) catch |err| {
                slog.warn("Failed to queue intel for the map: {}", .{err});
            };
        }
    }

    /// `system` is borrowed and copied into the queued events.
    fn handleSystemChange(self: *Interpreter, file: *LogFile, system: []const u8, source: lines.SystemSource, event_timestamp: u64) void {
        const report = routing.systemReport(&file.last_system_hash, system, source) orelse return;
        // Mining or shooting somewhere else starts afresh.
        self.forgetLasersAndShots(file);
        if (report.notifies) self.queueNotification(file.character_name, .{ .notification_type = .system_change, .target = system });
        // Timestamped, since a quiet chatlog can be read after a newer gamelog jump.
        self.queueSystemUpdate(file.character_name, system, event_timestamp, report.is_jump);
        slog.info("System change ({s}): {s} -> {s}", .{ @tagName(source), file.character_name, system });
    }

    fn forgetLasersAndShots(self: *const Interpreter, file: *const LogFile) void {
        if (self.mining_tracker) |tracker| tracker.query(file.character_name, tracker_mod.MiningWindow.resetLasers, .{}, {});
        if (self.combat_tracker) |tracker| tracker.query(file.character_name, tracker_mod.CombatWindow.forgetShots, .{}, {});
    }

    fn handleGamelogEvent(self: *Interpreter, file: *LogFile, event_text: []const u8, now: clock.Ticks) void {
        // Stripped once for both uses; this is the highest-volume line type.
        var stripped_buffer: [activity_lines.MAX_STRIPPED_LENGTH]u8 = undefined;
        const stripped_text = activity_lines.stripHtml(event_text, &stripped_buffer);
        const amount_color = activity_lines.amountColor(event_text);
        var attacker_buffer: [activity_lines.MAX_STRIPPED_LENGTH]u8 = undefined;

        if (self.combat_tracker) |tracker| {
            if (activity_lines.parseCombatLine(stripped_text, amount_color)) |parsed| {
                // Filtered weapons still count toward DPS but mustn't retrigger the damage alerts.
                const counts_for_alert = !activity_lines.isWeaponExcluded(parsed.weapon, self.damage_alert_excluded_weapons);
                const hit: tracker_mod.CombatWindow.Hit = .{
                    .amount = parsed.amount,
                    .timestamp = now,
                    .is_incoming = parsed.is_incoming,
                    .counts_for_alert = counts_for_alert,
                    .player_attacker = if (amount_color == .incoming_damage) activity_lines.playerAttacker(event_text, &attacker_buffer) else null,
                };
                tracker.addEntry(file.character_name, .{hit}) catch |err| {
                    slog.warn("Failed to record combat entry for '{s}': {}", .{ file.character_name, err });
                };
            }
        }

        const notification: notification_mod.Notification = if (amount_color == .lost_energy)
            .{ .notification_type = .energy_neutralized, .source = activity_lines.attackerName(event_text, &attacker_buffer) }
        else
            gamelog_events.classify(stripped_text) orelse return;
        const notification_type = notification.notification_type;
        if (loggedStop(notification)) |stop| {
            if (self.mining_tracker) |tracker| tracker.query(file.character_name, tracker_mod.MiningWindow.stopLaser, .{ now, stop }, {});
        }
        if (notification_type == .mining_compression) file.is_hold_full = false;
        if (notification_type == .cargo_full) {
            if (file.is_hold_full) return;
            file.is_hold_full = true;
        }
        self.queueNotification(file.character_name, notification);
        slog.debug("Gamelog event: {s} -> {f}", .{ file.character_name, log.gameText(event_text) });
    }

    /// A missing price counts as 0 ISK; only a missing volume drops the yield, since m3 can't be computed without it.
    fn handleMiningEvent(self: *const Interpreter, file: *LogFile, event_text: []const u8, now: clock.Ticks) void {
        const tracker = self.mining_tracker orelse return;
        const parsed = activity_lines.parseMiningLine(event_text) orelse return;
        const global_settings = self.global_settings orelse return;
        const volume_per_unit = ores.volume(parsed.name()) orelse {
            slog.warn("Failed to record mining yield: unknown ore, ice or gas '{s}'", .{parsed.name()});
            return;
        };
        const price_per_unit = ores.price(global_settings.ore_table.items, parsed.name()) orelse 0;
        const amount: f32 = @floatFromInt(parsed.amount);
        const m3 = amount * @as(f32, @floatCast(volume_per_unit));
        const isk = amount * @as(f32, @floatCast(price_per_unit));
        const laser_yield: ?lasers.Yield = if (parsed.is_critical) null else .{ .m3 = m3, .ore_hash = std.hash.Wyhash.hash(0, parsed.name()) };
        tracker.addEntry(file.character_name, .{ m3, isk, now, laser_yield }) catch |err| {
            slog.warn("Failed to record mining entry for '{s}': {}", .{ file.character_name, err });
        };
    }

    fn handleBountyEvent(self: *const Interpreter, file: *LogFile, event_text: []const u8, now: clock.Ticks) void {
        const tracker = self.bounty_tracker orelse return;
        const isk = activity_lines.parseBountyLine(event_text) orelse return;
        tracker.addEntry(file.character_name, .{ isk, now }) catch |err| {
            slog.warn("Failed to record bounty entry for '{s}': {}", .{ file.character_name, err });
        };
    }
};

/// Null for a line that stops no laser, including a mining drone's empty rock, which reads like a laser's.
fn loggedStop(notification: notification_mod.Notification) ?tracker_mod.LoggedStop {
    const notification_type = notification.notification_type;
    if (notification_type == .cargo_full or notification_type == .crystal_broke) return .stays_quiet;
    if (notification_type != .asteroid_depleted and notification_type != .laser_out_of_range) return null;
    const is_drone = std.mem.find(u8, notification.source orelse "", "Drone") != null;
    return if (is_drone) null else .raises_idle_alert;
}

const testing = std.testing;
const NOW: clock.Ticks = .{ .ms = 1_000_000 };
const JUMP_LINE = "[ 2026.09.05 01:16:08 ] (None) Jumping from C-J6MT to 8-WYQZ";
const CARGO_FULL_LINE = "[ 2026.12.04 18:00:00 ] (notify) Your ORE Strip Miner has completed operations. Ship's cargo hold is full.";
const BOUNTY_LINE = "[ 2026.09.17 19:28:07 ] (bounty) <b>120,272 ISK</b> added to next bounty payout";
const FLEET_INTEL_LINE = "[ 2026.10.29 21:27:12 ] Some Pilot > Maurasi hostile gang";

/// An Interpreter and the queues and set it borrows.
const Fixture = struct {
    system_updates: queue.Queue(queue.SystemUpdate),
    notifications: queue.Queue(queue.NotificationEvent),
    intel_sightings: queue.Queue(queue.IntelSighting),
    own_characters: std.StringHashMapUnmanaged(void),
    interpreter: Interpreter,

    /// Mustn't move afterwards, since the interpreter points into it.
    fn init(self: *Fixture) void {
        self.system_updates = .init(testing.allocator, testing.io);
        self.notifications = .init(testing.allocator, testing.io);
        self.intel_sightings = .init(testing.allocator, testing.io);
        self.own_characters = .empty;
        self.interpreter = .{
            .allocator = testing.allocator,
            .outbox = .{ .system_updates = &self.system_updates, .notifications = &self.notifications, .intel_sightings = &self.intel_sightings },
            .own_characters = &self.own_characters,
            .global_settings = null,
        };
    }

    fn deinit(self: *Fixture) void {
        self.interpreter.deinit();
        self.own_characters.deinit(testing.allocator);
        self.intel_sightings.deinit();
        self.notifications.deinit();
        self.system_updates.deinit();
    }

    fn systemUpdates(self: *const Fixture) []const queue.SystemUpdate {
        return self.system_updates.items.items;
    }

    fn queuedNotifications(self: *const Fixture) []const queue.NotificationEvent {
        return self.notifications.items.items;
    }

    fn intelSightings(self: *const Fixture) []const queue.IntelSighting {
        return self.intel_sightings.items.items;
    }
};

fn gamelog(character_name: []const u8) LogFile {
    return .{ .path = "", .character_name = character_name, .is_chatlog = false, .channel_name = "" };
}

fn chatlog(character_name: []const u8, channel_name: []const u8) LogFile {
    return .{ .path = "", .character_name = character_name, .is_chatlog = true, .channel_name = channel_name };
}

/// A rule alerting on intel within five jumps in Fleet, heard by clients standing in Perimeter, next to Maurasi.
fn listenToFleetIntel(fixture: *Fixture, client_names: []const []const u8) !void {
    try testing.expect(fixture.interpreter.setChatAlerts(&.{.{ .channels = "Fleet", .max_jumps = 5 }}, &.{}));
    for (client_names) |name| fixture.interpreter.queueSystemUpdate(name, "Perimeter", 0, false);
}

test "a gamelog jump queues a jump system update and a system change alert" {
    var fixture: Fixture = undefined;
    fixture.init();
    defer fixture.deinit();
    var file = gamelog("Alpha");

    fixture.interpreter.interpret(&file, JUMP_LINE, NOW);

    try testing.expectEqual(1, fixture.systemUpdates().len);
    const update = fixture.systemUpdates()[0];
    try testing.expectEqualStrings("Alpha", update.character_name);
    try testing.expectEqualStrings("8-WYQZ", update.system_name);
    try testing.expect(update.is_jump);
    try testing.expectEqual(20260905011608, update.event_timestamp);

    try testing.expectEqual(1, fixture.queuedNotifications().len);
    const alert = fixture.queuedNotifications()[0];
    try testing.expectEqual(notification_mod.Kind.system_change, alert.notification.notification_type);
    try testing.expectEqualStrings("8-WYQZ", alert.notification.target.?);
}

test "a Local change queues one system update per system, without a jump or an alert" {
    var fixture: Fixture = undefined;
    fixture.init();
    defer fixture.deinit();
    var file = chatlog("Alpha", lines.LOCAL_CHANNEL);
    const line = "[ 2026.09.21 21:10:31 ] EVE System > Channel changed to Local : Jita";

    fixture.interpreter.interpret(&file, line, NOW);
    fixture.interpreter.interpret(&file, line, NOW);

    try testing.expectEqual(1, fixture.systemUpdates().len);
    try testing.expectEqualStrings("Jita", fixture.systemUpdates()[0].system_name);
    try testing.expect(!fixture.systemUpdates()[0].is_jump);
    try testing.expectEqual(0, fixture.queuedNotifications().len);
}

test "a line too short to hold a timestamp and a message is ignored" {
    var fixture: Fixture = undefined;
    fixture.init();
    defer fixture.deinit();
    var file = gamelog("Alpha");

    fixture.interpreter.interpret(&file, "[ 2026.09.05 ] Jumping", NOW);

    try testing.expectEqual(0, fixture.systemUpdates().len);
    try testing.expectEqual(0, fixture.queuedNotifications().len);
}

test "a line over the cap is dropped and counted" {
    var fixture: Fixture = undefined;
    fixture.init();
    defer fixture.deinit();
    var file = gamelog("Alpha");
    const long_line = "[ 2026.09.05 01:16:08 ] (None) Jumping from C-J6MT to " ++ @as([lines.MAX_LINE_LENGTH]u8, @splat('X'));

    fixture.interpreter.interpret(&file, long_line, NOW);

    try testing.expectEqual(0, fixture.systemUpdates().len);
    try testing.expectEqual(1, file.long_line_warning_count);
}

test "a gamelog event queues its notification for the log's character" {
    var fixture: Fixture = undefined;
    fixture.init();
    defer fixture.deinit();
    var file = gamelog("Alpha");

    fixture.interpreter.interpret(&file, "[ 2026.09.06 16:13:00 ] (question) Some Pilot wants you to join their fleet, do you accept?", NOW);

    try testing.expectEqual(1, fixture.queuedNotifications().len);
    const event = fixture.queuedNotifications()[0];
    try testing.expectEqualStrings("Alpha", event.character_name);
    try testing.expectEqual(notification_mod.Kind.fleet_invite, event.notification.notification_type);
}

test "Cargo Full alerts once per fill, until ore goes in or is compressed" {
    var fixture: Fixture = undefined;
    fixture.init();
    defer fixture.deinit();
    var file = gamelog("Alpha");

    fixture.interpreter.interpret(&file, CARGO_FULL_LINE, NOW);
    fixture.interpreter.interpret(&file, CARGO_FULL_LINE, NOW);
    try testing.expectEqual(1, fixture.queuedNotifications().len);

    fixture.interpreter.interpret(&file, "[ 2026.12.04 18:01:00 ] (mining) You mined 61 units of Xenotime", NOW);
    fixture.interpreter.interpret(&file, CARGO_FULL_LINE, NOW);
    fixture.interpreter.interpret(&file, CARGO_FULL_LINE, NOW);
    try testing.expectEqual(2, fixture.queuedNotifications().len);

    fixture.interpreter.interpret(&file, "[ 2026.12.04 18:02:00 ] (notify) Successfully compressed Xenotime into 538 Compressed Xenotime", NOW);
    fixture.interpreter.interpret(&file, CARGO_FULL_LINE, NOW);
    try testing.expectEqual(4, fixture.queuedNotifications().len);
    try testing.expectEqual(notification_mod.Kind.cargo_full, fixture.queuedNotifications()[3].notification.notification_type);
}

test "every Cargo Full line stops a laser, even one whose alert is held back, and undocking forgets the rest" {
    var fixture: Fixture = undefined;
    fixture.init();
    defer fixture.deinit();
    var mining: tracker_mod.MiningTracker = .init(testing.allocator, testing.io, .initFill(60));
    defer mining.deinit();
    fixture.interpreter.setTrackers(null, &mining, null);
    var file = gamelog("Alpha");
    // Three lasers over three cycles, so theirs is learned.
    for ([_]u64{ 0, 12_000, 24_000 }) |cycle_start_ms| {
        for (0..3) |index| try mining.addEntry("Alpha", .{ 10, 0, clock.Ticks{ .ms = NOW.ms + cycle_start_ms + index * 200 }, lasers.Yield{ .m3 = 100, .ore_hash = 1 } });
    }
    const window = mining.windows.getPtr("Alpha") orelse return error.TestExpectedWindow;
    try testing.expectEqual(3, window.lasers.laser_count);
    const later: clock.Ticks = .{ .ms = NOW.ms + 25_000 };

    fixture.interpreter.interpret(&file, CARGO_FULL_LINE, later);
    fixture.interpreter.interpret(&file, CARGO_FULL_LINE, later);
    try testing.expectEqual(1, window.lasers.laser_count);

    fixture.interpreter.interpret(&file, "[ 2026.12.04 18:05:00 ] (None) Undocking from Some Station to Floseswin solar system.", later);
    try testing.expectEqual(0, window.lasers.laser_count);
}

test "a laser's empty rock or drifting out of range stops it, but a mining drone's empty rock only alerts" {
    for ([_]struct { []const u8, notification_mod.Kind, ?tracker_mod.LoggedStop }{
        .{ "[ 2026.08.12 19:58:03 ] (notify) Modulated Strip Miner II deactivates as it finds the resource it was harvesting a pale shadow of its former glory.", .asteroid_depleted, .raises_idle_alert },
        .{ "[ 2026.08.12 20:00:26 ] (notify) Modulated Strip Miner II deactivates without transfering ore to your cargo hold because your ship has strayed to a distance of 30725.48 m, beyond its mining range of 19500.00 m.", .laser_out_of_range, .raises_idle_alert },
        .{ "[ 2026.08.29 16:55:03 ] (notify) 'Excavator' Ice Harvesting Drone deactivates as it finds the resource it was harvesting a pale shadow of its former glory.", .asteroid_depleted, null },
    }) |case| {
        const line, const expected_kind, const expected_stop = case;
        var fixture: Fixture = undefined;
        fixture.init();
        defer fixture.deinit();
        var mining: tracker_mod.MiningTracker = .init(testing.allocator, testing.io, .initFill(60));
        defer mining.deinit();
        fixture.interpreter.setTrackers(null, &mining, null);
        var file = gamelog("Alpha");
        try mining.addEntry("Alpha", .{ 10, 0, NOW, lasers.Yield{ .m3 = 100, .ore_hash = 1 } });
        const window = mining.windows.getPtr("Alpha") orelse return error.TestExpectedWindow;

        fixture.interpreter.interpret(&file, line, .{ .ms = NOW.ms + 1_000 });
        try testing.expectEqual(1, fixture.queuedNotifications().len);
        try testing.expectEqual(expected_kind, fixture.queuedNotifications()[0].notification.notification_type);
        try testing.expectEqual(expected_stop, window.logged_stop);
    }
}

test "a jump forgets the lasers mined with before it" {
    var fixture: Fixture = undefined;
    fixture.init();
    defer fixture.deinit();
    var mining: tracker_mod.MiningTracker = .init(testing.allocator, testing.io, .initFill(60));
    defer mining.deinit();
    fixture.interpreter.setTrackers(null, &mining, null);
    var file = gamelog("Alpha");
    for (0..2) |index| try mining.addEntry("Alpha", .{ 10, 0, clock.Ticks{ .ms = NOW.ms + index * 200 }, lasers.Yield{ .m3 = 100, .ore_hash = 1 } });
    const window = mining.windows.getPtr("Alpha") orelse return error.TestExpectedWindow;

    fixture.interpreter.interpret(&file, JUMP_LINE, NOW);
    try testing.expectEqual(0, window.lasers.laser_count);
}

test "combat hits feed the combat tracker, and an excluded weapon's hit doesn't arm the damage alert" {
    var fixture: Fixture = undefined;
    fixture.init();
    defer fixture.deinit();
    var combat: tracker_mod.CombatTracker = .init(testing.allocator, testing.io, .initFill(60));
    defer combat.deinit();
    fixture.interpreter.setTrackers(&combat, null, null);
    fixture.interpreter.setDamageAlertExcludedWeapons("heavy missile");
    var file = gamelog("Alpha");

    fixture.interpreter.interpret(&file, "[ 2026.09.17 19:28:06 ] (combat) <b>484</b> from Gist Seraphim - Heavy Missile - Hits", NOW);
    const window = combat.windows.getPtr("Alpha") orelse return error.TestExpectedWindow;
    try testing.expectEqual(1, window.ring.entry_count);
    try testing.expect(window.last_incoming_hit.isZero());

    const later: clock.Ticks = .{ .ms = NOW.ms + 1_000 };
    fixture.interpreter.interpret(&file, "[ 2026.09.17 19:28:07 ] (combat) <b>120</b> from Gist Seraphim - Light Missile - Hits", later);
    try testing.expectEqual(2, window.ring.entry_count);
    try testing.expectEqual(later.ms, window.last_incoming_hit.ms);
}

test "only a player's hit arms the player alert, though an NPC's and a miss arm Taking Damage" {
    var fixture: Fixture = undefined;
    fixture.init();
    defer fixture.deinit();
    var combat: tracker_mod.CombatTracker = .init(testing.allocator, testing.io, .initFill(60));
    defer combat.deinit();
    fixture.interpreter.setTrackers(&combat, null, null);
    var file = gamelog("Alpha");

    fixture.interpreter.interpret(&file, "[ 2026.09.17 19:28:06 ] (combat) <color=0xffcc0000><b>484</b> <color=0x77ffffff><font size=10>from</font> <b><color=0xffffffff>Gist Seraphim</b><font size=10><color=0x77ffffff> - Penetrates", NOW);
    fixture.interpreter.interpret(&file, "[ 2026.09.17 19:28:06 ] (combat) Some Pilot misses you completely - 200mm AutoCannon II", NOW);
    const window = combat.windows.getPtr("Alpha") orelse return error.TestExpectedWindow;
    try testing.expectEqual(NOW.ms, window.last_incoming_hit.ms);
    try testing.expectEqual(null, window.checkPlayerAlert());

    fixture.interpreter.interpret(&file, "[ 2026.09.17 19:28:07 ] (combat) <color=0xffcc0000><b>484</b> <color=0x77ffffff><font size=10>from</font> <b><color=0xffffffff>Some Pilot[TICKR](Rifter)</b><font size=10><color=0x77ffffff> - 200mm AutoCannon II - Hits", NOW);
    const attacker = window.checkPlayerAlert() orelse return error.TestExpectedAlert;
    try testing.expectEqualStrings("Some Pilot", attacker.slice());
    try testing.expectEqual(0, fixture.queuedNotifications().len);
}

test "energy taken from a character alerts without a combat tracker, but energy it gains doesn't" {
    var fixture: Fixture = undefined;
    fixture.init();
    defer fixture.deinit();
    var file = gamelog("Alpha");

    fixture.interpreter.interpret(&file, "[ 2026.09.17 19:28:06 ] (combat) <color=0xff7fffff><b>+12 GJ</b><color=0x77ffffff><font size=10> energy drained from </font><b><color=0xffffffff>Some Rat</b><color=0x77ffffff><font size=10> - Small Energy Nosferatu II</font>", NOW);
    try testing.expectEqual(0, fixture.queuedNotifications().len);

    fixture.interpreter.interpret(&file, "[ 2026.09.17 19:28:07 ] (combat) <color=0xffe57f7f><b>120 GJ</b><color=0x77ffffff><font size=10> energy neutralized </font><b><color=0xffffffff>Some Rat</b><color=0x77ffffff><font size=10> - Infesting Corruptor</font>", NOW);
    try testing.expectEqual(1, fixture.queuedNotifications().len);
    const alert = fixture.queuedNotifications()[0].notification;
    try testing.expectEqual(notification_mod.Kind.energy_neutralized, alert.notification_type);
    try testing.expectEqualStrings("Some Rat", alert.source.?);
}

test "your own misses keep a run of shots going, and a jump or undocking ends it" {
    var fixture: Fixture = undefined;
    fixture.init();
    defer fixture.deinit();
    var combat: tracker_mod.CombatTracker = .init(testing.allocator, testing.io, .initFill(60));
    defer combat.deinit();
    fixture.interpreter.setTrackers(&combat, null, null);
    var file = gamelog("Alpha");
    const miss = "[ 2026.09.17 19:28:06 ] (combat) Your Berserker II misses Gist Seraphim completely - Berserker II";
    const moves = [_][]const u8{
        JUMP_LINE,
        "[ 2026.09.05 01:17:08 ] (None) Undocking from Some Station to 8-WYQZ solar system.",
    };

    for (moves) |move| {
        fixture.interpreter.interpret(&file, miss, NOW);
        const window = combat.windows.getPtr("Alpha") orelse return error.TestExpectedWindow;
        try testing.expectEqual(NOW.ms, window.shooting_since.ms);
        try testing.expectEqual(0, window.ring.entry_count);
        fixture.interpreter.interpret(&file, move, NOW);
        try testing.expect(window.shooting_since.isZero());
    }
}

test "a bounty payout feeds the bounty tracker" {
    var fixture: Fixture = undefined;
    fixture.init();
    defer fixture.deinit();
    var bounty: tracker_mod.BountyTracker = .init(testing.allocator, testing.io, .initFill(60));
    defer bounty.deinit();
    fixture.interpreter.setTrackers(null, null, &bounty);
    var file = gamelog("Alpha");

    fixture.interpreter.interpret(&file, BOUNTY_LINE, NOW);

    const window = bounty.windows.getPtr("Alpha") orelse return error.TestExpectedWindow;
    try testing.expectEqual(1, window.ring.entry_count);
    try testing.expectEqual(120_272, window.ring.entries[0].isk);
}

test "forget drops a character's tracker history" {
    var fixture: Fixture = undefined;
    fixture.init();
    defer fixture.deinit();
    var bounty: tracker_mod.BountyTracker = .init(testing.allocator, testing.io, .initFill(60));
    defer bounty.deinit();
    fixture.interpreter.setTrackers(null, null, &bounty);
    var file = gamelog("Alpha");
    fixture.interpreter.interpret(&file, BOUNTY_LINE, NOW);

    fixture.interpreter.forget("Alpha");

    try testing.expect(bounty.windows.getPtr("Alpha") == null);
}

test "intel near a client alerts it and goes on the map" {
    var fixture: Fixture = undefined;
    fixture.init();
    defer fixture.deinit();
    try listenToFleetIntel(&fixture, &.{"Alpha"});
    var file = chatlog("Alpha", "Fleet");

    fixture.interpreter.interpret(&file, FLEET_INTEL_LINE, NOW);

    try testing.expectEqual(1, fixture.queuedNotifications().len);
    const alert = fixture.queuedNotifications()[0];
    try testing.expectEqualStrings("Alpha", alert.character_name);
    try testing.expectEqual(notification_mod.Kind.chat_intel, alert.notification.notification_type);
    try testing.expectEqualStrings("Maurasi", alert.notification.target.?);
    try testing.expectEqualStrings("Some Pilot", alert.notification.source.?);
    try testing.expect(alert.notification.jumps != null);

    try testing.expectEqual(1, fixture.intelSightings().len);
    const sighting = fixture.intelSightings()[0];
    try testing.expectEqual(universe.findSystem("Maurasi").?, sighting.system);
    try testing.expect(sighting.is_message_first);
}

test "a pilot linked in intel goes with it, but not a character of the user's" {
    var fixture: Fixture = undefined;
    fixture.init();
    defer fixture.deinit();
    try listenToFleetIntel(&fixture, &.{"Alpha"});
    try fixture.own_characters.put(testing.allocator, "Hatsashin Purvanen", {});
    var file = chatlog("Alpha", "Fleet");

    fixture.interpreter.interpret(&file, "[ 2026.10.29 21:27:12 ] Some Pilot > Maurasi  Ormu Tash  Hatsashin Purvanen", NOW);

    try testing.expectEqual(1, fixture.intelSightings().len);
    const sighting = &fixture.intelSightings()[0];
    try testing.expectEqualStrings("Maurasi Ormu Tash Hatsashin Purvanen", sighting.message);
    var parts = sighting.linked_names.parts();
    try testing.expectEqualStrings("Ormu Tash", parts.next().?);
    try testing.expect(parts.next() == null);
}

test "the same intel heard through a second client's log alerts and maps once" {
    var fixture: Fixture = undefined;
    fixture.init();
    defer fixture.deinit();
    try listenToFleetIntel(&fixture, &.{ "Alpha", "Bravo" });
    var alpha_file = chatlog("Alpha", "Fleet");
    var bravo_file = chatlog("Bravo", "Fleet");

    fixture.interpreter.interpret(&alpha_file, FLEET_INTEL_LINE, NOW);
    const alert_count = fixture.queuedNotifications().len;
    fixture.interpreter.interpret(&bravo_file, FLEET_INTEL_LINE, .{ .ms = NOW.ms + 100 });

    try testing.expect(alert_count > 0);
    try testing.expectEqual(alert_count, fixture.queuedNotifications().len);
    try testing.expectEqual(1, fixture.intelSightings().len);
}

test "a followed character's own chat never alerts" {
    var fixture: Fixture = undefined;
    fixture.init();
    defer fixture.deinit();
    try listenToFleetIntel(&fixture, &.{"Alpha"});
    try fixture.own_characters.put(testing.allocator, "Some Pilot", {});
    var file = chatlog("Alpha", "Fleet");

    fixture.interpreter.interpret(&file, FLEET_INTEL_LINE, NOW);

    try testing.expectEqual(0, fixture.queuedNotifications().len);
}

test "chat in a channel no rule follows raises nothing" {
    var fixture: Fixture = undefined;
    fixture.init();
    defer fixture.deinit();
    try listenToFleetIntel(&fixture, &.{"Alpha"});
    var file = chatlog("Alpha", "Corp");

    fixture.interpreter.interpret(&file, FLEET_INTEL_LINE, NOW);

    try testing.expectEqual(0, fixture.queuedNotifications().len);
    try testing.expectEqual(0, fixture.intelSightings().len);
}
