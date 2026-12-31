//! Decides whether a notification shows on a client, and puts it there with its sound, speech, history entry and recently-notified cycle entry.
const std = @import("std");
const clock = @import("../platform/clock.zig");
const window_id = @import("../platform/window_id.zig");
const config_mod = @import("../config.zig");
const auto_colors_mod = @import("../clients/auto_colors.zig");
const roster = @import("../clients/roster.zig");
const history_mod = @import("history.zig");
const notified_queue_mod = @import("notified_queue.zig");
const notification_mod = @import("notification.zig");
const stack = @import("stack.zig");
const rules = @import("rules.zig");
const alert_effects_mod = @import("alert_effects.zig");
const linked_names_mod = @import("../map/linked_names.zig");
const universe = @import("../map/universe.zig");
const nearest_mod = @import("../map/nearest.zig");
const log = @import("../log.zig");

const AlertEffects = alert_effects_mod.AlertEffects;
const Client = roster.Client;
const slog = log.Scoped("notification");

const TEST_PERMANENT_FALLBACK_MS: u32 = 5000;

/// Where a notification is recorded beyond its client.
pub const Records = struct {
    /// Borrowed from App's Center.
    history: *history_mod.History,
    /// Borrowed from App's Center.
    notified_queue: *notified_queue_mod.NotifiedQueue,
    /// Borrowed from App's Center.
    shown_alert_group: *?u64,
    /// Borrowed from App's Center.
    recorded_alert_group: *?u64,
};

const NearestClient = struct {
    client: *const Client,
    /// Null when no client can reach the system.
    jumps: ?u8,
};

/// A message naming a system in a channel an intel rule follows.
pub const IntelReport = struct {
    system: universe.SystemIndex,
    /// Borrowed for the call; listIntel copies it.
    message: []const u8,
    /// The message calls the system clear.
    is_clear: bool,
    linked_names: linked_names_mod.LinkedNames = .{},
};

/// Intel lists every report, so assigning there would evict the colours thumbnails show.
const SystemColoring = enum { assign, known_only };

/// What showing a notification reads and records beyond the client itself; borrowed for one call.
pub const Context = struct {
    allocator: std.mem.Allocator,
    config: *const config_mod.Config,
    auto_colors: *auto_colors_mod.Store,
    records: Records,
    alert_effects: *const AlertEffects,
    active_source: ?window_id.WindowId,
};

/// Shows `notification` on one client under its type's or chat rule's settings; History lists it unless it's switched off.
pub fn notify(context: Context, client: *Client, notification: notification_mod.Notification) void {
    if (!isShown(context.config, notification.notification_type)) return;
    const settings = &context.config.notifications;
    const alert = alertFor(context.config, notification);
    var text_buffer: [notification_mod.TEXT_MAX]u8 = undefined;
    const named_text = notification_mod.text(notification, alert.customText(), context.config.shownName(client.character_name), &text_buffer);
    // A game line can name another of the user's characters, as a fleet invite from their main does.
    var hidden_buffer: [notification_mod.TEXT_MAX]u8 = undefined;
    const text = context.config.withHiddenNames(named_text, &hidden_buffer);
    const lead = if (alert.color_system_name) systemLead(context, notification, text, .assign) else null;
    const now: clock.Ticks = .now();
    const hold = holdFor(context, client, notification.notification_type, alert, now);

    if (rules.isRecordedInHistory(hold)) record(context, client, notification, text, alert, lead, now);
    if (hold != null) return;
    show(context, client, text, notification.notification_type, alert, lead, now) catch |err| {
        slog.err("Failed to show {s} notification for '{s}': {}", .{ @tagName(notification.notification_type), client.character_name, err });
        return;
    };
    if (isAlertRepeat(context.records.shown_alert_group.*, notification.alert_group)) return;
    context.records.shown_alert_group.* = notification.alert_group;
    if (notification.notification_type == .chat_intel and context.config.intel_panel.mute_sounds) return;

    const spoken_name: ?[]const u8 = if (settings.tts_speak_character_name and client.character_name.len > 0)
        (if (settings.tts_use_display_name) client.display_name else context.config.shownName(client.character_name))
    else
        null;
    context.alert_effects.play(settings, alert, text, spoken_name, notification_mod.categoryOf(notification.notification_type) == .chat);
}

