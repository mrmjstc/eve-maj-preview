//! Decoding a JPEG or PNG, e.g. a character portrait or an alliance logo, into RGBA pixels: WIC on Windows, stb_image on Linux and macOS.
const std = @import("std");
const builtin = @import("builtin");

const impl = switch (builtin.target.os.tag) {
    .windows => @import("windows/image.zig"),
    .linux => @import("linux/image.zig"),
    .macos => @import("macos/image.zig"),
    else => @compileError("Unsupported OS"),
};

/// Larger images are refused rather than decoded.
pub const MAX_SIDE = 1024;

pub const Decoded = struct {
    /// RGBA, `width` * 4 bytes a row; owned, freed by deinit.
    pixels: []u8,
    width: u32,
    height: u32,

    pub fn deinit(self: *Decoded, allocator: std.mem.Allocator) void {
        allocator.free(self.pixels);
    }
};

/// The first frame, refusing images over MAX_SIDE pixels a side; doesn't log.
pub fn decodeRgba(allocator: std.mem.Allocator, encoded: []const u8) !Decoded {
    return impl.decodeRgba(allocator, encoded);
}
