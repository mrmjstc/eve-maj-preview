//! Over the selected alert's cards: its name, Test button and switch, and what it says beside a picture of it on a thumbnail; main thread only.
const std = @import("std");
const ui = @import("ui");
const config = @import("../../../../config.zig");
const notification = @import("../../../../notifications/notification.zig");
const template = @import("../../../../notifications/template.zig");
const look = @import("../../../../thumbnail/look.zig");
const color = @import("../../../../util/color.zig");
const bind = @import("../../bind.zig");
const style = @import("../../style.zig");
const widgets = @import("../../widgets.zig");
const names = @import("names.zig");
const subject_mod = @import("subject.zig");
const chips = @import("../thumbnails/chips.zig");
const picture = @import("../thumbnails/picture.zig");
const lang = @import("../../../../lang/lang.zig");
const window_mod = @import("../../window.zig");
const log = @import("../../../../log.zig");

const AlertRef = subject_mod.AlertRef;
const Button = ui.component.Button;
const Rect = ui.component.Rect;
const Subject = subject_mod.Subject;
const Text = ui.component.Text;
const Tooltip = ui.component.Tooltip;
const Window = window_mod.Window;
const slog = log.Scoped("dialog_knots");

/// Holds notification.defaultText, which a box and the picture both show.
const DEFAULT_TEXT_SIZE = 128;
/// A chip's left and right borders together.
const CHIP_BORDERS = 2;
/// The most room the picture takes.
const PICTURE_ROOM = [2]f32{ 214, 120 };

const TextField = enum { custom_text, custom_text_alt };

/// Kept from one opening of the window to the next.
pub const Kept = struct {
    /// Which text the picture shows and a placeholder goes into: the first until the other's box is focused.
    edited_field: std.EnumArray(notification.Kind, TextField) = .initFill(.custom_text),
};

pub fn show(window: *Window, context: *ui.Frame, subject: Subject) !void {
    const alert = subject.alert(window);
    const kind = subject.kind(window);
    const key = ui.Key.str("knots.alerts.head").indexed(alert.index);
    const card = Rect{ .key = key, .style = &style.bench_head };
    _ = try card.open(context);
    const fields = try window.widgets.openHeadFields(context, key.indexed(20));
    try samplePicture(window, context, key.indexed(21), alert, kind);

    const column = Rect{ .key = key.indexed(22), .style = &style.alert_head_text };
    const ui_state = context.ui();
    if (ui_state.state.get(.measured, column.key.hash()) == null) context.requestRedraw();
    _ = try ui_state.state.getOrCreate(.measured, ui_state.allocator, column.key.hash());
    _ = try column.open(context);
    try titleLine(window, context, key.indexed(23), subject, kind);
    try texts(window, context, key.indexed(24), alert, kind);
    try placeholderChips(window, context, key.indexed(25), alert, kind, widgets.measuredBox(ui_state, column.key).w());
    try context.e(Text{ .selectable = false, .key = key.indexed(26), .content = lang.text("Leave empty for the gray default. Type \\n for a new line."), .style = &style.row_hint });
    try column.close(context);
    try fields.close(context);
    try card.close(context);
}

fn titleLine(window: *Window, context: *ui.Frame, key: ui.Key, subject: Subject, kind: notification.Kind) !void {
    const name = try subject.name(window, context);
    const line = Rect{ .key = key, .style = &style.alert_head_title };
    _ = try line.open(context);
    try context.e(Text{ .selectable = false, .key = key.indexed(20), .content = name, .style = &style.alert_head_name });
    if ((try context.interact(Button{ .key = key.indexed(21), .label = lang.text("\u{25B6} Test"), .style = &style.plain_button })).clicked) testAlert(window, kind, subject.alert(window).target.*);
    const previous_name = window.widgets.useControlName(name);
    defer _ = window.widgets.useControlName(previous_name);
    var is_on = subject.isOn(window);
    if (try window.widgets.checkbox(context, key.indexed(22), "", &is_on)) subject.setOn(window, is_on);
    try line.close(context);
}

/// Shows the alert on every client with the settings the window has for it, saved or not.
fn testAlert(window: *Window, kind: notification.Kind, alert: config.Alert) void {
    const notifier = window.session.notifier() orelse {
        slog.warn("Failed to test alert: the app isn't running", .{});
        return;
    };
    notifier.showTest(kind, alert) catch |err| {
        slog.err("Failed to test alert: {}", .{err});
        window.status.show(.failure, "Failed to test alert: {err}", .{ .err = err });
    };
}

