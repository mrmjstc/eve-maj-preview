//! The monitors connected now as a monitor setup, and whether they're the ones a profile's places are for.
const std = @import("std");
const monitor_id = @import("../platform/monitor_id.zig");
const config_mod = @import("../config.zig");
const monitor_setups = @import("../config/monitor_setups.zig");
const log = @import("../log.zig");

const MonitorId = monitor_id.MonitorId;
const slog = log.Scoped("monitors");

/// Null with none connected, as while a laptop sleeps, and while the OS won't say what they are; all of it in `arena`.
pub fn connected(arena: std.mem.Allocator) !?monitor_setups.Description {
    var found: [monitor_id.MAX_COUNT]MonitorId = undefined;
    var monitors: std.ArrayList(monitor_setups.Monitor) = .empty;
    for (MonitorId.list(&found)) |monitor| {
        var name_buffer: [monitor_id.NAME_CAPACITY]u8 = undefined;
        const name = monitor.name(&name_buffer) orelse return null;
        const resolution = monitor.resolution() orelse return null;
        try monitors.append(arena, .{ .name = try arena.dupe(u8, name), .resolution = resolution });
    }
    return if (monitors.items.len > 0) try monitor_setups.describe(arena, monitors.items) else null;
}

/// Whether a place on screen now may be saved: false between monitors changing and the profile following them, when it would land in the places of the setup just left.
pub fn canSavePlaces(config: *const config_mod.Config) bool {
    const setup = config.places_setup orelse return true;
    var arena: std.heap.ArenaAllocator = .init(config.allocator);
    defer arena.deinit();
    const description = connected(arena.allocator()) catch |err| {
        slog.err("Failed to identify the monitors, so a place isn't saved: {}", .{err});
        return false;
    };
    if (description) |current| {
        if (current.setup.eql(setup)) return true;
    }
    slog.info("Didn't save a place, since the monitors are changing", .{});
    return false;
}
