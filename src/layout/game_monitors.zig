//! The monitors connected now as EVE numbers them, each with the label a monitor setup saves for the one the game starts on.
const std = @import("std");
const monitor_id = @import("../platform/monitor_id.zig");
const monitor_setups = @import("../config/monitor_setups.zig");
const geometry = @import("../util/geometry.zig");

const MonitorId = monitor_id.MonitorId;

pub const GameMonitor = struct {
    /// See MonitorSetup.game_monitor.
    label: []const u8,
    eve_index: usize,
    pixels: geometry.Size,
    /// On the desktop.
    top_left: geometry.Point,
};

/// From left to right, in `arena`; empty while the OS won't say what they are.
pub fn connected(arena: std.mem.Allocator) ![]const GameMonitor {
    var found: [monitor_id.MAX_COUNT]MonitorId = undefined;
    var monitors: std.ArrayList(GameMonitor) = .empty;
    for (MonitorId.list(&found), 0..) |monitor, eve_index| {
        var name_buffer: [monitor_id.NAME_CAPACITY]u8 = undefined;
        const name = monitor.name(&name_buffer) orelse return &.{};
        const resolution = monitor.resolution() orelse return &.{};
        const rect = monitor.rect() orelse return &.{};
        try monitors.append(arena, .{
            .label = try monitor_setups.modelLabel(arena, .{ .name = name, .resolution = resolution }),
            .eve_index = eve_index,
            .pixels = monitor.pixelSize() orelse return &.{},
            .top_left = rect.topLeft(),
        });
    }
    try arrange(arena, monitors.items);
    return monitors.items;
}

/// Sorts them from left to right and numbers those alike.
fn arrange(arena: std.mem.Allocator, monitors: []GameMonitor) !void {
    std.mem.sort(GameMonitor, monitors, {}, isLeftOf);
    const models = try arena.alloc([]const u8, monitors.len);
    for (monitors, models, 0..) |*monitor, *model, index| {
        model.* = monitor.label;
        var number: usize = 1;
        for (models[0..index]) |other| {
            if (std.mem.eql(u8, other, model.*)) number += 1;
        }
        monitor.label = try monitor_setups.numberedLabel(arena, model.*, number);
    }
}

fn isLeftOf(_: void, first: GameMonitor, second: GameMonitor) bool {
    if (first.top_left.x != second.top_left.x) return first.top_left.x < second.top_left.x;
    return first.top_left.y < second.top_left.y;
}

const testing = std.testing;

fn testMonitor(label: []const u8, eve_index: usize, x: i32) GameMonitor {
    return .{ .label = label, .eve_index = eve_index, .pixels = .{ .width = 1920, .height = 1200 }, .top_left = .{ .x = x, .y = 0 } };
}

test "monitors alike are numbered from the left, whatever the OS's order" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var monitors = [_]GameMonitor{ testMonitor("Built-in 1800x1169", 0, 0), testMonitor("NEC 1920x1200", 1, 3720), testMonitor("NEC 1920x1200", 2, 1800) };
    try arrange(arena.allocator(), &monitors);
    try testing.expectEqualStrings("Built-in 1800x1169", monitors[0].label);
    try testing.expectEqualStrings("NEC 1920x1200", monitors[1].label);
    try testing.expectEqual(2, monitors[1].eve_index);
    try testing.expectEqualStrings("NEC 1920x1200 #2", monitors[2].label);
}