/// A box for what it says, or one after each of a two-state alert's states.
fn texts(window: *Window, context: *ui.Frame, key: ui.Key, alert: AlertRef, kind: notification.Kind) !void {
    const fields = [_]TextField{ .custom_text, .custom_text_alt };
    const shown_fields = fields[0..if (notification.altState(kind) == null) 1 else 2];
    var label_width: f32 = 0;
    for (shown_fields) |field| {
        if (sampleOf(kind, field).state) |state| label_width = @max(label_width, try widgets.textWidth(context, lang.text(names.ofState(state)), &style.muted_text));
    }
    for (shown_fields) |field| switch (field) {
        inline else => |shown_field| try textBox(window, context, key.indexed(@backingInt(shown_field)), alert, kind, shown_field, @ceil(label_width)),
    };
}

/// `label_width`: as wide as the longer state's name, so the two boxes line up; unused for an alert without states.
fn textBox(window: *Window, context: *ui.Frame, key: ui.Key, alert: AlertRef, kind: notification.Kind, comptime field: TextField, label_width: f32) !void {
    const field_name = @tagName(field);
    const sample = sampleOf(kind, field);
    const line = Rect{ .key = key, .style = &style.alert_text_line };
    _ = try line.open(context);
    const label = lang.text(if (sample.state) |state| names.ofState(state) else "Text");
    window.search.captureText(label);
    if (sample.state != null) try context.e(Text{ .selectable = false, .key = key.indexed(20), .content = label, .style = try widgets.withWidth(context, &style.muted_text, label_width) });
    const previous_name = window.widgets.useControlName(label);
    defer _ = window.widgets.useControlName(previous_name);
    var buffer: [DEFAULT_TEXT_SIZE]u8 = undefined;
    // The box keeps its placeholder until the frame is drawn, so it can't point at this stack buffer.
    try window.bind.textBox(context, alert, field_name, try context.arena().dupe(u8, notification.defaultText(sample, &buffer)));
    if (context.ui().focused(bind.boxKey(alert, field_name).hash())) {
        const edited_field = window.kept.alert_head.edited_field.getPtr(kind);
        // The picture over the boxes still shows the other text.
        if (edited_field.* != field) context.requestRedraw();
        edited_field.* = field;
    }
    try line.close(context);
}

/// The alert with made-up values, in the state `field`'s text is for.
fn sampleOf(kind: notification.Kind, field: TextField) notification.Notification {
    var sample = notification.sample(kind);
    if (field == .custom_text_alt) sample.state = notification.altState(kind);
    return sample;
}

/// The alert on a thumbnail of the profile's own size and look.
fn samplePicture(window: *Window, context: *ui.Frame, key: ui.Key, alert: AlertRef, kind: notification.Kind) !void {
    const profile = window.session.profile().target;
    const thumbnail = &profile.thumbnail;
    const size = [2]f32{ @floatFromInt(@max(1, thumbnail.width)), @floatFromInt(@max(1, thumbnail.height)) };
    const scale = picture.scaleToFit(size, PICTURE_ROOM);
    const shown_size = [2]f32{ @round(size[0] * scale), @round(size[1] * scale) };
    const stage = try picture.open(window, context, key, shown_size, picture.fillOf(thumbnail, profile.focusedBorderColor()), thumbnail.thumbnail_opacity);
    const name_look = chips.look(window, .character_name, thumbnail.thumbnail_opacity);
    if (name_look.is_shown) try picture.text(context, key.indexed(20), name_look, notification.SAMPLE_CHARACTER, shown_size, scale, picture.readableScale(name_look, scale));
    if (thumbnail.show_text and alert.get("show_text")) try sampleText(window, context, key.indexed(21), alert, kind, shown_size, scale);
    if (alert.get("show_border")) try picture.border(context, key.indexed(22), picture.alertBorder(profile, alert.get("border_color")), shown_size, scale);
    try stage.close(context);
}

fn sampleText(window: *Window, context: *ui.Frame, key: ui.Key, alert: AlertRef, kind: notification.Kind, stage_size: [2]f32, scale: f32) !void {
    const arena = context.arena();
    const profile = window.session.profile().target;
    const field = window.kept.alert_head.edited_field.get(kind);
    const typed = switch (field) {
        inline else => |edited_field| try window.bind.liveText(context, alert, @tagName(edited_field)),
    };
    const sample = sampleOf(kind, field);
    const shown = try renderedText(arena, kind, typed, sample);
    var text_look = chips.look(window, .alert, profile.thumbnail.thumbnail_opacity);
    if (alert.get("text_color")) |own_color| text_look.color = (own_color & 0x00FFFFFF) | (text_look.color & 0xFF000000);
    var lead: picture.Lead = .{ .color = text_look.color };
    if (alert.get("color_system_name")) {
        if (notification.systemLeadLength(sample, shown)) |length| {
            var systems: color.AutoColors = .{};
            lead = .{ .length = length, .color = picture.systemColor(arena, profile, text_look.color, shown[0..length], &systems) };
        }
    }
    try picture.ledText(context, key, text_look, lead, shown, stage_size, scale, picture.readableScale(text_look, scale));
}

