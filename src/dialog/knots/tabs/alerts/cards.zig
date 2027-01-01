//! The selected alert's settings, the same for a game event's and a chat rule's: what you see, when it shows and what you hear; main thread only.
const std = @import("std");
const ui = @import("ui");
const list_look = @import("../../../../panels/list_look.zig");
const notification = @import("../../../../notifications/notification.zig");
const palette = @import("../../../../palette.zig");
const theme = @import("../../../../panels/theme.zig");
const style = @import("../../style.zig");
const widgets = @import("../../widgets.zig");
const subject_mod = @import("subject.zig");
const triggers = @import("triggers.zig");
const picture = @import("../thumbnails/picture.zig");
const lang = @import("../../../../lang/lang.zig");
const window_mod = @import("../../window.zig");

const AlertRef = subject_mod.AlertRef;
const Button = ui.component.Button;
const Subject = subject_mod.Subject;
const Window = window_mod.Window;

/// `page_name`: tells the cards' keys from the other page's, which the search draws in the same frame.
pub fn show(window: *Window, context: *ui.Frame, comptime page_name: []const u8, subject: Subject) !void {
    const alert = subject.alert(window);
    const kind = subject.kind(window);
    var columns = try window.widgets.openNarrowColumns(context, .str("knots.alerts.columns:" ++ page_name));
    const seen = try window.widgets.openNamedCard(context, "What You See:" ++ page_name, "What You See", .{});
    try whatYouSee(window, context, alert, kind);
    try seen.close(context);
    switch (subject) {
        .event => |event| try triggers.show(window, context, event),
        .rule => {},
    }
    try columns.next(context);
    const timing = try window.widgets.openNamedCard(context, "When:" ++ page_name, "When", .{});
    try when(window, context, subject, alert);
    try timing.close(context);
    const heard = try window.widgets.openNamedCard(context, "What You Hear:" ++ page_name, "What You Hear", .{});
    try whatYouHear(window, context, subject, alert);
    try heard.close(context);
    try columns.close(context);
}

fn whatYouSee(window: *Window, context: *ui.Frame, alert: AlertRef, kind: notification.Kind) !void {
    window.widgets.describeRow("On thumbnails and in the Client List.");
    try window.bind.toggle(context, alert, "show_text", "Show Text");
    const shown_text = try window.widgets.openGroup(context, ui.Key.str("knots.alerts.text").indexed(alert.index), alert.get("show_text"));
    try textColors(window, context, alert);
    if (kind == .chat_intel) {
        window.widgets.describeRow("The same color as on thumbnails.");
        try window.bind.toggle(context, alert, "color_system_name", "Color System Name");
    }
    try shown_text.close(context);

    window.widgets.describeRow("Marks the thumbnail while it lasts.");
    const border = try window.widgets.openBinding(context, ui.Key.str("knots.alerts.border").indexed(alert.index), "Show Border");
    window.widgets.useRowPart(lang.text("Color"));
    try window.bind.optionalColorBox(context, alert, "border_color", picture.inheritedAlertColor(window.session.profile().target));
    window.widgets.useRowPart(null);
    try window.bind.toggle(context, alert, "show_border", "");
    const is_label_clicked = border.is_clicked;
    try border.close(context);
    if (is_label_clicked) alert.set("show_border", !alert.get("show_border"));
    const border_look = try window.widgets.openGroup(context, ui.Key.str("knots.alerts.border_look").indexed(alert.index), alert.get("show_border"));
    window.widgets.describeRow("Makes the border blink.");
    try window.bind.toggle(context, alert, "flash_border", "Flash Border");
    try border_look.close(context);

    window.widgets.describeRow("Even if hidden, while the alert lasts.");
    try window.bind.toggle(context, alert, "show_hidden_thumbnail", "Show Hidden Thumbnail");
}

