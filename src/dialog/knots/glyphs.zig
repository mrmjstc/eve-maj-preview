//! The window's drawn icons: the panels' glyph set, laid out as canvas pixels, since Geist lacks most of these symbols and knots draws lines without antialiasing.
const std = @import("std");
const ui = @import("ui");
const panel_glyphs = @import("../../panels/glyphs.zig");

const DrawCmd = ui.component.Canvas.DrawCmd;
/// The same set the panels and map draw, so an icon looks alike everywhere.
pub const Glyph = panel_glyphs.Glyph;

/// A sidebar glyph's box.
pub const TAB_SIZE = 14;
pub const ICON_SIZE = 16;
/// The sizes the glyphs are built at; a box gets the largest that fits it.
const SIZES = [_]usize{ 10, 12, 14, 16 };

/// The glyph centred in a `box`-sized square, with `color`'s alpha scaled by coverage; knots puts the canvas on whole device pixels.
pub fn commands(arena: std.mem.Allocator, glyph: Glyph, box: f32, color: [4]f32) ![]const DrawCmd {
    inline for (0..SIZES.len) |position| {
        const size = SIZES[SIZES.len - 1 - position];
        if (box >= @as(f32, @floatFromInt(size)) or position == SIZES.len - 1) return maskCommands(arena, panel_glyphs.mask(glyph, size), size, box, color);
    }
    unreachable;
}

/// One square per covered pixel of the `size`-square `coverage`, centred in `box`.
fn maskCommands(arena: std.mem.Allocator, coverage: []const u8, size: usize, box: f32, color: [4]f32) ![]const DrawCmd {
    const side: f32 = @floatFromInt(size);
    const origin = @floor((box - side) / 2);
    var list: std.ArrayList(DrawCmd) = .empty;
    for (coverage, 0..) |pixel, index| {
        if (pixel == 0) continue;
        var pixel_color = color;
        pixel_color[3] *= @as(f32, @floatFromInt(pixel)) / 255;
        try list.append(arena, .{ .fill_rect = .{
            .x = origin + @as(f32, @floatFromInt(index % size)),
            .y = origin + @as(f32, @floatFromInt(index / size)),
            .w = 1,
            .h = 1,
            .color = pixel_color,
        } });
    }
    return list.items;
}
