//! Starting a program through a double fork, so it outlives the app.
const std = @import("std");
const detached_process = @import("detached_process.zig");
const log = @import("../../log.zig");

const slog = log.Scoped("detached_start");

pub fn start(arena: std.mem.Allocator, path: []const u8, arguments: []const [:0]const u8) !void {
    const terminated_path = try arena.dupeSentinel(u8, path, 0);
    const dir_path = std.Io.Dir.path.dirname(path) orelse {
        slog.err("Failed to run '{s}': it names no folder", .{path});
        return error.MissingFolder;
    };
    const terminated_dir_path = try arena.dupeSentinel(u8, dir_path, 0);
    const argv = try arena.allocSentinel(?[*:0]const u8, arguments.len + 1, null);
    argv[0] = terminated_path.ptr;
    for (arguments, argv[1..]) |argument, *slot| slot.* = argument.ptr;
    detached_process.start(argv.ptr, terminated_dir_path.ptr) catch |err| {
        slog.err("Failed to run '{s}': {}", .{ path, err });
        return err;
    };
}
