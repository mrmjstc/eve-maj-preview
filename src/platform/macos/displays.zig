//! The screens, in pixels at two to a point whatever each one's own scale, so a saved place means the same on all of them.
const std = @import("std");
const native = @import("native.zig");
const monitor_id = @import("../monitor_id.zig");
const geometry = @import("../../util/geometry.zig");

pub const Screen = native.Screen;

/// As native.h counts them.
pub const PIXELS_PER_POINT = 2;
/// Over the DEFAULT_DPI a point is.
pub const DPI: u32 = PIXELS_PER_POINT * geometry.DEFAULT_DPI;

/// The primary one first.
pub fn list(buffer: *[monitor_id.MAX_COUNT]Screen) []Screen {
    return buffer[0..native.maj_screens(buffer, buffer.len)];
}

pub fn find(id: usize) ?Screen {
    var buffer: [monitor_id.MAX_COUNT]Screen = undefined;
    for (list(&buffer)) |screen| {
        if (screen.id == id) return screen;
    }
    return null;
}

/// The one containing `point`, or the closest.
pub fn forPoint(point: geometry.Point) ?Screen {
    var buffer: [monitor_id.MAX_COUNT]Screen = undefined;
    return nearest(list(&buffer), point);
}

/// The one showing most of `rect`, or the closest to its middle.
pub fn forRect(rect: geometry.Rect) ?Screen {
    var buffer: [monitor_id.MAX_COUNT]Screen = undefined;
    return mostCovered(list(&buffer), rect);
}

fn nearest(screens: []const Screen, point: geometry.Point) ?Screen {
    var best: ?Screen = null;
    var best_distance: i64 = std.math.maxInt(i64);
    for (screens) |screen| {
        const x: i64 = point.x - std.math.clamp(point.x, screen.rect.left, screen.rect.right - 1);
        const y: i64 = point.y - std.math.clamp(point.y, screen.rect.top, screen.rect.bottom - 1);
        const distance = x * x + y * y;
        if (distance >= best_distance) continue;
        best = screen;
        best_distance = distance;
    }
    return best;
}

fn mostCovered(screens: []const Screen, rect: geometry.Rect) ?Screen {
    var best: ?Screen = null;
    var best_area: i64 = 0;
    for (screens) |screen| {
        if (!screen.rect.overlaps(rect)) continue;
        const shown = rect.clampTo(screen.rect);
        const area = @as(i64, shown.width()) * shown.height();
        if (area <= best_area) continue;
        best = screen;
        best_area = area;
    }
    return best orelse nearest(screens, rect.center());
}

const testing = std.testing;

fn testScreen(id: u32, left: i32, top: i32) Screen {
    const rect: geometry.Rect = .fromSized(.{ .left = left, .top = top, .width = 1000, .height = 800 });
    return .{ .id = id, .rect = rect, .work = rect };
}

test "a point off every screen belongs to the closest" {
    const screens = [_]Screen{ testScreen(1, 0, 0), testScreen(2, 1000, 0) };
    try testing.expectEqual(2, nearest(&screens, .{ .x = 1000, .y = 10 }).?.id);
    try testing.expectEqual(1, nearest(&screens, .{ .x = -500, .y = 10 }).?.id);
    try testing.expectEqual(null, nearest(&.{}, .{ .x = 0, .y = 0 }));
}

test "a rect belongs to the screen showing most of it" {
    const screens = [_]Screen{ testScreen(1, 0, 0), testScreen(2, 1000, 0) };
    try testing.expectEqual(1, mostCovered(&screens, .fromSized(.{ .left = 800, .top = 0, .width = 300, .height = 100 })).?.id);
    try testing.expectEqual(2, mostCovered(&screens, .fromSized(.{ .left = 950, .top = 0, .width = 300, .height = 100 })).?.id);
    try testing.expectEqual(2, mostCovered(&screens, .fromSized(.{ .left = 2500, .top = 0, .width = 300, .height = 100 })).?.id);
}
