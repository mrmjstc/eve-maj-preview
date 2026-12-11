//! Opening a link in the user's browser, or a folder in their file manager.
const std = @import("std");
const builtin = @import("builtin");
const win32 = @import("win32.zig");

/// Doesn't log; Linux can't open one yet.
pub fn openUrl(url: []const u8) !void {
    if (builtin.os.tag != .windows) return error.NotOnLinux;
    if (!win32.shellOpenUrl(url)) return error.OpenFailed;
}

/// Doesn't log; Linux can't open one yet.
pub fn openFolder(allocator: std.mem.Allocator, path: []const u8) !void {
    if (builtin.os.tag != .windows) return error.NotOnLinux;
    const terminated_path = try allocator.dupeSentinel(u8, path, 0);
    defer allocator.free(terminated_path);
    if (!win32.shellOpen(terminated_path.ptr, null)) return error.OpenFailed;
}
