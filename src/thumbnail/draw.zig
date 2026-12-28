//! Pixel drawing for thumbnail overlays: text placement, borders, and the exclusion and check mark overlays.
const std = @import("std");
const text_mod = @import("../platform/text.zig");
const geometry = @import("../util/geometry.zig");
const types = @import("../config/types.zig");
const color_mod = @import("../util/color.zig");
const pixel_buffer = @import("../util/pixel_buffer.zig");

const Rect = geometry.Rect;
const Canvas = pixel_buffer.Canvas;
const Font = text_mod.Font;
const Pen = text_mod.Pen;
const Corners = pixel_buffer.Corners;
const TextPosition = types.TextPosition;
const BorderStyle = types.BorderStyle;

/// Between a text and its background's left and right edges, in real pixels; the settings window's preview pads the same.
pub const TEXT_PADDING_X = 5;
/// Like TEXT_PADDING_X, for the top and bottom edges.
pub const TEXT_PADDING_Y = 2;
const HATCH_PATTERN_LENGTH = 6;
const HATCH_MARK_LENGTH = 3;
const DASH_LENGTH = 8;
const DASH_GAP = 4;
/// The check's three points, as fractions of its square's side from the square's centre; y grows downward.
const CHECK_START: Point = .{ -0.4, 0.0 };
const CHECK_VERTEX: Point = .{ -0.1, 0.3 };
const CHECK_END: Point = .{ 0.45, -0.3 };
const CHECK_STROKES = [_]Stroke{ .{ CHECK_START, CHECK_VERTEX }, .{ CHECK_VERTEX, CHECK_END } };
/// How far the cross's arms reach from its centre, as a fraction of its square's side.
const CROSS_REACH = 0.42;
const CROSS_STROKES = [_]Stroke{
    .{ .{ -CROSS_REACH, -CROSS_REACH }, .{ CROSS_REACH, CROSS_REACH } },
    .{ .{ -CROSS_REACH, CROSS_REACH }, .{ CROSS_REACH, -CROSS_REACH } },
};
/// A glyph's square as a fraction of the thumbnail's shorter side, so the cross and the check match.
const GLYPH_SIZE = 0.6;
const STROKE_THICKNESS = 0.1;
/// A ring's stroke as a fraction of its radius, so the no-entry sign and the circled check match.
const RING_THICKNESS = 0.18;
/// The no-entry sign's radius, as a fraction of half the thumbnail's shorter side.
const NO_ENTRY_RADIUS = 0.7;
/// The circled check's radius, as a fraction of the thumbnail's shorter side.
const CIRCLED_CHECK_RADIUS = 0.35;
/// The square of the check inside the circle, as a fraction of the circle's radius.
const CIRCLED_CHECK_SIZE = 1.1;
/// The corner check's square, as a fraction of the thumbnail's shorter side.
const CORNER_CHECK_SIZE = 0.3;
/// Between the corner check's square and the thumbnail's edges, as a fraction of its shorter side.
const CORNER_CHECK_MARGIN = 0.06;
/// Half the diagonal slash's thickness, in pixels down a column.
const SLASH_HALF_THICKNESS = 5;

pub const TextDimensions = struct {
    width: usize,
    height: usize,
};

pub const HorizontalAlign = enum { left, center, right };

const VerticalAlign = enum { top, middle, bottom };

const Point = @Vector(2, f32);
/// A line's two ends, as fractions of its glyph's square from the square's centre.
const Stroke = [2]Point;

const BorderRegion = struct {
    x_start: usize,
    y_start: usize,
    x_end: usize,
    y_end: usize,

    fn width(self: BorderRegion) usize {
        return self.x_end - self.x_start;
    }
};

/// A mark and a gap, repeated along each edge, then optionally a second mark and gap in the same repeat.
const LengthwisePattern = struct {
    mark: usize,
    gap: usize,
    second_mark: usize = 0,
    second_gap: usize = 0,

    fn length(self: LengthwisePattern) usize {
        return self.mark + self.gap + self.second_mark + self.second_gap;
    }

    fn marks(self: LengthwisePattern, distance: usize) bool {
        const phase = distance % self.length();
        const second_start = self.mark + self.gap;
        return phase < self.mark or (phase >= second_start and phase < second_start + self.second_mark);
    }
};

