//! Registering this executable as the evemajpreview:// handler for the current user: a registry URL class on Windows, a desktop entry on Linux, LaunchServices on macOS.
const std = @import("std");
const builtin = @import("builtin");

const impl = switch (builtin.target.os.tag) {
    .windows => @import("windows/protocol_handler.zig"),
    .linux => @import("linux/protocol_handler.zig"),
    .macos => @import("macos/protocol_handler.zig"),
    else => @compileError("Unsupported OS"),
};

/// Registers this executable, again whenever the handler points elsewhere, or removes a handler pointing at it, which macOS can't; logs its own failures.
pub fn apply(allocator: std.mem.Allocator, io: std.Io, is_enabled: bool) void {
    impl.apply(allocator, io, is_enabled);
}
