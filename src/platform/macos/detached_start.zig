//! Starting a program that outlives the app: an app bundle through `open`, so it counts as a new app, anything else directly.
const std = @import("std");
const app_bundle = @import("app_bundle.zig");
const log = @import("../../log.zig");

const slog = log.Scoped("detached_start");

/// Room for a system error's description.
const ERROR_TEXT_SIZE = 256;

// Declared in native/services.h.
extern fn services_launch(path: [*:0]const u8, bundle_path: ?[*:0]const u8, arguments: [*]const [*:0]const u8, argument_count: usize, working_folder: [*:0]const u8, error_text: [*]u8, error_capacity: usize) bool;

pub fn start(arena: std.mem.Allocator, path: []const u8, arguments: []const [:0]const u8) !void {
    const dir_path = std.Io.Dir.path.dirname(path) orelse {
        slog.err("Failed to run '{s}': it names no folder", .{path});
        return error.MissingFolder;
    };
    const terminated_path = try arena.dupeSentinel(u8, path, 0);
    const terminated_dir_path = try arena.dupeSentinel(u8, dir_path, 0);
    const bundle_path: ?[:0]const u8 = if (app_bundle.holding(path)) |bundle| try arena.dupeSentinel(u8, bundle, 0) else null;
    const pointers = try arena.alloc([*:0]const u8, arguments.len);
    for (arguments, pointers) |argument, *slot| slot.* = argument.ptr;
    var error_text: [ERROR_TEXT_SIZE]u8 = @splat(0);
    if (!services_launch(terminated_path.ptr, if (bundle_path) |bundle| bundle.ptr else null, pointers.ptr, pointers.len, terminated_dir_path.ptr, &error_text, error_text.len)) {
        slog.err("Failed to run '{s}': {s}", .{ path, std.mem.sliceTo(&error_text, 0) });
        return error.LaunchFailed;
    }
}