pub fn horizontalAlignOf(position: TextPosition) HorizontalAlign {
    return switch (position) {
        .top_left, .left_center, .bottom_left => .left,
        .top_center, .center, .bottom_center => .center,
        .top_right, .right_center, .bottom_right => .right,
    };
}

/// Puts a `line_width` line against the block edge `alignment` names.
pub fn alignedLineX(block_x: i32, block_width: usize, line_width: usize, alignment: HorizontalAlign) i32 {
    return switch (alignment) {
        .left => block_x,
        .center => block_x + @as(i32, @intCast((block_width -| line_width) / 2)),
        .right => block_x + @as(i32, @intCast(block_width -| line_width)),
    };
}

/// Where `text` sits in an `overlay`-sized box at `position`, moved by the offset and kept inside the box.
pub fn calculateTextPosition(position: TextPosition, text: TextDimensions, overlay: TextDimensions, offset_x: i32, offset_y: i32) geometry.Point {
    const origin = placedOrigin(i32, position, .{ @intCast(text.width), @intCast(text.height) }, .{ @intCast(overlay.width), @intCast(overlay.height) }, .{ offset_x, offset_y });
    return .{ .x = origin[0], .y = origin[1] };
}

/// The top-left of something `size` big sitting flush in `position`'s corner, edge or centre of `box`.
/// `T`: i32 for the thumbnails' pixels, f32 for the configuration window's scaled preview.
pub fn anchorOrigin(comptime T: type, position: TextPosition, size: [2]T, box: [2]T) [2]T {
    const free_x = @max(0, box[0] - size[0]);
    const free_y = @max(0, box[1] - size[1]);
    return .{
        switch (horizontalAlignOf(position)) {
            .left => 0,
            .center => halfOf(T, free_x),
            .right => free_x,
        },
        switch (verticalAlignOf(position)) {
            .top => 0,
            .middle => halfOf(T, free_y),
            .bottom => free_y,
        },
    };
}

/// anchorOrigin moved by `offset`, then kept inside `box`.
pub fn placedOrigin(comptime T: type, position: TextPosition, size: [2]T, box: [2]T, offset: [2]T) [2]T {
    const anchor = anchorOrigin(T, position, size, box);
    return .{
        std.math.clamp(anchor[0] + offset[0], 0, @max(0, box[0] - size[0])),
        std.math.clamp(anchor[1] + offset[1], 0, @max(0, box[1] - size[1])),
    };
}

/// Clipped to the buffer; of `corners`, rounds only those freeCorners leaves.
pub fn fillTextBackground(canvas: Canvas, x: i32, y: i32, text_width: usize, text_height: usize, color: u32, radius: i32, corners: Corners) void {
    const start_x: usize = @intCast(@max(0, x));
    const start_y: usize = @intCast(@max(0, y));
    const end_y = @min(start_y + text_height, canvas.height);
    const end_x = @min(start_x + text_width, canvas.width);
    if (end_x <= start_x or end_y <= start_y) return;
    const box: Rect = .{ .left = @intCast(start_x), .top = @intCast(start_y), .right = @intCast(end_x), .bottom = @intCast(end_y) };
    const free = freeCorners(i32, .{ box.left, box.top }, .{ box.width(), box.height() }, .{ @intCast(canvas.width), @intCast(canvas.height) });
    pixel_buffer.fillCornersRounded(canvas, box, @intCast(@max(0, radius)), corners.intersectWith(free), color);
}

/// The corners of a `size` box at `origin` whose sides beside them both stay clear of `bounds`' edges, so one flush against an edge squares off there.
/// `T`: i32 for the thumbnails' pixels, f32 for the configuration window's scaled preview.
pub fn freeCorners(comptime T: type, origin: [2]T, size: [2]T, bounds: [2]T) Corners {
    const touches_left = origin[0] <= 0;
    const touches_top = origin[1] <= 0;
    const touches_right = origin[0] + size[0] >= bounds[0];
    const touches_bottom = origin[1] + size[1] >= bounds[1];
    return .init(.{
        .top_left = !touches_left and !touches_top,
        .top_right = !touches_right and !touches_top,
        .bottom_left = !touches_left and !touches_bottom,
        .bottom_right = !touches_right and !touches_bottom,
    });
}

