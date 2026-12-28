//! The mark after a mining rate saying where it's heading (▲, = or ▼), sized to the text beside it; no I/O.
const std = @import("std");
const stats = @import("stats.zig");
const pixel_buffer = @import("../util/pixel_buffer.zig");
const palette = @import("../palette.zig");

const MiningTrend = stats.MiningTrend;

/// The mark's width as a share of the font's size.
const WIDTH_SHARE: f32 = 0.7;
const MIN_WIDTH: i32 = 7;

/// Between the mark and the text before it.
pub const TEXT_GAP: i32 = 4;

pub const Mark = struct {
    trend: MiningTrend,
    /// In pixels and odd, so an arrow ends in a point; the same for every trend, so a change never moves the text.
    width: i32,

    /// `font_size`: the text's character height in pixels, as a font setting's size means.
    pub fn forFont(trend: MiningTrend, font_size: f32) Mark {
        const rounded: i32 = @intFromFloat(@round(@max(0, font_size) * WIDTH_SHARE));
        return .{ .trend = trend, .width = @max(MIN_WIDTH, rounded | 1) };
    }

    pub fn height(self: Mark) i32 {
        return @divTrunc(self.width + 1, 2);
    }

    /// 0xAARRGGBB, opaque.
    pub fn color(self: Mark) u32 {
        return switch (self.trend) {
            .up, .steady => palette.POSITIVE,
            .down => palette.ERROR,
        };
    }

    /// How far the row is drawn in from both sides, or null for the gap in the =; an arrow's rows step by a pixel, so its edges need no anti-aliasing.
    pub fn rowInset(self: Mark, row: i32) ?i32 {
        return switch (self.trend) {
            .up => self.height() - 1 - row,
            .down => row,
            .steady => {
                const bar_height = @divTrunc(self.height() + 1, 4);
                return if (row < bar_height or row >= self.height() - bar_height) 1 else null;
            },
        };
    }

    /// From `left`, centred on `center_y`.
    pub fn draw(self: Mark, canvas: pixel_buffer.Canvas, left: i32, center_y: i32) void {
        const top = center_y - @divTrunc(self.height(), 2);
        for (0..@intCast(self.height())) |index| {
            const row: i32 = @intCast(index);
            const inset = self.rowInset(row) orelse continue;
            pixel_buffer.fillBox(canvas, .fromSized(.{ .left = left + inset, .top = top + row, .width = self.width - 2 * inset, .height = 1 }), self.color());
        }
    }
};

const testing = std.testing;

test "Mark.forFont keeps the mark odd and never smaller than the minimum" {
    try testing.expectEqual(9, Mark.forFont(.up, 13).width);
    try testing.expectEqual(11, Mark.forFont(.steady, 16).width);
    try testing.expectEqual(MIN_WIDTH, Mark.forFont(.down, 4).width);
}

test "Mark.draw points up, points down or leaves two bars, all in the same box" {
    for ([_]struct { MiningTrend, [5]usize }{
        .{ .up, .{ 1, 3, 5, 7, 0 } },
        .{ .down, .{ 7, 5, 3, 1, 0 } },
        .{ .steady, .{ 5, 0, 0, 5, 0 } },
    }) |case| {
        const trend, const expected_counts = case;
        var pixels: [9 * 5]u32 = @splat(0);
        const canvas: pixel_buffer.Canvas = .{ .pixels = &pixels, .width = 9, .height = 5 };
        const mark: Mark = .{ .trend = trend, .width = 7 };
        mark.draw(canvas, 1, 2);
        for (expected_counts, 0..) |expected_count, row| {
            var filled_count: usize = 0;
            for (pixels[row * 9 ..][0..9]) |pixel| filled_count += @intFromBool(pixel == mark.color());
            try testing.expectEqual(expected_count, filled_count);
        }
    }
}
