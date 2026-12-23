//! The installed font a font setting names, read as the bytes of its font file.
const std = @import("std");
const builtin = @import("builtin");
const fonts = @import("fonts.zig");

const impl = switch (builtin.target.os.tag) {
    .windows => @import("windows/system_fonts.zig"),
    .linux => @import("linux/system_fonts.zig"),
    .macos => @import("macos/system_fonts.zig"),
    else => @compileError("Unsupported OS"),
};

pub const FontFile = struct {
    /// Owned; freed in deinit.
    data: []u8,
    /// Which face of a font collection, or 0.
    face_index: u32,

    pub fn deinit(self: *FontFile, allocator: std.mem.Allocator) void {
        allocator.free(self.data);
    }
};

/// The face the OS would draw `name` in, which may be a substitute; null where installed fonts aren't looked up (Linux).
pub fn find(allocator: std.mem.Allocator, name: []const u8, weight: fonts.FontWeight) !?FontFile {
    return impl.find(allocator, name, weight);
}