/// Onto an already-cleared buffer.
pub fn drawExclusionOverlay(canvas: Canvas, color: u32, style: types.ExclusionOverlayStyle) void {
    const pixels = canvas.pixels;
    const width = canvas.width;
    const height = canvas.height;
    const alpha = (color >> 24) & 0xFF;
    if (alpha == 0) return;
    const blended = color_mod.premultiplyAlpha(color);

    switch (style) {
        .none => {},
        .solid_tint => @memset(pixels[0 .. width * height], blended),
        .circle_slash => {
            const center_x: f32 = @as(f32, @floatFromInt(width)) / 2;
            const center_y: f32 = @as(f32, @floatFromInt(height)) / 2;
            const radius = @min(center_x, center_y) * NO_ENTRY_RADIUS;
            const thickness = @max(2.0, radius * RING_THICKNESS);
            // Slash extends a bit past the ring, matching the standard "no entry" glyph.
            const slash_reach = radius * 1.15;
            const sqrt2 = @sqrt(@as(f32, 2.0));
            for (0..height) |y| {
                const row_start = y * width;
                const pixel_y: f32 = @floatFromInt(y);
                for (0..width) |x| {
                    const pixel_x: f32 = @floatFromInt(x);
                    const delta_x = pixel_x - center_x;
                    const delta_y = pixel_y - center_y;
                    const distance = @sqrt(delta_x * delta_x + delta_y * delta_y);
                    const is_on_ring = @abs(distance - radius) <= thickness / 2;
                    // Lower-left to upper-right, where delta_x + delta_y = 0.
                    const is_on_slash = @abs(delta_x + delta_y) / sqrt2 <= thickness / 2 and distance <= slash_reach;
                    if (is_on_ring or is_on_slash) pixels[row_start + x] = blended;
                }
            }
        },
        .diagonal_hatch => {
            for (0..height) |y| {
                const row_start = y * width;
                for (0..width) |x| {
                    if (((x + y) % HATCH_PATTERN_LENGTH) < HATCH_MARK_LENGTH) {
                        pixels[row_start + x] = blended;
                    }
                }
            }
        },
        .checkerboard => {
            const square_size = 8;
            for (0..height) |y| {
                const row_start = y * width;
                for (0..width) |x| {
                    if (((x / square_size) + (y / square_size)) % 2 == 0) {
                        pixels[row_start + x] = blended;
                    }
                }
            }
        },
        .x => drawGlyph(canvas, blended, canvasCenter(canvas), shortSide(canvas) * GLYPH_SIZE, &CROSS_STROKES),
        .diagonal_slash => drawDiagonalSlash(canvas, blended),
    }
}

/// Onto an already-cleared buffer, over any exclusion overlay.
pub fn drawCheckMarkOverlay(canvas: Canvas, color: u32, style: types.CheckMarkOverlayStyle) void {
    const alpha = (color >> 24) & 0xFF;
    if (alpha == 0) return;
    const blended = color_mod.premultiplyAlpha(color);
    const short_side = shortSide(canvas);
    const center = canvasCenter(canvas);

    switch (style) {
        .none => {},
        .solid_tint => @memset(canvas.pixels[0 .. canvas.width * canvas.height], blended),
        .check => drawGlyph(canvas, blended, center, short_side * GLYPH_SIZE, &CHECK_STROKES),
        .circle_check => {
            const radius = short_side * CIRCLED_CHECK_RADIUS;
            drawRing(canvas, blended, center, radius, @max(2.0, radius * RING_THICKNESS));
            drawGlyph(canvas, blended, center, radius * CIRCLED_CHECK_SIZE, &CHECK_STROKES);
        },
        .corner_check => {
            const size = short_side * CORNER_CHECK_SIZE;
            const margin = short_side * CORNER_CHECK_MARGIN;
            const width: f32 = @floatFromInt(canvas.width);
            drawGlyph(canvas, blended, .{ width - margin - size / 2, margin + size / 2 }, size, &CHECK_STROKES);
        },
    }
}

