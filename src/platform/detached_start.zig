//! Starting another program that outlives the app, as an update hands over to the new build.
const std = @import("std");
const builtin = @import("builtin");

const impl = switch (builtin.target.os.tag) {
    .windows => @import("windows/detached_start.zig"),
    .linux => @import("linux/detached_start.zig"),
    .macos => @import("macos/detached_start.zig"),
    else => @compileError("Unsupported OS"),
};

/// Runs `path` from its own folder and logs the OS's reason if it can't; no argument may hold a space, as Windows joins them.
pub fn start(arena: std.mem.Allocator, path: []const u8, arguments: []const [:0]const u8) !void {
    try impl.start(arena, path, arguments);
}
