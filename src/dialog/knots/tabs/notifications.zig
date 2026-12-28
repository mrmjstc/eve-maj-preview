//! The configuration window's Alert Options tab: the switch for every alert, and spoken alerts; main thread only.
const ui = @import("ui");
const config = @import("../../../config.zig");
const session = @import("../session.zig");
const style = @import("../style.zig");
const chatlog = @import("chatlog.zig");
const lang = @import("../../../lang/lang.zig");
const window_mod = @import("../window.zig");
const log = @import("../../../log.zig");

const Button = ui.component.Button;
const NotificationRef = session.Ref(config.Notifications);
const Window = window_mod.Window;
const slog = log.Scoped("dialog_knots");

/// TTS Speed's steps as SAPI rates, -10 to 10, where every 10 steps speaks three times as fast.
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
    if (!window.session.global().target.chatlog.enabled) {
        try window.widgets.noticeWithButton(context, .src(@src()), "Without Log Monitoring, only alerts for your own actions, like Profile Switch, are shown.", "Go to Log Monitoring", chatlog.PLACE);
    }
    try system(window, context);
    try speech(window, context);
}

fn system(window: *Window, context: *ui.Frame) !void {
    const ref = window.session.profile().child("notifications");
    const section = try window.widgets.openSection(context, "Alerts", "Alerts for game events like fleet invites. Set each one up on Game Events.", &style.section);
    try window.bind.toggle(context, ref, "enabled", "Enable Alerts");
    // The alert text's placement and font are edited from the Alert part of the Appearance tab's thumbnail preview.
    const options = try window.widgets.openGroup(context, .src(@src()), ref.get("enabled"));
    try window.bind.number(context, ref, "suppress_click_duration_ms", "Suppress After Click For", .{ .shows_seconds = true, .unit = "s" });
    try window.widgets.hintText(context, .src(@src()), "How long Suppress After Click, on each game event, holds back alerts for a character you click.");
    try window.bind.number(context, ref, "notified_cycle_retention_seconds", "Keep in Alerted Characters For", .{ .unit = "s" });
    try window.widgets.hintText(context, .src(@src()), "How long after an alert the Alerted Characters hotkeys still reach a character.");
    try options.close(context);
    try section.close(context);
}

fn speech(window: *Window, context: *ui.Frame) !void {
    const section = try window.widgets.openSection(context, "Text-to-Speech", "Reads alerts aloud. Turn it on per event with Speak Aloud on Game Events.", &style.section);
    const ref = window.session.profile().child("notifications");
    // Speech only means something while alerts fire, so the section dims with them.
    const options = try window.widgets.openGroup(context, .src(@src()), ref.get("enabled"));
    try window.bind.toggle(context, ref, "tts_speak_character_name", "Prefix Spoken Alerts with the Character Name");
    try window.widgets.hintText(context, .src(@src()), "So you know which character an alert is about.");
    const display_name = try window.widgets.openGroup(context, .src(@src()), ref.get("tts_speak_character_name"));
    try window.bind.toggle(context, ref, "tts_use_display_name", "Speak Display Name Instead of Character Name");
    try window.widgets.hintText(context, .src(@src()), "Uses the Display Name set on the Characters tab.");
    try display_name.close(context);
    try window.bind.slider(context, ref, "tts_volume", "Volume", .{ .display = .percent });
    try window.widgets.hintText(context, .src(@src()), "Only affects spoken alerts.");
    try speed(window, context, ref);
    try window.widgets.hintText(context, .src(@src()), "Slow is about 20% slower than Normal, and Fast about 25% faster.");
    try window.bind.number(context, ref, "tts_max_waiting", "Max Alerts Waiting to Speak", .{ .unit = "alerts", .singular_unit = "alert" });
    try window.widgets.hintText(context, .src(@src()), "Past this, the oldest waiting alert is skipped so new ones aren't delayed.");
    const test_row = try window.widgets.openBinding(context, .src(@src()), "Test Voice");
    if ((try context.interact(Button{ .key = .src(@src()), .label = lang.text("\u{25B6} Test"), .style = &style.plain_button })).clicked) testVoice(window);
    try test_row.close(context);
    try window.widgets.hintText(context, .src(@src()), "Speaks a sample alert with the settings above, saved or not.");
    try options.close(context);
    try section.close(context);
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
    const row = try window.widgets.openBinding(context, .str("knots.notifications.tts_speed"), "Speed");
    const current: i8 = ref.get("tts_rate");
    var nearest_index: usize = 0;
    for (SPEEDS, 0..) |step, index| {
        if (@abs(@as(i16, step.rate) - current) < @abs(@as(i16, SPEEDS[nearest_index].rate) - current)) nearest_index = index;
    }
    if (try window.widgets.segmented(context, .str("knots.notifications.tts_speed.steps"), &SPEED_LABELS, nearest_index)) |picked| ref.set("tts_rate", SPEEDS[picked].rate);
    try row.close(context);
}
