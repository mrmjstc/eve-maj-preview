//! No jump list: a Linux desktop's panel takes its entries from an installed desktop entry, and the app installs none it could show.
const std = @import("std");
const jump_list = @import("../jump_list.zig");

const Task = jump_list.Task;

pub const IS_SUPPORTED = false;

pub fn setTasks(_: std.mem.Allocator, _: []const Task) !void {
    return error.Unsupported;
}