/// No wider than half the canvas's shorter side, whatever `requested_width` asks, so opposite edges never cross.
pub fn drawBorder(canvas: Canvas, requested_width: usize, color: u32, style: BorderStyle) void {
    const pixels = canvas.pixels;
    const width = canvas.width;
    const height = canvas.height;
    const border_width = @min(requested_width, @min(width, height) / 2);
    if (border_width == 0) return;
    switch (style) {
        .solid => {
            @memset(pixels[0 .. border_width * width], color);
            @memset(pixels[(height - border_width) * width .. height * width], color);

            // Corners are already covered by the bands.
            for (border_width..(height - border_width)) |y| {
                const row = y * width;
                @memset(pixels[row .. row + border_width], color);
                @memset(pixels[row + width - border_width .. row + width], color);
            }
        },
        .dashed => drawLengthwisePattern(canvas, border_width, color, .{ .mark = DASH_LENGTH, .gap = DASH_GAP }),
        .dotted => drawLengthwisePattern(canvas, border_width, color, .{ .mark = border_width, .gap = border_width * 2 }),
        .double => {
            // CSS-style double border; too thin for a gap, it renders solid.
            const line_width = @max(1, border_width / 3);
            const inner_start = border_width - line_width;

            @memset(pixels[0 .. line_width * width], color);
            @memset(pixels[inner_start * width .. border_width * width], color);

            @memset(pixels[(height - line_width) * width .. height * width], color);
            @memset(pixels[(height - border_width) * width .. (height - border_width + line_width) * width], color);

            // Corners are already covered by the bands.
            for (border_width..(height - border_width)) |y| {
                const row = y * width;
                @memset(pixels[row .. row + line_width], color);
                @memset(pixels[row + inner_start .. row + border_width], color);
                @memset(pixels[row + width - border_width .. row + width - border_width + line_width], color);
                @memset(pixels[row + width - line_width .. row + width], color);
            }
        },
        .diagonal_hatch => {
            for (borderRegions(width, height, border_width)) |region| {
                for (region.y_start..region.y_end) |y| {
                    const row_start = y * width;
                    for (region.x_start..region.x_end) |x| {
                        if (((x + y) % HATCH_PATTERN_LENGTH) < HATCH_MARK_LENGTH) {
                            pixels[row_start + x] = color;
                        }
                    }
                }
            }
        },
        .dash_dot => drawLengthwisePattern(canvas, border_width, color, .{
            .mark = DASH_LENGTH,
            .gap = DASH_GAP,
            .second_mark = border_width,
            .second_gap = DASH_GAP,
        }),
        .corner_brackets => {
            // Capped at a third of the shorter side so adjacent corners' brackets never meet.
            const arm_length = @min(border_width * 4, @min(width, height) / 3);

            pixel_buffer.fillRect(canvas, 0, 0, arm_length, border_width, color);
            pixel_buffer.fillRect(canvas, 0, 0, border_width, arm_length, color);
            pixel_buffer.fillRect(canvas, width - arm_length, 0, arm_length, border_width, color);
            pixel_buffer.fillRect(canvas, width - border_width, 0, border_width, arm_length, color);
            pixel_buffer.fillRect(canvas, 0, height - border_width, arm_length, border_width, color);
            pixel_buffer.fillRect(canvas, 0, height - arm_length, border_width, arm_length, color);
            pixel_buffer.fillRect(canvas, width - arm_length, height - border_width, arm_length, border_width, color);
            pixel_buffer.fillRect(canvas, width - border_width, height - arm_length, border_width, arm_length, color);
        },
    }
}

/// With padding.
pub fn measureText(font: Font, text: []const u8) TextDimensions {
    const size = font.measure(text);
    return .{
        .width = @intCast(size.width + TEXT_PADDING_X * 2),
        .height = @intCast(size.height + TEXT_PADDING_Y * 2),
    };
}

