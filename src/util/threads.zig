//! Starts the app's threads with a stack sized for what they do.
const std = @import("std");

/// Written only at startup; the default suits Linux, where it's a stack's limit and only touched pages cost memory.
var g_stack_size: usize = 1024 * 1024;

/// At startup, before any thread is spawned.
pub fn setStackSize(size: usize) void {
    g_stack_size = size;
}

/// `std.Thread.spawn` with the app's stack size.
pub fn spawn(comptime function: anytype, args: anytype) std.Thread.SpawnError!std.Thread {
    return std.Thread.spawn(.{ .stack_size = g_stack_size }, function, args);
}
