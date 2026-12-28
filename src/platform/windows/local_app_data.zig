//! Windows' local app data folder, from the environment.
const std = @import("std");
const local_app_data = @import("../local_app_data.zig");
const log = @import("../../log.zig");

const Folder = local_app_data.Folder;
const slog = log.Scoped("local_app_data");

pub fn find(arena: std.mem.Allocator, environ_map: *const std.process.Environ.Map) ![]const Folder {
    const path = environ_map.get("LOCALAPPDATA") orelse {
        slog.warn("Failed to find EVE's settings: LOCALAPPDATA isn't set", .{});
        return &.{};
    };
    return arena.dupe(Folder, &.{.{ .path = path, .prefix_name = "" }});
}
