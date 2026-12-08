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

/// Straight RGBA `width` wide, sides even, at half size as straight 0xAARRGGBB; colours weigh by alpha, so clear pixels don't darken edges.
pub fn halvedArgb(pixels: []const u8, width: u32, out: []u32) void {
    const height = pixels.len / 4 / width;
    const out_width = width / 2;
    std.debug.assert(width % 2 == 0 and height % 2 == 0 and out.len == out_width * (height / 2));
    for (out, 0..) |*pixel, index| {
        const x = index % out_width * 2;
        const y = index / out_width * 2;
        var alpha_sum: u32 = 0;
        var colour_sums: [3]u32 = @splat(0);
        for ([_][2]usize{ .{ 0, 0 }, .{ 1, 0 }, .{ 0, 1 }, .{ 1, 1 } }) |step| {
            const source = pixels[((y + step[1]) * width + x + step[0]) * 4 ..][0..4];
            alpha_sum += source[3];
            for (&colour_sums, source[0..3]) |*sum, channel| sum.* += @as(u32, channel) * source[3];
        }
        if (alpha_sum == 0) {
            pixel.* = 0;
            continue;
        }
        var argb: u32 = (alpha_sum + 2) / 4 << 24;
        for (colour_sums, [_]u5{ 16, 8, 0 }) |sum, shift| argb |= (sum + alpha_sum / 2) / alpha_sum << shift;
        pixel.* = argb;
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
    try testing.expectEqual(0, alphaAt(&pixels, 8, 0, 0));
    try testing.expectEqual(0, alphaAt(&pixels, 8, 7, 0));
    try testing.expectEqual(0, alphaAt(&pixels, 8, 0, 7));
    try testing.expectEqual(0, alphaAt(&pixels, 8, 7, 7));
    try testing.expectEqual(255, alphaAt(&pixels, 8, 4, 4));
    try testing.expectEqual(255, alphaAt(&pixels, 8, 3, 0));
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

test "halvedArgb averages a block's alpha and keeps the colour of its opaque pixels" {
    const pixels = [_]u8{ 255, 0, 0, 255, 0, 0, 0, 0, 0, 0, 0, 0, 255, 0, 0, 255 };
    var out: [1]u32 = undefined;
    halvedArgb(&pixels, 2, &out);
    try testing.expectEqual(0x80FF0000, out[0]);
}

test "halvedArgb averages opaque colours and clears a clear block" {
    const pixels = [_]u8{
        0,   0,   0,   255, 200, 100, 40, 255, 0, 0, 0, 0, 0, 0, 0, 0,
        200, 100, 40,  255, 0,   0,   0,  255, 0, 0, 0, 0, 0, 0, 0, 0,
    };
    var out: [2]u32 = undefined;
    halvedArgb(&pixels, 4, &out);
    try testing.expectEqualSlices(u32, &.{ 0xFF643214, 0 }, &out);
}

test "toPremultipliedBgra clears the colour of a transparent pixel" {
    var pixels = [_]u8{ 255, 255, 255, 0 };
    toPremultipliedBgra(&pixels);
    try testing.expectEqualSlices(u8, &.{ 0, 0, 0, 0 }, &pixels);
}