/// Inside measureText's padding.
pub fn renderText(pen: *const Pen, font: Font, text: []const u8, x: i32, y: i32, color: u32) void {
    pen.draw(font, text, x + TEXT_PADDING_X, y + TEXT_PADDING_Y, color);
}

/// Like renderText, with the first `lead_length` bytes in `lead_color`.
pub fn renderTextWithLead(pen: *const Pen, font: Font, text: []const u8, lead_length: usize, lead_color: u32, x: i32, y: i32, color: u32) void {
    renderText(pen, font, text[0..lead_length], x, y, lead_color);
    const lead_width = font.measure(text[0..lead_length]).width;
    renderText(pen, font, text[lead_length..], x + lead_width, y, color);
}

fn verticalAlignOf(position: TextPosition) VerticalAlign {
    return switch (position) {
        .top_left, .top_center, .top_right => .top,
        .left_center, .center, .right_center => .middle,
        .bottom_left, .bottom_center, .bottom_right => .bottom,
    };
}

fn halfOf(comptime T: type, value: T) T {
    return if (@typeInfo(T) == .float) value / 2 else @divTrunc(value, 2);
}

fn drawDiagonalSlash(canvas: Canvas, color: u32) void {
    const pixels = canvas.pixels;
    const width = canvas.width;
    const height = canvas.height;
    const signed_width: i32 = @intCast(width);
    const signed_height: i32 = @intCast(height);
    const half_width: i32 = @max(1, @divTrunc(SLASH_HALF_THICKNESS * signed_width, signed_height));
    for (0..height) |y| {
        const signed_y: i32 = @intCast(y);
        const row = pixels[y * width .. y * width + width];
        const center_x = @divTrunc((signed_height - signed_y) * signed_width, signed_height);
        const start: usize = @intCast(@max(0, center_x - half_width));
        const end: usize = @intCast(@max(0, @min(signed_width, center_x + half_width + 1)));
        if (start < end) @memset(row[start..end], color);
    }
}

fn shortSide(canvas: Canvas) f32 {
    return @floatFromInt(@min(canvas.width, canvas.height));
}

fn canvasCenter(canvas: Canvas) Point {
    return .{ @as(f32, @floatFromInt(canvas.width)) / 2, @as(f32, @floatFromInt(canvas.height)) / 2 };
}

/// `strokes` sized to a `size`-wide square centred on `center`, clipped to the canvas.
fn drawGlyph(canvas: Canvas, color: u32, center: Point, size: f32, strokes: []const Stroke) void {
    const thickness = @max(2.0, size * STROKE_THICKNESS);
    const side: Point = @splat(size);
    const reach = size / 2 + thickness;
    const rows = clippedSpan(center[1], reach, canvas.height);
    const columns = clippedSpan(center[0], reach, canvas.width);
    for (rows[0]..rows[1]) |y| {
        for (columns[0]..columns[1]) |x| {
            const point: Point = .{ @floatFromInt(x), @floatFromInt(y) };
            for (strokes) |stroke| {
                if (geometry.distanceToSegment(point, center + stroke[0] * side, center + stroke[1] * side) > thickness / 2) continue;
                canvas.pixels[y * canvas.width + x] = color;
                break;
            }
        }
    }
}

fn drawRing(canvas: Canvas, color: u32, center: Point, radius: f32, thickness: f32) void {
    const reach = radius + thickness;
    const rows = clippedSpan(center[1], reach, canvas.height);
    const columns = clippedSpan(center[0], reach, canvas.width);
    for (rows[0]..rows[1]) |y| {
        for (columns[0]..columns[1]) |x| {
            const point: Point = .{ @floatFromInt(x), @floatFromInt(y) };
            const offset = point - center;
            const distance = @sqrt(@reduce(.Add, offset * offset));
            if (@abs(distance - radius) <= thickness / 2) canvas.pixels[y * canvas.width + x] = color;
        }
    }
}

