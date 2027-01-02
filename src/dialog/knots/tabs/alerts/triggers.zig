//! The card of an event with settings no other alert has, mostly for when it fires; main thread only.
const ui = @import("ui");
const notification = @import("../../../../notifications/notification.zig");
const lang = @import("../../../../lang/lang.zig");
const widgets = @import("../../widgets.zig");
const window_mod = @import("../../window.zig");

const Window = window_mod.Window;

const TRAVEL_MODE = "Travel Mode";
const CATCH_UP_WINDOW = "Catch-Up Window";
const GROUP_MUST_BE = "Group Must Be";
const IDLE_TIME = "Idle Time";
const SILENCE_WINDOW = "Silence Window";
const EXCLUDE_WEAPONS = "Exclude Weapons";
/// Every row's, for the search, which only sees the selected event's card.
const LABELS = [_][]const u8{ TRAVEL_MODE, CATCH_UP_WINDOW, GROUP_MUST_BE, IDLE_TIME, SILENCE_WINDOW, EXCLUDE_WEAPONS };

const Trigger = enum { travel, mining_idle, mining_stopped, stopped_shooting, damage };

/// Draws nothing for most events.
pub fn show(window: *Window, context: *ui.Frame, event: notification.Kind) !void {
    const trigger = triggerOf(event) orelse return;
    const card = try window.widgets.openCard(context, "Only for This Alert", .{});
    const profile = window.session.profile();
    switch (trigger) {
        .travel => try travel(window, context),
        .mining_idle => {
            window.widgets.describeRow("How long a laser can sit idle.");
            try window.bind.number(context, profile.child("mining"), "idle_alert_window_seconds", IDLE_TIME, .{ .unit = "s" });
        },
        .mining_stopped => {
            window.widgets.describeRow("How long without mining.");
            try window.bind.number(context, profile.child("mining"), "stopped_alert_window_seconds", SILENCE_WINDOW, .{ .unit = "s" });
        },
        .stopped_shooting => {
            window.widgets.describeRow("Without a shot, after 15 s of shooting.");
            try window.bind.number(context, profile.child("combat"), "stopped_alert_window_seconds", SILENCE_WINDOW, .{ .unit = "s" });
        },
        .damage => {
            window.widgets.describeRow("Shared by Taking Damage and Attacked by Player.");
            const weapons = try window.widgets.openStackedBinding(context, .str("knots.alerts.weapons"), EXCLUDE_WEAPONS);
            try window.bind.textBox(context, profile.child("combat"), "damage_alert_excluded_weapons", "e.g. Smartbomb, Warp Scrambler");
            try weapons.close(context);
        },
    }
    try card.close(context);
}

/// Adds every event's own rows to the section being drawn for the search.
pub fn captureLabels(window: *Window) void {
    for (LABELS) |label| window.search.captureText(lang.text(label));
}

fn triggerOf(event: notification.Kind) ?Trigger {
    if (event == .travel_left_behind) return .travel;
    if (event == .mining_idle) return .mining_idle;
    if (event == .mining_stopped) return .mining_stopped;
    if (event == .stopped_shooting) return .stopped_shooting;
    return if (event == .taking_damage or event == .attacked_by_player) .damage else null;
}

fn travel(window: *Window, context: *ui.Frame) !void {
    const settings = window.session.profile().child("travel");
    window.widgets.describeRow("Watches for characters left behind on a jump.");
    try window.bind.toggle(context, settings, "enabled", TRAVEL_MODE);
    const options = try widgets.openGroup(context, .str("knots.alerts.travel"), settings.get("enabled"));
    window.widgets.describeRow("How long one can fall behind.");
    try window.bind.number(context, settings, "window_seconds", CATCH_UP_WINDOW, .{ .unit = "s" });
    window.widgets.describeRow("How much of it must jump together.");
    const group = try window.widgets.openWrappingBinding(context, .str("knots.alerts.travel.group"), GROUP_MUST_BE);
    switch (settings.get("threshold_mode")) {
        .percent => try window.bind.numberBox(context, settings, "threshold_percent", .{}),
        .count => try window.bind.numberBox(context, settings, "threshold_count", .{}),
    }
    try window.bind.segmentedBox(context, settings, "threshold_mode", &.{ "%", "Count" });
    try group.close(context);
    try options.close(context);
}