/// `typed` with `sample`'s values, or the default text while it's empty, cut to the lines a thumbnail shows; in `arena`.
fn renderedText(arena: std.mem.Allocator, kind: notification.Kind, typed: []const u8, sample: notification.Notification) ![]const u8 {
    var default_buffer: [DEFAULT_TEXT_SIZE]u8 = undefined;
    var render_buffer: [notification.TEXT_MAX]u8 = undefined;
    const wording = std.mem.trim(u8, typed, " ");
    const shown = if (wording.len == 0) notification.defaultText(sample, &default_buffer) else template.render(wording, notification.placeholders(kind), notification.templateValues(sample, notification.SAMPLE_CHARACTER), &render_buffer) orelse wording;
    var end: usize = 0;
    var lines = std.mem.splitScalar(u8, shown, '\n');
    for (0..look.MAX_LINES_PER_NOTIFICATION) |_| {
        _ = lines.next() orelse break;
        end = if (lines.index) |next_line| next_line - 1 else shown.len;
    }
    return arena.dupe(u8, shown[0..end]);
}

/// In as many lines as `room` takes, since knots only wraps text; nothing for an alert without placeholders.
fn placeholderChips(window: *Window, context: *ui.Frame, key: ui.Key, alert: AlertRef, kind: notification.Kind, room: f32) !void {
    const arena = context.arena();
    const placeholders = notification.placeholders(kind);
    if (placeholders.len == 0) return;
    const tokens = try arena.alloc([]const u8, placeholders.len);
    for (placeholders, tokens) |placeholder, *token| token.* = try arena.print("{{{s}}}", .{placeholder.name});

    const label = lang.text("Insert");
    const gap = comptime style.chip_line.gap.?;
    const block = Rect{ .key = key, .style = &style.chip_lines };
    _ = try block.open(context);
    var first: usize = 0;
    while (first < tokens.len) {
        const label_room = if (first == 0) try widgets.textWidth(context, label, &style.row_hint_short) + gap else 0;
        const end = try chipLineEnd(context, tokens, first, room - label_room);
        const line = Rect{ .key = key.indexed(20).indexed(first), .style = &style.chip_line };
        _ = try line.open(context);
        if (first == 0) try context.e(Text{ .selectable = false, .key = key.indexed(21), .content = label, .style = &style.row_hint_short });
        for (tokens[first..end], first..) |token, index| {
            if (try placeholderChip(context, key.indexed(22).indexed(index), token)) insertToken(window, context, alert, kind, token);
        }
        try line.close(context);
        first = end;
    }
    try block.close(context);
}

/// The index just past the last of `tokens`, from `first`, that fits in `room`; always at least one past `first`.
fn chipLineEnd(context: *ui.Frame, tokens: []const []const u8, first: usize, room: f32) !usize {
    const padding = comptime style.placeholder_chip.padding.?;
    const gap = comptime style.chip_line.gap.?;
    var used: f32 = 0;
    var end = first;
    while (end < tokens.len) : (end += 1) {
        const width = try widgets.textWidth(context, tokens[end], &style.placeholder_chip) + padding.left() + padding.right() + CHIP_BORDERS;
        const needed = if (end == first) width else used + gap + width;
        if (end > first and needed > room) break;
        used = needed;
    }
    return end;
}

fn placeholderChip(context: *ui.Frame, key: ui.Key, token: []const u8) !bool {
    const tip = Tooltip{ .key = key, .content = lang.text("Inserts this into the text at the cursor.") };
    _ = try tip.open(context);
    const is_clicked = (try context.interact(Button{ .key = widgets.partKey(key, .wrapped), .label = token, .style = &style.placeholder_chip })).clicked;
    try tip.close(context);
    return is_clicked;
}

/// Inserts at the caret of the box last focused.
fn insertToken(window: *Window, context: *ui.Frame, alert: AlertRef, kind: notification.Kind, token: []const u8) void {
    switch (window.kept.alert_head.edited_field.get(kind)) {
        inline else => |field| {
            const field_name = @tagName(field);
            const current = alert.get(field_name) orelse "";
            const caret_state = context.ui().state.get(.text_input, bind.boxKey(alert, field_name).hash());
            const caret = @min(if (caret_state) |state| state.selection.caret else current.len, current.len);
            const inserted = std.mem.concat(context.arena(), u8, &.{ current[0..caret], token, current[caret..] }) catch |err| {
                slog.err("Failed to insert '{s}' into the alert's text: {}", .{ token, err });
                return;
            };
            alert.set(field_name, inserted);
            if (caret_state) |state| state.selection = .at(@intCast(caret + token.len));
        },
    }
}
