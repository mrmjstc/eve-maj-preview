//! The folder EVE's Mac client keeps its settings under, as Windows' does in local app data.
const std = @import("std");
const log = @import("../../log.zig");

const slog = log.Scoped("local_app_data");

pub fn find(arena: std.mem.Allocator, environ_map: *const std.process.Environ.Map) ![]const []const u8 {
    const home = environ_map.get("HOME") orelse {
        slog.warn("Failed to find EVE's settings: HOME isn't set", .{});
        return &.{};
    };
    return arena.dupe([]const u8, &.{try std.Io.Dir.path.join(arena, &.{ home, "Library", "Application Support" })});
}
