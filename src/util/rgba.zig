//! Pure operations on RGBA pixel buffers; no I/O.
const std = @import("std");

/// Fades the four corners to transparent along a `radius`-pixel arc, anti-aliased; scales every channel, so it suits premultiplied blending too.
pub fn roundCorners(pixels: []u8, width: u32, height: u32, radius: u32) void {
    std.debug.assert(pixels.len == @as(usize, width) * height * 4);
    const corner = @min(radius, width / 2, height / 2);
    const corner_radius: f32 = @floatFromInt(corner);
    for (0..corner) |y| {
        for (0..corner) |x| {
            const delta_x = corner_radius - (@as(f32, @floatFromInt(x)) + 0.5);
            const delta_y = corner_radius - (@as(f32, @floatFromInt(y)) + 0.5);
            const coverage = std.math.clamp(corner_radius - @sqrt(delta_x * delta_x + delta_y * delta_y) + 0.5, 0, 1);
            if (coverage >= 1) continue;
            const right = width - 1 - x;
            const bottom = height - 1 - y;
            for ([_][2]usize{ .{ x, y }, .{ right, y }, .{ x, bottom }, .{ right, bottom } }) |point| {
                const offset = (point[1] * width + point[0]) * 4;
                for (pixels[offset..][0..4]) |*channel| {
                    channel.* = @intFromFloat(@round(@as(f32, @floatFromInt(channel.*)) * coverage));
                }
            }
        }
    }
}

/// Greys top-down straight RGBA above its bottom `coloured_rows`, like a bar filling upwards.
pub fn greyAboveBottom(pixels: []u8, width: u32, coloured_rows: u32) void {
    const row_bytes = @as(usize, width) * 4;
    std.debug.assert(pixels.len % row_bytes == 0);
    const grey_rows = pixels.len / row_bytes -| coloured_rows;
    toGrey(pixels[0 .. grey_rows * row_bytes]);
}

/// Each straight RGBA pixel to its luma, keeping its alpha.
pub fn toGrey(pixels: []u8) void {
    std.debug.assert(pixels.len % 4 == 0);
    for (0..pixels.len / 4) |i| {
        const pixel = pixels[i * 4 ..][0..4];
        // Rec. 709's luma weights, out of 256.
        const grey: u8 = @intCast((@as(u32, pixel[0]) * 54 + @as(u32, pixel[1]) * 183 + @as(u32, pixel[2]) * 19) >> 8);
        @memset(pixel[0..3], grey);
    }
}

/// Into the BGRA order GDI reads, each colour multiplied by its alpha as UpdateLayeredWindow expects.
pub fn toPremultipliedBgra(pixels: []u8) void {
    std.debug.assert(pixels.len % 4 == 0);
    for (0..pixels.len / 4) |i| {
        const pixel = pixels[i * 4 ..][0..4];
        const alpha = pixel[3];
        const red = pixel[0];
        pixel[0] = premultiply(pixel[2], alpha);
        pixel[1] = premultiply(pixel[1], alpha);
        pixel[2] = premultiply(red, alpha);
    }
}

fn premultiply(channel: u8, alpha: u8) u8 {
    return @intCast((@as(u16, channel) * alpha + 127) / 255);
}

fn solidPixels(comptime size: u32) [size * size * 4]u8 {
    return @splat(255);
}

fn alphaAt(pixels: []const u8, width: u32, x: usize, y: usize) u8 {
    return pixels[(y * width + x) * 4 + 3];
}

const testing = std.testing;

test "roundCorners clears every corner pixel and keeps the middle" {
    var pixels = solidPixels(8);
    roundCorners(&pixels, 8, 8, 3);
    try testing.expectEqual(@as(u8, 0), alphaAt(&pixels, 8, 0, 0));
    try testing.expectEqual(@as(u8, 0), alphaAt(&pixels, 8, 7, 0));
    try testing.expectEqual(@as(u8, 0), alphaAt(&pixels, 8, 0, 7));
    try testing.expectEqual(@as(u8, 0), alphaAt(&pixels, 8, 7, 7));
    try testing.expectEqual(@as(u8, 255), alphaAt(&pixels, 8, 4, 4));
    try testing.expectEqual(@as(u8, 255), alphaAt(&pixels, 8, 3, 0));
}

test "roundCorners leaves a partly covered edge pixel partly opaque" {
    var pixels = solidPixels(8);
    roundCorners(&pixels, 8, 8, 3);
    const edge = alphaAt(&pixels, 8, 1, 0);
    try testing.expect(edge > 0 and edge < 255);
}

test "roundCorners with a radius of 0 changes nothing" {
    var pixels = solidPixels(4);
    roundCorners(&pixels, 4, 4, 0);
    try testing.expectEqualSlices(u8, &solidPixels(4), &pixels);
}

test "toGrey turns a pixel into its luma and keeps its alpha" {
    var pixels = [_]u8{ 255, 0, 0, 200 };
    toGrey(&pixels);
    try testing.expectEqualSlices(u8, &.{ 53, 53, 53, 200 }, &pixels);
}

test "greyAboveBottom greys only the rows above the coloured ones" {
    // One pixel wide, three rows, top to bottom.
    var pixels = [_]u8{ 255, 0, 0, 255, 255, 0, 0, 255, 255, 0, 0, 255 };
    greyAboveBottom(&pixels, 1, 1);
    try testing.expectEqualSlices(u8, &.{ 53, 53, 53, 255, 53, 53, 53, 255, 255, 0, 0, 255 }, &pixels);
}

test "greyAboveBottom with every row coloured changes nothing" {
    var pixels = [_]u8{ 10, 200, 30, 255, 10, 200, 30, 255 };
    greyAboveBottom(&pixels, 1, 5);
    try testing.expectEqualSlices(u8, &.{ 10, 200, 30, 255, 10, 200, 30, 255 }, &pixels);
}

test "toPremultipliedBgra swaps red and blue of an opaque pixel" {
    var pixels = [_]u8{ 10, 20, 30, 255 };
    toPremultipliedBgra(&pixels);
    try testing.expectEqualSlices(u8, &.{ 30, 20, 10, 255 }, &pixels);
}

test "toPremultipliedBgra scales colours by a partial alpha" {
    var pixels = [_]u8{ 200, 100, 0, 128 };
    toPremultipliedBgra(&pixels);
    try testing.expectEqualSlices(u8, &.{ 0, 50, 100, 128 }, &pixels);
}

test "toPremultipliedBgra clears the colour of a transparent pixel" {
    var pixels = [_]u8{ 255, 255, 255, 0 };
    toPremultipliedBgra(&pixels);
    try testing.expectEqualSlices(u8, &.{ 0, 0, 0, 0 }, &pixels);
}