/// Lists intel in `intel_history`, shown or not, measured from the nearest client; dropped with no client running.
pub fn listIntel(context: Context, intel_history: *history_mod.History, clients: []const Client, report: IntelReport) void {
    var distances: universe.Distances = undefined;
    // Any range, and any EVE client, muted or not: the panel lists every report.
    universe.measureDistances(report.system, universe.UNREACHED - 1, &distances);
    var positions: [nearest_mod.MAX_POSITIONS]?universe.SystemIndex = undefined;
    const client_count = @min(clients.len, positions.len);
    for (clients[0..client_count], positions[0..client_count]) |*candidate, *position| {
        position.* = if (candidate.is_eve_client) candidate.system else null;
    }
    // With none in reach, the first EVE client stands in.
    const nearest: NearestClient = if (nearest_mod.nearest(&distances, positions[0..client_count])) |found|
        .{ .client = &clients[found.first_index], .jumps = found.jumps }
    else
        .{ .client = firstEveClient(clients) orelse return, .jumps = null };
    const client = nearest.client;

    // The text leaves out 0 jumps, so an unknown distance is written as that.
    const written_jumps = nearest.jumps orelse 0;
    var jumps_buffer: [3]u8 = undefined;
    // A u8 is at most three digits.
    const jumps = std.mem.print(&jumps_buffer, "{d}", .{written_jumps}) catch unreachable;
    const notification: notification_mod.Notification = .{
        .notification_type = .chat_intel,
        .target = universe.systemName(report.system),
        .message = report.message,
        .jumps = jumps,
    };
    var text_buffer: [notification_mod.TEXT_MAX]u8 = undefined;
    var hidden_buffer: [notification_mod.TEXT_MAX]u8 = undefined;
    const text = context.config.withHiddenNames(notification_mod.defaultText(notification, &text_buffer), &hidden_buffer);
    intel_history.push(context.allocator, .{
        .source_window = client.window,
        .character_name = context.config.shownName(client.character_name),
        .text = text,
        .notification_type = .chat_intel,
        .timestamp = .now(),
        .character_color = client.character_color,
        .lead = systemLead(context, notification, text, .known_only),
        .system = report.system,
        .intel = .{ .jumps = nearest.jumps, .is_clear = report.is_clear, .linked_names = report.linked_names },
    }) catch |err| slog.err("Failed to list the intel on '{s}': {}", .{ universe.systemName(report.system), err });
}

/// Shows `notification` on every EVE client for a global user action; kept out of history, with its sound played once.
pub fn notifyAll(context: Context, clients: []Client, notification: notification_mod.Notification) void {
    if (!isShown(context.config, notification.notification_type)) return;
    const settings = &context.config.notifications;
    const alert = settings.alertFor(notification.notification_type);
    var text_buffer: [notification_mod.TEXT_MAX]u8 = undefined;
    const text = notification_mod.text(notification, alert.customText(), null, &text_buffer);

    const now: clock.Ticks = .now();
    var has_shown_any = false;
    for (clients) |*client| {
        if (!client.is_eve_client) continue;
        if (holdFor(context, client, notification.notification_type, alert, now) != null) continue;
        show(context, client, text, notification.notification_type, alert, null, now) catch |err| {
            slog.err("Failed to show {s} notification for '{s}': {}", .{ @tagName(notification.notification_type), client.character_name, err });
            continue;
        };
        has_shown_any = true;
    }
    if (has_shown_any) context.alert_effects.play(settings, alert, text, null, false);
}

/// Bypasses every suppression, shows hidden thumbnails and skips history and cycle tracking; alerts play once, not per client.
pub fn showTest(context: Context, clients: []Client, notification_type: notification_mod.Kind, alert: config_mod.Alert) !void {
    const example = notification_mod.sample(notification_type);
    var text_buffer: [notification_mod.TEXT_MAX]u8 = undefined;
    var spoken_buffer: [notification_mod.TEXT_MAX]u8 = undefined;
    var spoken: ?[]const u8 = null;
    const now: clock.Ticks = .now();
    // A permanent (0) duration would never clear a test.
    const duration_ms = if (alert.duration_ms == 0) TEST_PERMANENT_FALLBACK_MS else alert.duration_ms;

    for (clients) |*client| {
        if (!client.is_eve_client) continue;
        const character_name: ?[]const u8 = if (client.character_name.len > 0) context.config.shownName(client.character_name) else notification_mod.SAMPLE_CHARACTER;
        const text = notification_mod.text(example, alert.customText(), character_name, &text_buffer);
        if (spoken == null) {
            @memcpy(spoken_buffer[0..text.len], text);
            spoken = spoken_buffer[0..text.len];
        }
        var entry: stack.ActiveNotification = .fromConfig(try context.allocator.dupe(u8, text), notification_type, alert, now, duration_ms);
        entry.reveals_thumbnail = true;
        if (alert.color_system_name) entry.lead = systemLead(context, example, text, .assign);
        push(context.allocator, client, entry);
    }

    const speech = spoken orelse notification_mod.text(example, alert.customText(), notification_mod.SAMPLE_CHARACTER, &spoken_buffer);
    context.alert_effects.playUnmuted(&context.config.notifications, alert, speech, null, false);
}

