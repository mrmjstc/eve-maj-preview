//! The selected alert's Preview card: a picture of it on a thumbnail and the boxes for what it says; main thread only.
const std = @import("std");
const ui = @import("ui");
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
/// The most room the picture takes beside the text; small enough that the page fits the window without scrolling.
const PICTURE_ROOM = [2]f32{ 178, 100 };

/// Where the text goes: beside the picture in a card as wide as the details, under it in a column's.
pub const Layout = enum { beside, under };

const TextField = enum { custom_text, custom_text_alt };

/// Kept from one opening of the window to the next.
pub const Kept = struct {
    /// Which text the picture shows and a placeholder goes into: the first until the other's box is focused.
    edited_field: std.EnumArray(notification.Kind, TextField) = .initFill(.custom_text),
};

/// `page_name`: tells the card's keys from the other page's, which the search draws in the same frame.
pub fn show(window: *Window, context: *ui.Frame, comptime page_name: []const u8, subject: Subject, layout: Layout) !void {
    const alert = subject.alert(window);
    const kind = subject.kind(window);
    const key = ui.Key.str("knots.alerts.preview").indexed(alert.index);
    const card = try window.widgets.openNamedCard(context, "Preview:" ++ page_name, "Preview", .{});
    if (layout == .under) {
        const strip = Rect{ .key = key.indexed(20), .style = &style.preview_strip };
        _ = try strip.open(context);
        const fill = Rect{ .key = key.indexed(21), .style = &style.preview_strip_fill };
        _ = try fill.open(context);
        try samplePicture(window, context, key.indexed(22), alert, kind, style.PREVIEW_STRIP_ROOM);
        try fill.close(context);
        try strip.close(context);
    }
    const body = Rect{ .key = key.indexed(23), .style = &style.alert_preview };
    _ = try body.open(context);
    const fields = try window.widgets.openHeadFields(context, key.indexed(24));
    if (layout == .beside) try samplePicture(window, context, key.indexed(22), alert, kind, PICTURE_ROOM);
    const column = Rect{ .key = key.indexed(25), .style = &style.alert_preview_words };
    _ = try column.open(context);
    const shows_nothing = !alert.get("show_text") and !alert.get("show_border");
    const caption = if (shows_nothing) "Show Text and Show Border are off, so nothing shows." else "How this alert looks on a thumbnail.";
    // Beside the picture it would only make the card taller.
    if (shows_nothing or layout == .under) try context.e(Text{ .selectable = false, .key = key.indexed(26), .content = lang.text(caption), .style = &style.row_hint });
    try alertText(window, context, key.indexed(27), alert, kind);
    try column.close(context);
    try fields.close(context);
    try body.close(context);
    try card.close(context);
}

/// The boxes for what it says over what can be inserted into them.
fn alertText(window: *Window, context: *ui.Frame, key: ui.Key, alert: AlertRef, kind: notification.Kind) !void {
    const field = try window.widgets.openField(context, key, "Alert Text", "Leave empty for the gray default. Type \\n for a new line.");
    const room = widgets.measuredBox(context.ui(), key).w();
    if (room == 0) context.requestRedraw();
    const column = Rect{ .key = key.indexed(20), .style = &style.alert_texts };
    _ = try column.open(context);
    try texts(window, context, key.indexed(21), alert, kind);
    try placeholderChips(window, context, key.indexed(22), alert, kind, room);
    try column.close(context);
    try field.close(context);
}

/// A box for what the alert says; an alert with two states gets one after each state's name.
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
    if (sample.state) |state| {
        const label = lang.text(names.ofState(state));
        window.search.captureText(label);
        try context.e(Text{ .selectable = false, .key = key.indexed(20), .content = label, .style = try widgets.withWidth(context, &style.muted_text, label_width) });
        window.widgets.useRowPart(label);
    }
    defer window.widgets.useRowPart(null);
    var buffer: [DEFAULT_TEXT_SIZE]u8 = undefined;
    // The box keeps its placeholder until the frame is drawn, so it can't point at this stack buffer.
    try window.bind.textBox(context, alert, field_name, try context.arena().dupe(u8, notification.defaultText(sample, &buffer)));
    if (context.ui().focused(bind.boxKey(alert, field_name).hash())) {
        const edited_field = window.kept.alert_preview.edited_field.getPtr(kind);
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
fn samplePicture(window: *Window, context: *ui.Frame, key: ui.Key, alert: AlertRef, kind: notification.Kind, room: [2]f32) !void {
    const profile = window.session.profile().target;
    const stage = try picture.openSample(window, context, key, room);
    try picture.nameText(window, context, key.indexed(20), notification.SAMPLE_CHARACTER, stage.size, stage.scale);
    if (profile.thumbnail.show_text and alert.get("show_text")) try sampleText(window, context, key.indexed(21), alert, kind, stage.size, stage.scale);
    if (alert.get("show_border")) try picture.border(context, key.indexed(22), picture.alertBorder(profile, alert.get("border_color")), stage.size, stage.scale);
    try stage.box.close(context);
}

fn sampleText(window: *Window, context: *ui.Frame, key: ui.Key, alert: AlertRef, kind: notification.Kind, stage_size: [2]f32, scale: f32) !void {
    const arena = context.arena();
    const profile = window.session.profile().target;
    const field = window.kept.alert_preview.edited_field.get(kind);
    const typed = switch (field) {
        inline else => |edited_field| try window.bind.liveText(context, alert, @tagName(edited_field)),
    };
    const sample = sampleOf(kind, field);
    const shown = try renderedText(arena, kind, typed, sample);
    var text_look = chips.look(window, .alert, profile.thumbnail.thumbnail_opacity);
    if (alert.get("text_color")) |own_color| text_look.color = color.withRgb(text_look.color, own_color);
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

    const block = Rect{ .key = key, .style = &style.chip_lines };
    _ = try block.open(context);
    var first: usize = 0;
    while (first < tokens.len) {
        const end = try chipLineEnd(context, tokens, first, room);
        const line = Rect{ .key = key.indexed(20).indexed(first), .style = &style.chip_line };
        _ = try line.open(context);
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
    switch (window.kept.alert_preview.edited_field.get(kind)) {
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