/// The pixel indices within `reach` of `center`, kept inside 0..`limit`.
fn clippedSpan(center: f32, reach: f32, limit: usize) [2]usize {
    const float_limit: f32 = @floatFromInt(limit);
    const high: usize = @intFromFloat(std.math.clamp(center + reach + 1, 0, float_limit));
    const low: usize = @intFromFloat(std.math.clamp(center - reach, 0, float_limit));
    return .{ @min(low, high), high };
}

/// Top, bottom, left, right; each runs its edge's full length.
fn borderRegions(width: usize, height: usize, border_width: usize) [4]BorderRegion {
    return .{
        .{ .x_start = 0, .y_start = 0, .x_end = width, .y_end = border_width },
        .{ .x_start = 0, .y_start = height - border_width, .x_end = width, .y_end = height },
        .{ .x_start = 0, .y_start = 0, .x_end = border_width, .y_end = height },
        .{ .x_start = width - border_width, .y_start = 0, .x_end = width, .y_end = height },
    };
}

fn drawLengthwisePattern(canvas: Canvas, border_width: usize, color: u32, pattern: LengthwisePattern) void {
    const pixels = canvas.pixels;
    const width = canvas.width;
    const height = canvas.height;

    for (borderRegions(width, height, border_width)) |region| {
        const is_horizontal = region.width() == width;

        for (region.y_start..region.y_end) |y| {
            const row_start = y * width;
            for (region.x_start..region.x_end) |x| {
                if (pattern.marks(if (is_horizontal) x else y)) pixels[row_start + x] = color;
            }
        }
    }
}

test "calculateTextPosition centres text and clamps it inside the overlay" {
    const text: TextDimensions = .{ .width = 20, .height = 10 };
    const overlay: TextDimensions = .{ .width = 100, .height = 50 };
    try std.testing.expectEqual(geometry.Point{ .x = 40, .y = 20 }, calculateTextPosition(.center, text, overlay, 0, 0));
    try std.testing.expectEqual(geometry.Point{ .x = 80, .y = 40 }, calculateTextPosition(.bottom_right, text, overlay, 30, 30));
}

test "the preview's anchors match the thumbnails' at real size" {
    const size = [2]i32{ 21, 10 };
    const box = [2]i32{ 100, 51 };
    for (std.enums.values(TextPosition)) |position| {
        const pixels = anchorOrigin(i32, position, size, box);
        const scaled = anchorOrigin(f32, position, .{ 21, 10 }, .{ 100, 51 });
        try std.testing.expectEqual(@as(f32, @floatFromInt(pixels[0])), @floor(scaled[0]));
        try std.testing.expectEqual(@as(f32, @floatFromInt(pixels[1])), @floor(scaled[1]));
    }
}

test "placedOrigin keeps something bigger than its box at the box's start" {
    try std.testing.expectEqual([2]f32{ 0, 0 }, placedOrigin(f32, .bottom_right, .{ 50, 50 }, .{ 20, 20 }, .{ 5, 5 }));
}

test "a text in a corner rounds only the corner facing into the thumbnail" {
    try std.testing.expect(freeCorners(i32, .{ 0, 0 }, .{ 30, 10 }, .{ 100, 50 }).eql(.initOne(.bottom_right)));
    try std.testing.expect(freeCorners(i32, .{ 70, 40 }, .{ 30, 10 }, .{ 100, 50 }).eql(.initOne(.top_left)));
}

test "a text on one side squares both corners on that side" {
    const left_center = freeCorners(f32, .{ 0, 20 }, .{ 30, 10 }, .{ 100, 50 });
    try std.testing.expect(left_center.eql(.init(.{ .top_right = true, .bottom_right = true })));
}

test "a text clear of every side rounds all four corners" {
    try std.testing.expect(freeCorners(i32, .{ 5, 5 }, .{ 30, 10 }, .{ 100, 50 }).eql(.full));
}

test "alignedLineX keeps a line wider than its block at the block's start" {
    try std.testing.expectEqual(7, alignedLineX(7, 10, 30, .center));
    try std.testing.expectEqual(7, alignedLineX(7, 10, 30, .right));
}

