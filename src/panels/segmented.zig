//! The segmented control the panels share, after the dialog's: a bordered bar of buttons, the picked one filled; no I/O.
const std = @import("std");
const geometry = @import("../util/geometry.zig");
const popup_look = @import("popup_look.zig");
const theme_mod = @import("theme.zig");
const palette = @import("../palette.zig");
const pixel_buffer = @import("../util/pixel_buffer.zig");

const Canvas = pixel_buffer.Canvas;
const Rect = geometry.Rect;
const Theme = theme_mod.Theme;

/// From the bar's outer edge to its buttons, its border included.
pub const BAR_INSET: i32 = 2;
/// Between two buttons.
pub const GAP: i32 = 2;
/// Either side of a button's label.
const PADDING_X: i32 = 10;

pub const State = enum { idle, hovered, picked };

/// A bar round buttons `widths` wide, `gap` apart, with `divider_room` spare for a divider between two of them.
pub fn barWidth(widths: []const i32, gap: i32, divider_room: i32) i32 {
    var total: i32 = 2 * BAR_INSET + divider_room;
    for (widths) |width| total += width;
    if (widths.len > 1) total += gap * @as(i32, @intCast(widths.len - 1));
    return total;
}

/// A button wide enough for a label `label_width` wide.
pub fn buttonWidth(label_width: i32) i32 {
    return label_width + 2 * PADDING_X;
}

/// Lays `widths` out left to right inside `bar`, leaving `divider_room` before the button at `divider_before`.
pub fn placeButtons(bar: Rect, widths: []const i32, gap: i32, divider_before: ?usize, divider_room: i32, boxes: []Rect) void {
    var x = bar.left + BAR_INSET;
    for (widths, boxes, 0..) |width, *button, index| {
        if (divider_before == index) x += divider_room;
        button.* = .{ .left = x, .top = bar.top + BAR_INSET, .right = x + width, .bottom = bar.bottom - BAR_INSET };
        x += width + gap;
    }
}

pub fn drawBar(canvas: Canvas, theme: *const Theme, bar: Rect) void {
    popup_look.drawBorderedBox(canvas, bar, theme.radius, theme.controls.fill, theme.controls.border);
}

/// What's behind a button's label; nothing while it's idle.
pub fn drawButton(canvas: Canvas, theme: *const Theme, button: Rect, state: State, accent: u32) void {
    const fill = buttonFill(theme, state, accent) orelse return;
    const border = theme.segments.picked_border orelse return fillButton(canvas, theme, button, fill);
    if (state != .picked) return fillButton(canvas, theme, button, fill);
    popup_look.drawBorderedBox(canvas, button, buttonRadius(theme), fill, border);
}

/// Behind a lit or hovered button, or a card's lit row.
pub fn fillButton(canvas: Canvas, theme: *const Theme, button: Rect, fill: u32) void {
    pixel_buffer.fillRoundedBox(canvas, button, buttonRadius(theme), fill);
}

/// The bar's radius less its inset, so the corners nest.
pub fn buttonRadius(theme: *const Theme) usize {
    return theme.radius -| BAR_INSET;
}

/// Null for a button with nothing behind it.
pub fn buttonFill(theme: *const Theme, state: State, accent: u32) ?u32 {
    return switch (state) {
        .picked => theme.segments.picked_fill orelse accent,
        .hovered => theme.segments.hover,
        .idle => null,
    };
}

pub fn labelColor(theme: *const Theme, state: State, accent: u32) u32 {
    return switch (state) {
        .picked => theme.segments.picked_text orelse palette.inkFor(accent),
        .hovered => theme.colors.text,
        .idle => theme.segments.text,
    };
}

const testing = std.testing;

test "placeButtons fills barWidth exactly, divider room included" {
    const widths = [_]i32{ 30, 40, 50 };
    const width = barWidth(&widths, GAP, 5);
    const bar: Rect = .fromSized(.{ .left = 10, .top = 0, .width = width, .height = 28 });
    var buttons: [widths.len]Rect = undefined;
    placeButtons(bar, &widths, GAP, 2, 5, &buttons);
    try testing.expectEqual(bar.left + BAR_INSET, buttons[0].left);
    try testing.expectEqual(bar.right - BAR_INSET, buttons[2].right);
    try testing.expectEqual(buttons[0].right + GAP, buttons[1].left);
    try testing.expectEqual(buttons[1].right + GAP + 5, buttons[2].left);
}

test "only the app's own look fills the picked button with the accent" {
    const own = theme_mod.chosen(.eve_maj);
    try testing.expectEqual(0xFFD9A441, buttonFill(own, .picked, 0xFFD9A441));
    try testing.expectEqual(own.segments.hover, buttonFill(own, .hovered, 0xFFD9A441));
    try testing.expectEqual(null, buttonFill(own, .idle, 0xFFD9A441));
    try testing.expect(buttonFill(theme_mod.chosen(.eve), .picked, 0xFFD9A441) != 0xFFD9A441);
}
