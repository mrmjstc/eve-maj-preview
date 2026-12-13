//! Opening links and folders through xdg-open, which hands them to the desktop's choice of app.
const std = @import("std");
const detached_process = @import("detached_process.zig");

/// Far past any link or folder the app opens, with room for the terminator.
const MAX_TARGET_SIZE = 2048;

pub fn openUrl(url: []const u8) !void {
    try xdgOpen(url);
}

pub fn openFolder(_: std.mem.Allocator, path: []const u8) !void {
    try xdgOpen(path);
}

fn xdgOpen(target: []const u8) !void {
    var buffer: [MAX_TARGET_SIZE]u8 = undefined;
    const terminated_target = try std.mem.printSentinel(&buffer, "{s}", .{target}, 0);
    try detached_process.start(&[_:null]?[*:0]const u8{ "xdg-open", terminated_target.ptr }, null);
}