/// Null when the text doesn't start with a system.
fn systemLead(context: Context, notification: notification_mod.Notification, text: []const u8, coloring: SystemColoring) ?notification_mod.Lead {
    const length = notification_mod.systemLeadLength(notification, text) orelse return null;
    const system_name = text[0..length];
    // The thumbnails and panels alike, as the panels' differ only with no thumbnails; the client list works out its own.
    const colors = context.config.panelColors();
    const color = switch (coloring) {
        .assign => context.auto_colors.systemNameColor(context.config, colors, system_name),
        .known_only => context.auto_colors.knownSystemNameColor(context.config, colors, system_name),
    };
    return .{ .length = length, .color = color };
}

/// Feedback for the user's own actions shows whenever alerts are on, Simple Mode included.
fn isShown(config: *const config_mod.Config, notification_type: notification_mod.Kind) bool {
    if (notification_mod.isUserAction(notification_type)) return config.notifications.enabled;
    return config.showsGameAlerts();
}

fn firstEveClient(clients: []const Client) ?*const Client {
    for (clients) |*client| {
        if (client.is_eve_client) return client;
    }
    return null;
}

fn isAlertRepeat(shown_group: ?u64, alert_group: ?u64) bool {
    const shown = shown_group orelse return false;
    const group = alert_group orelse return false;
    return shown == group;
}

/// A rule removed since the alert was raised falls back to the type's settings.
fn alertFor(config: *const config_mod.Config, notification: notification_mod.Notification) config_mod.Alert {
    const chat_rules = config.chat_alerts.items;
    if (notification.chat_rule_index) |index| {
        if (index < chat_rules.len) return chat_rules[index].alert;
    }
    return config.notifications.alertFor(notification.notification_type);
}

fn holdFor(context: Context, client: *const Client, notification_type: notification_mod.Kind, alert: config_mod.Alert, now: clock.Ticks) ?rules.Hold {
    return rules.holdReason(&context.config.notifications, alert, .{
        .is_muted = context.config.isNotificationMuted(client.character_name),
        .is_focused = client.window == context.active_source,
        .since_click_ms = now.elapsedSince(client.last_click_time),
        .is_throttled = client.notifications.isThrottled(notification_type, alert.throttle_ms, now),
    });
}

/// Once per alert group, so other clients' copies aren't listed again.
fn record(context: Context, client: *const Client, notification: notification_mod.Notification, text: []const u8, alert: config_mod.Alert, lead: ?notification_mod.Lead, now: clock.Ticks) void {
    // Intel belongs to the Intel Panel and the map, which list every report through listIntel.
    if (notification.notification_type == .chat_intel) return;
    if (isAlertRepeat(context.records.recorded_alert_group.*, notification.alert_group)) return;
    context.records.recorded_alert_group.* = notification.alert_group;
    // Null uses the type's own colour; only a chat rule sets its own.
    const text_color = if (notification.chat_rule_index != null) alert.text_color else null;
    context.records.history.push(context.allocator, .{
        .source_window = client.window,
        .character_name = context.config.shownName(client.character_name),
        .text = text,
        .notification_type = notification.notification_type,
        .timestamp = now,
        .character_color = client.character_color,
        .text_color = text_color,
        .lead = lead,
    }) catch |err| slog.err("Failed to list an alert in the history: {}", .{err});
}

fn show(context: Context, client: *Client, text: []const u8, notification_type: notification_mod.Kind, alert: config_mod.Alert, lead: ?notification_mod.Lead, now: clock.Ticks) !void {
    client.notifications.markShown(notification_type, now);

    var entry: stack.ActiveNotification = .fromConfig(try context.allocator.dupe(u8, text), notification_type, alert, now, alert.duration_ms);
    entry.lead = lead;
    push(context.allocator, client, entry);

    // Game events feed the "cycle to recently notified" queue; feedback on the user's own action must not.
    if (!notification_mod.isUserAction(notification_type)) context.records.notified_queue.track(context.allocator, client.character_name, now);

    slog.debug("Queued notification for {s}: [{s}] {f} (border_color_override: {?})", .{ client.character_name, @tagName(notification_type), log.gameText(text), alert.border_color });
}

