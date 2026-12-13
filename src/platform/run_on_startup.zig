//! Starting the app when the user signs in: Windows' Run registry key, or an XDG autostart entry on Linux.
const std = @import("std");
const builtin = @import("builtin");

const impl = switch (builtin.os.tag) {
    .windows => @import("windows/run_on_startup.zig"),
    .linux => @import("linux/run_on_startup.zig"),
    else => @compileError("Unsupported OS"),
};

/// Adds the startup entry, pointing at this executable, or removes it; logs its own failures.
pub fn apply(allocator: std.mem.Allocator, io: std.Io, is_enabled: bool) void {
    impl.apply(allocator, io, is_enabled);
}
