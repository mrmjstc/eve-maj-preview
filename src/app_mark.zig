//! The app's mark, packed into the executable and unpacked at each size the app shows it at.
const std = @import("std");
const rgba = @import("util/rgba.zig");

const PACKED = @embedFile("assets/icon_36x36.rgba.zlib");
const PACKED_SIZE = 36;
/// The 256px frame of assets/icon.ico.
const PACKED_SPLASH = @embedFile("assets/icon_256x256.rgba.zlib");
/// The mark's width and height in pixels.
pub const SIZE = PACKED_SIZE / 2;
/// The packed art's width and height, for a tray drawing icons at double size.
pub const FULL_SIZE = PACKED_SIZE;
/// The update splash's width and height in pixels.
pub const SPLASH_SIZE = 256;
/// The width and height in pixels of the icon an X11 window carries.
const WINDOW_ICON_SIZE = SPLASH_SIZE / 2;

/// Straight 0xAARRGGBB, SIZE pixels a row.
pub const Mark = [SIZE * SIZE]u32;
/// Straight 0xAARRGGBB, FULL_SIZE pixels a row.
pub const FullMark = [FULL_SIZE * FULL_SIZE]u32;
/// Premultiplied 0xAARRGGBB, SPLASH_SIZE pixels a row, as layered windows on both OSes take it.
pub const SplashMark = [SPLASH_SIZE * SPLASH_SIZE]u32;
/// Straight 0xAARRGGBB, WINDOW_ICON_SIZE pixels a row.
pub const WindowIcon = [WINDOW_ICON_SIZE * WINDOW_ICON_SIZE]u32;

/// Doesn't log.
pub fn unpack() !Mark {
    var pixels: [PACKED_SIZE * PACKED_SIZE * 4]u8 = undefined;
    try unpackInto(PACKED, &pixels);
    var mark: Mark = undefined;
    rgba.halvedArgb(&pixels, PACKED_SIZE, &mark);
    return mark;
}

/// Doesn't log.
pub fn unpackFull() !FullMark {
    var pixels: [PACKED_SIZE * PACKED_SIZE * 4]u8 = undefined;
    try unpackInto(PACKED, &pixels);
    var mark: FullMark = undefined;
    for (&mark, 0..) |*pixel, index| {
        const source = pixels[index * 4 ..][0..4];
        pixel.* = @as(u32, source[3]) << 24 | @as(u32, source[0]) << 16 | @as(u32, source[1]) << 8 | source[2];
    }
    return mark;
}

/// Grey above its bottom `coloured_rows`; doesn't log.
pub fn unpackSplash(mark: *SplashMark, coloured_rows: u32) !void {
    const pixels = std.mem.sliceAsBytes(mark);
    try unpackInto(PACKED_SPLASH, pixels);
    rgba.greyAboveBottom(pixels, SPLASH_SIZE, coloured_rows);
    // Its BGRA bytes read as 0xAARRGGBB on a little-endian machine.
    rgba.toPremultipliedBgra(pixels);
}

/// Doesn't log.
pub fn unpackWindowIcon(icon: *WindowIcon) !void {
    var pixels: [SPLASH_SIZE * SPLASH_SIZE * 4]u8 = undefined;
    try unpackInto(PACKED_SPLASH, &pixels);
    rgba.halvedArgb(&pixels, SPLASH_SIZE, icon);
}

/// The rows unpackSplash colours in, from the bottom up, as `fraction` goes from 0 to 1.
pub fn splashColouredRows(fraction: f32) u32 {
    return @intFromFloat(@round(std.math.clamp(fraction, 0, 1) * SPLASH_SIZE));
}

fn unpackInto(packed_rgba: []const u8, pixels: []u8) !void {
    var input: std.Io.Reader = .fixed(packed_rgba);
    var decompress: std.compress.flate.Decompress = .init(&input, .zlib, &.{});
    var output: std.Io.Writer = .fixed(pixels);
    const length = try decompress.reader.streamRemaining(&output);
    if (length != pixels.len) return error.TruncatedMark;
}
