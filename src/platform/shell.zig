//! Opening a link in the user's browser, or a folder in their file manager.
const std = @import("std");
const builtin = @import("builtin");
const win32 = @import("win32.zig");

const impl = switch (builtin.os.tag) {
    .windows => @import("windows/shell.zig"),
    .linux => @import("linux/shell.zig"),
    else => @compileError("Unsupported OS"),
};

/// Only http(s) links, so a link can't run a file or another handler; doesn't log.
pub fn openUrl(url: []const u8) !void {
    if (!win32.isWebUrl(url)) return error.InvalidUrl;
    try impl.openUrl(url);
}

/// Doesn't log.
pub fn openFolder(allocator: std.mem.Allocator, path: []const u8) !void {
    try impl.openFolder(allocator, path);
}
