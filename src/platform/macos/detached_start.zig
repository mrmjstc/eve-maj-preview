//! Starting a program that outlives the app: an app bundle through `open`, so it counts as a new app, anything else directly.
const std = @import("std");
const log = @import("../../log.zig");

const slog = log.Scoped("detached_start");

const BUNDLE_EXTENSION = ".app";
const BUNDLE_EXECUTABLE_FOLDER = "/Contents/MacOS";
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
    const bundle_path: ?[:0]const u8 = if (bundleOf(path)) |bundle| try arena.dupeSentinel(u8, bundle, 0) else null;
    const pointers = try arena.alloc([*:0]const u8, arguments.len);
    for (arguments, pointers) |argument, *slot| slot.* = argument.ptr;
    var error_text: [ERROR_TEXT_SIZE]u8 = @splat(0);
    if (!services_launch(terminated_path.ptr, if (bundle_path) |bundle| bundle.ptr else null, pointers.ptr, pointers.len, terminated_dir_path.ptr, &error_text, error_text.len)) {
        slog.err("Failed to run '{s}': {s}", .{ path, std.mem.sliceTo(&error_text, 0) });
        return error.LaunchFailed;
    }
}

/// The .app holding `executable_path` as its executable, or null for a program outside one.
fn bundleOf(executable_path: []const u8) ?[]const u8 {
    const folder = std.Io.Dir.path.dirname(executable_path) orelse return null;
    const bundle = std.mem.cutSuffix(u8, folder, BUNDLE_EXECUTABLE_FOLDER) orelse return null;
    return if (std.mem.endsWith(u8, bundle, BUNDLE_EXTENSION)) bundle else null;
}

const testing = std.testing;

test "bundleOf finds the app holding an executable, spaces and all" {
    try testing.expectEqualStrings("/Applications/EVE-Maj Preview.app", bundleOf("/Applications/EVE-Maj Preview.app/Contents/MacOS/eve-maj-preview").?);
}

test "bundleOf is null for a program outside a bundle" {
    try testing.expectEqual(null, bundleOf("/usr/local/bin/eve-maj-preview"));
    try testing.expectEqual(null, bundleOf("/build/Contents/MacOS/eve-maj-preview"));
    try testing.expectEqual(null, bundleOf("/Applications/X.app/Contents/Resources/helper"));
}