test "borderRegions covers each edge at the border's width" {
    const regions = borderRegions(100, 50, 3);
    try std.testing.expectEqual(3, regions[0].y_end);
    try std.testing.expectEqual(47, regions[1].y_start);
    try std.testing.expectEqual(3, regions[2].x_end);
    try std.testing.expectEqual(97, regions[3].x_start);
}

test "a dash-dot border repeats a dash, a gap, a dot and a gap" {
    var pixels: [40 * 6]u32 = @splat(0);
    drawBorder(.{ .pixels = &pixels, .width = 40, .height = 6 }, 1, 0xFFFFFFFF, .dash_dot);
    try std.testing.expectEqual(0xFFFFFFFF, pixels[DASH_LENGTH - 1]);
    try std.testing.expectEqual(0, pixels[DASH_LENGTH]);
    try std.testing.expectEqual(0xFFFFFFFF, pixels[DASH_LENGTH + DASH_GAP]);
    try std.testing.expectEqual(0, pixels[DASH_LENGTH + DASH_GAP + 1]);
    try std.testing.expectEqual(0xFFFFFFFF, pixels[DASH_LENGTH + DASH_GAP + 1 + DASH_GAP]);
}

test "a solid border leaves the inside untouched" {
    var pixels: [8 * 6]u32 = @splat(0);
    drawBorder(.{ .pixels = &pixels, .width = 8, .height = 6 }, 1, 0xFFFFFFFF, .solid);
    try std.testing.expectEqual(0xFFFFFFFF, pixels[0]);
    try std.testing.expectEqual(0, pixels[2 * 8 + 3]);
}

test "a border too wide for a small thumbnail stays inside it, in every style" {
    for (std.enums.values(BorderStyle)) |style| {
        for ([_]usize{ 1, 2, 9, 16, 17, 40 }) |height| {
            var pixels: [30 * 40]u32 = @splat(0);
            drawBorder(.{ .pixels = &pixels, .width = 30, .height = height }, 50, 0xFFFFFFFF, style);
            try std.testing.expect(std.mem.allEqual(u32, pixels[30 * height ..], 0));
        }
    }

    var pixels: [30 * 16]u32 = @splat(0);
    drawBorder(.{ .pixels = &pixels, .width = 30, .height = 16 }, 50, 0xFFFFFFFF, .solid);
    try std.testing.expect(std.mem.allEqual(u32, &pixels, 0xFFFFFFFF));
}

test "a check mark covers its vertex and leaves the corners clear" {
    var pixels: [40 * 40]u32 = @splat(0);
    drawCheckMarkOverlay(.{ .pixels = &pixels, .width = 40, .height = 40 }, 0xFFFFFFFF, .check);
    // The vertex sits at (20 - 0.1 * 24, 20 + 0.3 * 24).
    try std.testing.expect(pixels[27 * 40 + 18] != 0);
    try std.testing.expectEqual(0, pixels[0]);
    try std.testing.expectEqual(0, pixels[39 * 40 + 39]);
}

test "a corner check mark stays in the top-right corner" {
    var pixels: [40 * 40]u32 = @splat(0);
    drawCheckMarkOverlay(.{ .pixels = &pixels, .width = 40, .height = 40 }, 0xFFFFFFFF, .corner_check);
    var drawn_count: usize = 0;
    for (0..40) |y| {
        for (0..40) |x| {
            if (pixels[y * 40 + x] == 0) continue;
            try std.testing.expect(x >= 20 and y < 20);
            drawn_count += 1;
        }
    }
    try std.testing.expect(drawn_count > 0);
}

test "the exclusion cross covers its centre and leaves the corners clear" {
    var pixels: [40 * 40]u32 = @splat(0);
    drawExclusionOverlay(.{ .pixels = &pixels, .width = 40, .height = 40 }, 0xFFFFFFFF, .x);
    try std.testing.expect(pixels[20 * 40 + 20] != 0);
    try std.testing.expectEqual(0, pixels[0]);
    try std.testing.expectEqual(0, pixels[39 * 40 + 39]);
}
