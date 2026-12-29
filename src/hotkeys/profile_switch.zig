//! The profile the next- and previous-profile hotkeys switch to.
const std = @import("std");
const config = @import("../config.zig");
const cycle_order = @import("cycle_order.zig");
const strings = @import("../util/strings.zig");
const log = @import("../log.zig");

const slog = log.Scoped("hotkeys");

/// The profile after or before `current_profile` in the profiles folder, wrapping, which the caller owns; null, logged, when there's none.
pub fn cycleTarget(allocator: std.mem.Allocator, io: std.Io, current_profile: []const u8, is_forward: bool) ?[]const u8 {
    slog.info("{s} profile requested", .{if (is_forward) "Next" else "Previous"});

    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    const profiles = config.listProfiles(arena.allocator(), io) catch |err| {
        slog.err("Failed to enumerate profiles: {}", .{err});
        return null;
    };

    if (profiles.len == 0) {
        slog.warn("Failed to switch profile: the profiles folder has none", .{});
        return null;
    }

    const current_index = strings.indexOfString(profiles, current_profile);
    var order: cycle_order.CycleOrder = .init(current_index, profiles.len, .{ .is_forward = is_forward });
    const target_profile = profiles[order.next().?];
    slog.info("Cycling to {s} profile: {s} -> {s}", .{ if (is_forward) "next" else "previous", current_profile, target_profile });
    return allocator.dupe(u8, target_profile) catch |err| {
        slog.err("Failed to switch to profile '{s}': {}", .{ target_profile, err });
        return null;
    };
}
