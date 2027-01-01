//! The Alerts tab's Timing and Voice page: what every alert shares, and how the spoken ones sound; main thread only.
const ui = @import("ui");
const config = @import("../../../config.zig");
const session = @import("../session.zig");
const style = @import("../style.zig");
const chatlog = @import("chatlog.zig");
const lang = @import("../../../lang/lang.zig");
const widgets = @import("../widgets.zig");
const window_mod = @import("../window.zig");
const log = @import("../../../log.zig");

const Button = ui.component.Button;
const NotificationRef = session.Ref(config.Notifications);
const Window = window_mod.Window;
const slog = log.Scoped("dialog_knots");

/// Speed's steps as SAPI rates, -10 to 10, where every 10 steps speaks three times as fast.
const SPEEDS = [_]Speed{
    .{ .label = "Slow", .rate = -2 },
    .{ .label = "Normal", .rate = 0 },
    .{ .label = "Fast", .rate = 2 },
};
const SPEED_LABELS = blk: {
    var labels: [SPEEDS.len][]const u8 = undefined;
    for (SPEEDS, &labels) |step, *label| label.* = step.label;
    break :blk labels;
};

const Speed = struct { label: []const u8, rate: i8 };

pub fn show(window: *Window, context: *ui.Frame) !void {
    const ref = window.session.profile().child("notifications");
    try logsNotice(window, context, .str("knots.alert_options.logs"));
    const options = try window.widgets.openPageGroup(context, .str("knots.alert_options.all"), ref.get("enabled"));
    var columns = try window.widgets.openColumns(context, .str("knots.alert_options.columns"));
    try timing(window, context, ref);
    try columns.next(context);
    try speech(window, context, ref);
    try columns.close(context);
    try options.close(context);
}

/// Over a page of game events, most of which come from EVE's logs.
pub fn logsNotice(window: *Window, context: *ui.Frame, key: ui.Key) !void {
    if (window.session.global().target.chatlog.enabled) return;
    try window.widgets.noticeWithButton(context, key, "Without Log Monitoring, only alerts for your own actions, like Profile Switch, are shown.", "Go to Log Monitoring", chatlog.PLACE);
}

fn timing(window: *Window, context: *ui.Frame, ref: NotificationRef) !void {
    const card = try window.widgets.openCard(context, "Timing", .{});
    window.widgets.describeRow("Holds back alerts for a character you just clicked, where Suppress After Click is on.");
    try window.bind.number(context, ref, "suppress_click_duration_ms", "Suppress After Click For", .{ .shows_seconds = true, .unit = "s" });
    window.widgets.describeRow("How long after an alert the Alerted Characters keys still reach a character.");
    try window.bind.number(context, ref, "notified_cycle_retention_seconds", "Keep in Alerted Characters For", .{ .unit = "s" });
    try card.close(context);
}

fn speech(window: *Window, context: *ui.Frame, ref: NotificationRef) !void {
    const card = try window.widgets.openCard(context, "Spoken Alerts", .{ .hint = "For alerts with Speak on." });
    window.widgets.describeRow("So you know which character an alert is about.");
    try window.bind.toggle(context, ref, "tts_speak_character_name", "Say the Character's Name First");
    const display_name = try widgets.openGroup(context, .str("knots.alert_options.display_name"), ref.get("tts_speak_character_name"));
    window.widgets.describeRow("The one set on Characters, in place of the character's name.");
    try window.bind.toggle(context, ref, "tts_use_display_name", "Say the Display Name");
    try display_name.close(context);
    window.widgets.describeRow("Only affects spoken alerts.");
    try window.bind.slider(context, ref, "tts_volume", "Volume", .{ .display = .percent });
    try speed(window, context, ref);
    window.widgets.describeRow("Past this, the oldest is skipped so new ones aren't delayed.");
    try window.bind.number(context, ref, "tts_max_waiting", "Max Alerts Waiting to Speak", .{});
    window.widgets.describeRow("Speaks a sample alert with these settings, saved or not.");
    const test_row = try window.widgets.openBinding(context, .str("knots.alert_options.test"), "Test Voice");
    if ((try context.interact(Button{ .key = .str("knots.alert_options.test.button"), .label = lang.text("\u{25B6} Test"), .style = &style.plain_button })).clicked) testVoice(window);
    try test_row.close(context);
    try card.close(context);
}

fn testVoice(window: *Window) void {
    const notifier = window.session.notifier() orelse {
        slog.warn("Failed to test the voice: the app isn't running", .{});
        return;
    };
    notifier.testVoice(&window.session.profile().target.notifications);
}

/// Named steps rather than the raw rate; a rate saved between steps shows the nearest one until another is picked.
fn speed(window: *Window, context: *ui.Frame, ref: NotificationRef) !void {
    window.widgets.describeRow("About 20% slower or 25% faster than Normal.");
    const row = try window.widgets.openBinding(context, .str("knots.alert_options.speed"), "Speed");
    const current: i8 = ref.get("tts_rate");
    var nearest_index: usize = 0;
    for (SPEEDS, 0..) |step, index| {
        if (@abs(@as(i16, step.rate) - current) < @abs(@as(i16, SPEEDS[nearest_index].rate) - current)) nearest_index = index;
    }
    if (try window.widgets.segmented(context, .str("knots.alert_options.speed.steps"), &SPEED_LABELS, nearest_index)) |picked| ref.set("tts_rate", SPEEDS[picked].rate);
    try row.close(context);
}
