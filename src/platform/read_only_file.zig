//! Whether a file can be written to, as EVE's settings lock sets it: Windows' read-only attribute, or the write permissions on Linux and macOS.
const std = @import("std");
const builtin = @import("builtin");

const impl = switch (builtin.target.os.tag) {
    .windows => @import("windows/read_only_file.zig"),
    .linux => @import("linux/read_only_file.zig"),
    .macos => @import("macos/read_only_file.zig"),
    else => @compileError("Unsupported OS"),
};

/// Doesn't log.
pub fn isReadOnly(allocator: std.mem.Allocator, io: std.Io, path: []const u8) !bool {
    return impl.isReadOnly(allocator, io, path);
}

/// Unlocking gives back the owner's write permission alone on Linux and macOS; doesn't log.
pub fn setReadOnly(allocator: std.mem.Allocator, io: std.Io, path: []const u8, is_read_only: bool) !void {
    try impl.setReadOnly(allocator, io, path, is_read_only);
}
