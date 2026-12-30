//! Opening links and folders through the Windows shell.
const std = @import("std");
const win32 = @import("win32.zig");
const os_error = @import("os_error.zig");

pub fn openUrl(url: []const u8) !void {
    if (!win32.shellOpenUrl(url)) return error.OpenFailed;
}

pub fn openFolder(allocator: std.mem.Allocator, path: []const u8) !void {
    const terminated_path = try allocator.dupeSentinel(u8, path, 0);
    defer allocator.free(terminated_path);
    if (!win32.shellOpen(terminated_path.ptr, null)) return os_error.last(.err, error.OpenFailed);
}
