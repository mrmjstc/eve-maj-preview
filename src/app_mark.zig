//! The app's mark, packed into the executable and unpacked at the half size the configuration window shows it, or at full size.
const std = @import("std");
const rgba = @import("util/rgba.zig");

const PACKED = @embedFile("assets/icon_36x36.rgba.zlib");
const PACKED_SIZE = 36;
/// Its width and height in pixels.
pub const SIZE = PACKED_SIZE / 2;
/// The packed art's width and height, for a tray drawing icons at double size.
pub const FULL_SIZE = PACKED_SIZE;

/// Straight 0xAARRGGBB, SIZE pixels a row.
pub const Mark = [SIZE * SIZE]u32;
/// Straight 0xAARRGGBB, FULL_SIZE pixels a row.
pub const FullMark = [FULL_SIZE * FULL_SIZE]u32;

/// Doesn't log.
pub fn unpack() !Mark {
    const pixels = try unpackRgba();
    var mark: Mark = undefined;
    rgba.halvedArgb(&pixels, PACKED_SIZE, &mark);
    return mark;
}

/// Doesn't log.
pub fn unpackFull() !FullMark {
    const pixels = try unpackRgba();
    var mark: FullMark = undefined;
    for (&mark, 0..) |*pixel, index| {
        const source = pixels[index * 4 ..][0..4];
        pixel.* = @as(u32, source[3]) << 24 | @as(u32, source[0]) << 16 | @as(u32, source[1]) << 8 | source[2];
    }
    return mark;
}

fn unpackRgba() ![PACKED_SIZE * PACKED_SIZE * 4]u8 {
    var pixels: [PACKED_SIZE * PACKED_SIZE * 4]u8 = undefined;
    var input: std.Io.Reader = .fixed(PACKED);
    var decompress: std.compress.flate.Decompress = .init(&input, .zlib, &.{});
    var output: std.Io.Writer = .fixed(&pixels);
    const length = try decompress.reader.streamRemaining(&output);
    if (length != pixels.len) return error.TruncatedMark;
    return pixels;
}
