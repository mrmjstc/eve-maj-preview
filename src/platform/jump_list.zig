//! The entries the app adds to its taskbar button's right-click menu, which Windows calls a jump list; Linux and macOS have no counterpart the app can fill.
const std = @import("std");
const builtin = @import("builtin");

const impl = switch (builtin.target.os.tag) {
    .windows => @import("windows/jump_list.zig"),
    .linux => @import("linux/jump_list.zig"),
    .macos => @import("macos/jump_list.zig"),
    else => @compileError("Unsupported OS"),
};

/// Whether setTasks can succeed.
pub const IS_SUPPORTED: bool = impl.IS_SUPPORTED;

/// An entry that starts this executable.
pub const Task = struct {
    /// Borrowed for the call.
    label: []const u8,
    /// The one argument the executable is started with; borrowed for the call.
    argument: []const u8,
};

/// Replaces the menu's entries, which stay after the app exits; doesn't log.
pub fn setTasks(allocator: std.mem.Allocator, tasks: []const Task) !void {
    try impl.setTasks(allocator, tasks);
}