fn push(allocator: std.mem.Allocator, client: *Client, entry: stack.ActiveNotification) void {
    client.notifications.push(allocator, entry);
    client.revision +%= 1;
}

const testing = std.testing;
const name_book = @import("../clients/name_book.zig");

/// What notify reads and records, for one test: a profile built in memory, with every alert silent.
const TestRecords = struct {
    profile: config_mod.Config,
    auto_colors: auto_colors_mod.Store,
    history: history_mod.History = .{},
    notified_queue: notified_queue_mod.NotifiedQueue = .{},
    shown_alert_group: ?u64 = null,
    recorded_alert_group: ?u64 = null,
    alert_effects: AlertEffects = .{ .is_muted = true },

    /// `json_text` is the profile.
    fn init(json_text: []const u8) !TestRecords {
        return .{
            .profile = try .buildConfigFromJson(testing.allocator, json_text, "Test"),
            .auto_colors = .init(testing.allocator, testing.io),
        };
    }

    fn deinit(self: *TestRecords) void {
        self.history.deinit(testing.allocator);
        self.notified_queue.deinit(testing.allocator);
        self.auto_colors.deinit();
        self.profile.deinit();
    }

    /// Borrows from self, which mustn't move while it's used.
    fn context(self: *TestRecords) Context {
        return .{
            .allocator = testing.allocator,
            .config = &self.profile,
            .auto_colors = &self.auto_colors,
            .records = .{
                .history = &self.history,
                .notified_queue = &self.notified_queue,
                .shown_alert_group = &self.shown_alert_group,
                .recorded_alert_group = &self.recorded_alert_group,
            },
            .alert_effects = &self.alert_effects,
            .active_source = null,
        };
    }
};

/// `character_name` is borrowed; the caller frees its notifications.
fn testClient(window: usize, character_name: []const u8) Client {
    return .{ .window = .fromInt(window), .is_eve_client = true, .character_name = character_name, .logged_in_at = .{}, .inactive_since = .{} };
}

test "one alert shown on several clients is listed in History once" {
    var records: TestRecords = try .init("{}");
    defer records.deinit();
    var clients = [_]Client{ testClient(1, "Alpha"), testClient(2, "Beta") };
    defer for (&clients) |*client| client.notifications.deinit(testing.allocator);

    for (&clients) |*client| notify(records.context(), client, .{ .notification_type = .fleet_invite, .alert_group = 7 });
    try testing.expectEqual(1, records.history.entries.items.len);
    for (clients) |client| try testing.expectEqual(1, client.notifications.items().len);
    try testing.expectEqual(7, records.shown_alert_group.?);
}

test "intel no client can reach is listed without a distance, and intel in a client's own system at 0 jumps" {
    var records: TestRecords = try .init("{}");
    defer records.deinit();
    const jita = universe.findSystem("Jita") orelse return error.TestUnknownSystem;
    var client = testClient(1, "Alpha");
    listIntel(records.context(), &records.history, &.{client}, .{ .system = jita, .message = "Jita gang", .is_clear = false });
    try testing.expectEqual(null, records.history.entries.items[0].jumps());
    try testing.expectEqualStrings("Jita: gang", records.history.entries.items[0].text());

    client.system = jita;
    listIntel(records.context(), &records.history, &.{client}, .{ .system = jita, .message = "Jita gang", .is_clear = false });
    try testing.expectEqual(0, records.history.entries.items[0].jumps());
}

test "a throttled repeat is listed in History but not shown again" {
    var records: TestRecords = try .init("{}");
    defer records.deinit();
    var client = testClient(1, "Alpha");
    defer client.notifications.deinit(testing.allocator);

    notify(records.context(), &client, .{ .notification_type = .fleet_invite });
    notify(records.context(), &client, .{ .notification_type = .fleet_invite });
    try testing.expectEqual(2, records.history.entries.items.len);
    try testing.expectEqual(1, client.notifications.items().len);
}

test "a muted character's alert is neither shown nor listed" {
    var records: TestRecords = try .init(
        \\{"characters": [{"name": "Alpha", "notificationsMuted": true}]}
    );
    defer records.deinit();
    var client = testClient(1, "Alpha");
    defer client.notifications.deinit(testing.allocator);

    notify(records.context(), &client, .{ .notification_type = .fleet_invite });
    try testing.expectEqual(0, records.history.entries.items.len);
    try testing.expectEqual(0, client.notifications.items().len);
    try testing.expectEqual(0, client.revision);
}

