//! Starting a program through the Windows shell.
const std = @import("std");
const win32 = @import("../win32.zig");
const log = @import("../../log.zig");

const slog = log.Scoped("detached_start");

pub fn start(arena: std.mem.Allocator, path: []const u8, arguments: []const [:0]const u8) !void {
    const terminated_path = try arena.dupeSentinel(u8, path, 0);
    const dir_path = std.Io.Dir.path.dirname(path) orelse {
        slog.err("Failed to run '{s}': it names no folder", .{path});
        return error.MissingFolder;
    };
    const terminated_dir_path = try arena.dupeSentinel(u8, dir_path, 0);
    const parameters = try std.mem.joinZ(arena, " ", arguments);
    if (!win32.shellRun(terminated_path.ptr, parameters.ptr, terminated_dir_path.ptr)) {
        slog.err("Failed to run '{s}': error {d}", .{ path, win32.GetLastError() });
        return error.ShellRunFailed;
    }
}