/// The text's colour and, where the Client List shows, the chip's behind it there.
fn textColors(window: *Window, context: *ui.Frame, alert: AlertRef) !void {
    const profile = window.session.profile().target;
    const shows_chip = window.session.showsClientList();
    window.widgets.describeRow(if (shows_chip) "The chip is behind it in the Client List." else "Reset uses the color every alert shares.");
    const colors = try window.widgets.openBinding(context, ui.Key.str("knots.alerts.colors").indexed(alert.index), if (shows_chip) "Text and Chip Color" else "Text Color");
    if (shows_chip) window.widgets.useRowPart(lang.text("Text"));
    try window.bind.optionalColorBox(context, alert, "text_color", profile.notifications.color);
    if (shows_chip) {
        window.widgets.useRowPart(lang.text("Chip"));
        try window.bind.optionalColorBox(context, alert, "chip_color", list_look.pillFill(theme.chosen(profile.panel_theme), alert.get("border_color") orelse palette.ERROR, profile.list_view.notification_chip_color));
    }
    try colors.close(context);
}

fn when(window: *Window, context: *ui.Frame, subject: Subject, alert: AlertRef) !void {
    window.widgets.describeRow("0 keeps it until dismissed.");
    try window.bind.number(context, alert, "duration_ms", "Duration", .{ .shows_seconds = true, .unit = "s" });
    switch (subject) {
        .event => {
            window.widgets.describeRow("Repeats sooner don't alert.");
            try window.bind.number(context, alert, "throttle_ms", "Cooldown", .{ .shows_seconds = true, .unit = "s" });
        },
        .rule => |index| {
            window.widgets.describeRow("The same system or keyword stays quiet this long.");
            try window.bind.number(context, subject_mod.ruleAt(window, index), "cooldown_ms", "Cooldown", .{ .shows_seconds = true, .unit = "s" });
        },
    }
    window.widgets.describeRow("While you're on that character.");
    try window.bind.toggle(context, alert, "suppress_when_focused", "Suppress While Focused");
    const suppress_seconds = @as(f64, @floatFromInt(window.session.profile().target.notifications.suppress_click_duration_ms)) / 1000;
    const arena = context.arena();
    window.widgets.describeRowAs(try lang.format(arena, "For {n} s after you click it.", .{ .n = try arena.print("{d}", .{suppress_seconds}) }));
    try window.bind.toggle(context, alert, "suppress_when_clicked", "Suppress After Click");
}

fn whatYouHear(window: *Window, context: *ui.Frame, subject: Subject, alert: AlertRef) !void {
    window.widgets.describeRow("Reads the text out.");
    if (try window.bind.toggleWithLink(context, alert, "tts_enabled", "Speak Aloud", "Voice \u{203A}")) window.widgets.requestPlace(context, .{ .page = .alert_options });
    window.widgets.describeRow("A WAV or MP3 file.");
    try window.bind.toggle(context, alert, "sound_enabled", "Play Custom Sound");
    const custom = try window.widgets.openGroup(context, ui.Key.str("knots.alerts.sound").indexed(alert.index), alert.get("sound_enabled"));
    try soundFile(window, context, subject, alert);
    try window.bind.slider(context, alert, "sound_volume", "Volume", .{ .display = .percent });
    try custom.close(context);
}

fn soundFile(window: *Window, context: *ui.Frame, subject: Subject, alert: AlertRef) !void {
    const key = ui.Key.str("knots.alerts.sound_file").indexed(alert.index);
    const path = alert.get("sound_path") orelse "";
    if (path.len > 0) {
        // The file's name only; the full path is what's saved.
        const file_name = std.Io.Dir.path.basename(path);
        window.widgets.describeRowAs(try widgets.fittedText(context, file_name, &style.row_hint, widgets.measuredBox(context.ui(), key).w() - style.SOUND_FILE_MARGIN));
    } else if (alert.get("sound_enabled")) {
        window.widgets.warnRow(lang.text("None yet, so nothing plays."));
    } else {
        window.widgets.describeRow("None");
    }
    const row = try window.widgets.openBinding(context, key, "Sound File");
    if ((try context.interact(Button{ .key = key.indexed(20), .label = lang.text("Browse"), .style = &style.plain_button })).clicked) window.host.browseSoundFile(subject.soundTarget());
    if (path.len > 0 and try widgets.crossButton(context, key.indexed(21), lang.text("Clear Sound File"))) alert.set("sound_path", null);
    try row.close(context);
}
