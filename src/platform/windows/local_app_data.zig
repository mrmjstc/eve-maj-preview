//! Windows' local app data folder, from the environment.
const std = @import("std");
const log = @import("../../log.zig");

const slog = log.Scoped("local_app_data");

pub fn find(arena: std.mem.Allocator, environ_map: *const std.process.Environ.Map) ![]const []const u8 {
    const folder = environ_map.get("LOCALAPPDATA") orelse {
        slog.warn("Failed to read LOCALAPPDATA", .{});
        return &.{};
    };
    return arena.dupe([]const u8, &.{folder});
}
