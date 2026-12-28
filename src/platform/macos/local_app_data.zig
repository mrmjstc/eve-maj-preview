//! The folder EVE's Mac client keeps its settings under, as Windows' does in local app data.
const std = @import("std");
const local_app_data = @import("../local_app_data.zig");
const log = @import("../../log.zig");

const Folder = local_app_data.Folder;
const slog = log.Scoped("local_app_data");

pub fn find(arena: std.mem.Allocator, environ_map: *const std.process.Environ.Map) ![]const Folder {
    const home = environ_map.get("HOME") orelse {
        slog.warn("Failed to find EVE's settings: HOME isn't set", .{});
        return &.{};
    };
    const path = try std.Io.Dir.path.join(arena, &.{ home, "Library", "Application Support" });
    return arena.dupe(Folder, &.{.{ .path = path, .prefix_name = "" }});
}
