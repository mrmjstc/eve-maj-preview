//! No jump list: the Dock shows the app only while its settings are open, and its menu isn't kept once the app exits.
const std = @import("std");
const jump_list = @import("../jump_list.zig");

const Task = jump_list.Task;

pub const IS_SUPPORTED = false;

pub fn setTasks(_: std.mem.Allocator, _: []const Task) !void {
    return error.Unsupported;
}
