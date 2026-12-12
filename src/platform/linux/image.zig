//! Decodes a JPEG or PNG, e.g. a character portrait, into RGBA pixels with the vendored stb_image.
const std = @import("std");

/// Larger images are refused rather than decoded, as on Windows.
const MAX_SIDE = 1024;
const RGBA_CHANNELS = 4;

extern fn stbi_info_from_memory(buffer: [*]const u8, length: c_int, width: *c_int, height: *c_int, channels_in_file: *c_int) c_int;
/// Freed with stbi_image_free.
extern fn stbi_load_from_memory(buffer: [*]const u8, length: c_int, width: *c_int, height: *c_int, channels_in_file: *c_int, desired_channels: c_int) ?[*]u8;
extern fn stbi_image_free(pixels: ?*anyopaque) void;

pub const Decoded = struct {
    /// RGBA, `width` * 4 bytes a row; owned, freed by deinit.
    pixels: []u8,
    width: u32,
    height: u32,

    pub fn deinit(self: Decoded, allocator: std.mem.Allocator) void {
        allocator.free(self.pixels);
    }
};

/// Doesn't log.
pub fn decodeRgba(allocator: std.mem.Allocator, encoded: []const u8) !Decoded {
    const length = std.math.cast(c_int, encoded.len) orelse return error.InvalidImageSize;
    var width: c_int = 0;
    var height: c_int = 0;
    var channels: c_int = 0;
    if (stbi_info_from_memory(encoded.ptr, length, &width, &height, &channels) == 0) return error.DecodeFailed;
    if (width <= 0 or height <= 0 or width > MAX_SIDE or height > MAX_SIDE) return error.InvalidImageSize;

    const decoded = stbi_load_from_memory(encoded.ptr, length, &width, &height, &channels, RGBA_CHANNELS) orelse return error.DecodeFailed;
    defer stbi_image_free(decoded);
    const pixel_count = @as(usize, @intCast(width)) * @as(usize, @intCast(height));
    return .{
        .pixels = try allocator.dupe(u8, decoded[0 .. pixel_count * RGBA_CHANNELS]),
        .width = @intCast(width),
        .height = @intCast(height),
    };
}
