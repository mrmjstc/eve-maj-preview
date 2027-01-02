//! The Game Alerts page's list: a table with a row for each event, whose name picks it, and a checkbox for each way it can reach you; main thread only.
const std = @import("std");
const ui = @import("ui");
const notification = @import("../../../../notifications/notification.zig");
const style = @import("../../style.zig");
const widgets = @import("../../widgets.zig");
const names = @import("names.zig");
const subject_mod = @import("subject.zig");
const lang = @import("../../../../lang/lang.zig");
const window_mod = @import("../../window.zig");

const Button = ui.component.Button;
const Rect = ui.component.Rect;
const Subject = subject_mod.Subject;
const Text = ui.component.Text;
const Window = window_mod.Window;

const COLUMN_LABELS = [_][]const u8{ "On", "Border", "Sound", "Speak" };
/// What a table holds beside its names.
const CHROME_WIDTH = 2 * style.SECTION_EDGE + COLUMN_LABELS.len * style.ALERT_COLUMN_WIDTH + style.ROW_INSET;

pub const Header = struct {
    /// English.
    title: []const u8,
    /// Nothing above it to be set apart from.
    is_first: bool = false,
};

/// Fits every game event's name in the chosen language.
pub fn width(context: *ui.Frame) !f32 {
    var widest: f32 = 0;
    for (names.GAME_KINDS) |kind| widest = @max(widest, try widgets.textWidth(context, lang.text(names.short(kind)), &style.alert_name_selected));
    return @min(@max(@ceil(widest) + CHROME_WIDTH, style.ALERT_TABLE_WIDTH), style.ALERT_TABLE_MAX_WIDTH);
}

/// Over a run of rows.
pub fn header(context: *ui.Frame, key: ui.Key, options: Header) !void {
    const line = Rect{ .key = key, .style = if (options.is_first) &style.table_group_header else &style.table_group_header_next };
    _ = try line.open(context);
    try context.e(Text{ .selectable = false, .key = key.indexed(20), .content = lang.text(options.title), .style = &style.table_group_title });
    for (COLUMN_LABELS, 0..) |label, index| try widgets.boxedText(context, key.indexed(21).indexed(index), label, &style.alert_cell, &style.table_heading);
    try line.close(context);
}

/// Returns whether it was clicked, or needs its details looked at.
/// `table_width`: what `width` returned this frame.
pub fn row(window: *Window, context: *ui.Frame, key: ui.Key, event: notification.Kind, table_width: f32, is_selected: bool) !bool {
    const subject: Subject = .{ .event = event };
    const alert = subject.alert(window);
    const name = lang.text(names.short(event));
    var is_on = subject.isOn(window);
    const line_style: *const ui.Style = if (is_selected) &style.alert_row_selected else if (context.ui().isHoveredWithin(key.hash())) &style.alert_row_lit else &style.alert_row;
    const line = Rect{ .key = key, .interactive = true, .style = line_style };
    _ = try line.open(context);

    const button = Button{ .key = key.indexed(20), .style = &style.alert_name_button };
    const response = try widgets.openRosterRow(context, button);
    window.search.captureText(name);
    try context.ui().setAccessibilityName(response.id, name);
    const name_style: *const ui.Style = if (is_selected) &style.alert_name_selected else if (is_on) &style.alert_name else &style.alert_name_off;
    try context.e(Text{ .selectable = false, .key = button.key.indexed(20), .content = try widgets.fittedText(context, name, name_style, table_width - CHROME_WIDTH), .style = name_style });
    try button.close(context);

    const previous_name = window.widgets.useControlName(name);
    defer _ = window.widgets.useControlName(previous_name);
    if (try cell(window, context, key.indexed(21), COLUMN_LABELS[0], &is_on)) subject.setOn(window, is_on);
    var is_picked = response.clicked;
    inline for (.{ "show_border", "sound_enabled", "tts_enabled" }, COLUMN_LABELS[1..], 22..) |field, label, index| {
        var is_checked: bool = alert.get(field);
        if (try cell(window, context, key.indexed(index), label, &is_checked)) {
            alert.set(field, is_checked);
            // Its details say that it still needs a file.
            if (comptime std.mem.eql(u8, field, "sound_enabled")) is_picked = is_picked or (is_checked and alert.get("sound_path") == null);
        }
    }
    try line.close(context);
    if (is_picked and !is_selected) context.requestRedraw();
    return is_picked;
}

/// Returns whether its checkbox was clicked.
fn cell(window: *Window, context: *ui.Frame, key: ui.Key, label: []const u8, is_checked: *bool) !bool {
    window.widgets.useRowPart(lang.text(label));
    defer window.widgets.useRowPart(null);
    const box = Rect{ .key = key, .style = &style.alert_cell };
    _ = try box.open(context);
    const is_flipped = try window.widgets.checkbox(context, key.indexed(20), "", is_checked);
    try box.close(context);
    return is_flipped;
}
