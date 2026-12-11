//! The app's mark, packed into the executable, at the half size the configuration window shows it.
const std = @import("std");
const rgba = @import("util/rgba.zig");

const PACKED = @embedFile("assets/icon_36x36.rgba.zlib");
const PACKED_SIZE = 36;
/// Its width and height in pixels.
pub const SIZE = PACKED_SIZE / 2;

/// Straight 0xAARRGGBB, SIZE pixels a row.
pub const Mark = [SIZE * SIZE]u32;

/// Doesn't log.
pub fn unpack() !Mark {
    var pixels: [PACKED_SIZE * PACKED_SIZE * 4]u8 = undefined;
    var input: std.Io.Reader = .fixed(PACKED);
    var decompress: std.compress.flate.Decompress = .init(&input, .zlib, &.{});
    var output: std.Io.Writer = .fixed(&pixels);
    const length = try decompress.reader.streamRemaining(&output);
    if (length != pixels.len) return error.TruncatedMark;
    var mark: Mark = undefined;
    rgba.halvedArgb(&pixels, PACKED_SIZE, &mark);
    return mark;
}
