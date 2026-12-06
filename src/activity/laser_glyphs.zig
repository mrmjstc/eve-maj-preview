//! The mining lasers' own glyphs, a filled circle per cycling laser and a ring per idle one, sized to the text beside them; no I/O.
const std = @import("std");
const pixel_buffer = @import("../util/pixel_buffer.zig");

/// A circle's diameter as a share of the font's size.
const DIAMETER_SHARE: f32 = 0.55;
const MIN_DIAMETER: i32 = 5;
/// An idle laser's ring, as a share of its diameter.
const RING_SHARE: f32 = 0.16;
const MIN_RING_THICKNESS: f32 = 1.25;

/// Between the glyphs and the text before them.
pub const TEXT_GAP: i32 = 4;

pub const Lasers = struct {
    active_count: u8,
    fitted_count: u8,
};

/// In pixels.
pub const Size = struct {
    /// Odd, so a circle centres on a pixel.
    diameter: i32,
    gap: i32,
    ring_thickness: f32,

    /// `font_size`: the text's character height in pixels, as a font setting's size means.
    pub fn forFont(font_size: f32) Size {
        const rounded: i32 = @intFromFloat(@round(@max(0, font_size) * DIAMETER_SHARE));
        const diameter = @max(MIN_DIAMETER, rounded | 1);
        const float_diameter: f32 = @floatFromInt(diameter);
        return .{
            .diameter = diameter,
            .gap = @divTrunc(diameter, 2),
            .ring_thickness = @max(MIN_RING_THICKNESS, float_diameter * RING_SHARE),
        };
    }

    /// `fitted_count` circles side by side.
    pub fn width(self: Size, fitted_count: u8) i32 {
        if (fitted_count == 0) return 0;
        const count: i32 = fitted_count;
        return count * self.diameter + (count - 1) * self.gap;
    }
};

/// Left to right from `left`, centred on `center_y`.
pub fn draw(canvas: pixel_buffer.Canvas, size: Size, lasers: Lasers, left: i32, center_y: i32, argb: u32) void {
    const radius = @as(f32, @floatFromInt(size.diameter)) / 2;
    for (0..lasers.fitted_count) |index| {
        const center_x = left + @as(i32, @intCast(index)) * (size.diameter + size.gap) + @divTrunc(size.diameter, 2);
        if (index < lasers.active_count) {
            pixel_buffer.fillCircle(canvas, center_x, center_y, radius, argb);
        } else {
            pixel_buffer.drawRing(canvas, center_x, center_y, radius, size.ring_thickness, argb);
        }
    }
}

const testing = std.testing;

test "Size.forFont keeps circles odd and never smaller than the minimum" {
    try testing.expectEqual(7, Size.forFont(13).diameter);
    try testing.expectEqual(9, Size.forFont(16).diameter);
    try testing.expectEqual(MIN_DIAMETER, Size.forFont(4).diameter);
}

test "width counts a gap between circles but none after the last" {
    const size: Size = .{ .diameter = 7, .gap = 3, .ring_thickness = 1.25 };
    try testing.expectEqual(0, size.width(0));
    try testing.expectEqual(7, size.width(1));
    try testing.expectEqual(27, size.width(3));
}

test "draw fills a cycling laser's centre and leaves an idle one's hollow" {
    var pixels: [30 * 9]u32 = @splat(0);
    const canvas: pixel_buffer.Canvas = .{ .pixels = &pixels, .width = 30, .height = 9 };
    const size: Size = .{ .diameter = 9, .gap = 4, .ring_thickness = 1.5 };
    draw(canvas, size, .{ .active_count = 1, .fitted_count = 2 }, 0, 4, 0xFFFFFFFF);
    try testing.expect(pixels[4 * 30 + 4] != 0);
    try testing.expectEqual(0, pixels[4 * 30 + 17]);
    try testing.expect(pixels[4 * 30 + 13] != 0);
}