test "Simple Mode shows feedback for the user's own actions but not game alerts" {
    var records: TestRecords = try .init("{}");
    defer records.deinit();
    records.profile.is_simple_mode = true;
    var client = testClient(1, "Alpha");
    defer client.notifications.deinit(testing.allocator);

    notify(records.context(), &client, .{ .notification_type = .fleet_invite });
    try testing.expectEqual(0, client.notifications.items().len);
    notify(records.context(), &client, .{ .notification_type = .hotkey_suspend });
    try testing.expectEqual(1, client.notifications.items().len);
}

test "notify shows intel but leaves it to the Intel Panel to list" {
    var records: TestRecords = try .init("{}");
    defer records.deinit();
    var client = testClient(1, "Alpha");
    defer client.notifications.deinit(testing.allocator);

    notify(records.context(), &client, .{ .notification_type = .chat_intel, .target = "Jita", .message = "red" });
    try testing.expectEqual(0, records.history.entries.items.len);
    try testing.expectEqual(1, client.notifications.items().len);
}

test "only a game event queues its character for cycling to notified clients, not a user action's feedback" {
    var records: TestRecords = try .init("{}");
    defer records.deinit();
    var client = testClient(1, "Alpha");
    defer client.notifications.deinit(testing.allocator);

    notify(records.context(), &client, .{ .notification_type = .profile_switch, .target = "Mining" });
    try testing.expectEqual(0, records.notified_queue.entries.items.len);
    notify(records.context(), &client, .{ .notification_type = .fleet_invite });
    try testing.expectEqual(1, records.notified_queue.entries.items.len);
}

test "an alert from a chat rule removed since takes its type's settings" {
    var records: TestRecords = try .init("{}");
    defer records.deinit();
    const alert = alertFor(&records.profile, .{ .notification_type = .chat_keyword, .chat_rule_index = 3 });
    try testing.expectEqual(records.profile.notifications.alertFor(.chat_keyword).duration_ms, alert.duration_ms);
}

test "notifyAll shows on EVE clients only and lists nothing" {
    var records: TestRecords = try .init("{}");
    defer records.deinit();
    var clients = [_]Client{ testClient(1, "Alpha"), testClient(2, "") };
    clients[1].is_eve_client = false;
    defer for (&clients) |*client| client.notifications.deinit(testing.allocator);

    notifyAll(records.context(), &clients, .{ .notification_type = .hotkey_suspend, .state = .suspended });
    try testing.expectEqual(1, clients[0].notifications.items().len);
    try testing.expectEqual(0, clients[1].notifications.items().len);
    try testing.expectEqual(0, records.history.entries.items.len);
}

test "a test of a permanent alert still clears, and shows hidden thumbnails" {
    var records: TestRecords = try .init("{}");
    defer records.deinit();
    var client = testClient(1, "Alpha");
    defer client.notifications.deinit(testing.allocator);

    try showTest(records.context(), (&client)[0..1], .fleet_invite, .{ .duration_ms = 0 });
    const shown = client.notifications.items();
    try testing.expectEqual(1, shown.len);
    try testing.expectEqual(TEST_PERMANENT_FALLBACK_MS, shown[0].duration_ms);
    try testing.expect(shown[0].reveals_thumbnail);
    try testing.expectEqual(0, records.history.entries.items.len);
}

test "while names are hidden, an alert shows and lists the user's characters as their stand-ins" {
    var records: TestRecords = try .init(
        \\{"formatVersion": 11, "notifications": {"typeConfigs": {"FleetInvite": {"customText": "{character} invited by {pilot}"}}}}
    );
    defer records.deinit();
    var book: name_book.NameBook = .{};
    defer book.deinit(testing.allocator);
    try book.add(testing.allocator, "Alpha");
    try book.add(testing.allocator, "Bravo");
    records.profile.name_book = &book;
    var client = testClient(1, "Alpha");
    defer client.notifications.deinit(testing.allocator);

    notify(records.context(), &client, .{ .notification_type = .fleet_invite, .source = "Bravo" });
    const entry = &records.history.entries.items[0];
    try testing.expectEqualStrings("Pilot 1", entry.characterName());
    try testing.expectEqualStrings("Pilot 1 invited by Pilot 2", entry.text());
    try testing.expectEqualStrings("Pilot 1 invited by Pilot 2", client.notifications.items()[0].text);
}
