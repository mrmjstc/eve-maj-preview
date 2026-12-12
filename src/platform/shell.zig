//! Opening a link in the user's browser, or a folder in their file manager.
const std = @import("std");
const builtin = @import("builtin");
const win32 = @import("win32.zig");
const detached_process = @import("linux/detached_process.zig");

/// Only http(s) links, so a link can't run a file or another handler; doesn't log.
pub fn openUrl(url: []const u8) !void {
    if (!win32.isWebUrl(url)) return error.InvalidUrl;
    if (builtin.os.tag != .windows) return openOnLinux(url);
    if (!win32.shellOpenUrl(url)) return error.OpenFailed;
}

/// Doesn't log.
pub fn openFolder(allocator: std.mem.Allocator, path: []const u8) !void {
    if (builtin.os.tag != .windows) return openOnLinux(path);
    const terminated_path = try allocator.dupeSentinel(u8, path, 0);
    defer allocator.free(terminated_path);
    if (!win32.shellOpen(terminated_path.ptr, null)) return error.OpenFailed;
}

fn openOnLinux(target: []const u8) !void {
    var buffer: [2048]u8 = undefined;
    const terminated_target = try std.mem.printSentinel(&buffer, "{s}", .{target}, 0);
    try detached_process.start(&[_:null]?[*:0]const u8{ "xdg-open", terminated_target.ptr });
}
