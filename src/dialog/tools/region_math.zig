//! Snapping, dragging, hit-testing and layout math for the region-select overlay; no I/O.
const std = @import("std");
const geometry = @import("../../util/geometry.zig");

const Point = geometry.Point;
const Rect = geometry.Rect;

pub const SNAP_DISTANCE_PX: i32 = 8;
/// How near an edge a press takes hold of it.
const HANDLE_HIT_PX = 6;

pub const Axis = enum { x, y };

/// What a press on the region takes hold of.
pub const Handle = enum { none, move, left, right, top, bottom, top_left, top_right, bottom_left, bottom_right };

pub const Button = enum { save, cancel };

pub const Field = enum { width, height };

/// The size fields sit in a row above Save and Cancel, each the width of the button below it.
pub const Controls = struct {
    fields: std.EnumArray(Field, Rect),
    buttons: std.EnumArray(Button, Rect),
};

/// In screen pixels.
pub const ControlMetrics = struct {
    /// Each button's, and the field's above it.
    width: i32,
    height: i32,
    /// Between the two columns, and the two rows.
    gap: i32,
    /// Between the controls and the region.
    margin: i32,
};

/// What a drag of a handle is held to.
pub const DragLimits = struct {
    /// Borrowed for the call: the regions whose edges it snaps to.
    others: []const Rect,
    bounds: Rect,
    min_length: i32,
    /// Smaller than a pixel of a shrunken picture, SNAP_DISTANCE_PX wouldn't be felt there.
    snap_distance: i32 = SNAP_DISTANCE_PX,
};

/// `value` moved onto the nearest edge within `distance`, else unchanged.
pub fn snapEdge(value: i32, axis: Axis, others: []const Rect, bounds: Rect, distance: i32) i32 {
    return nearestEdge(value, axis, others, bounds, distance) orelse value;
}

/// The shift that lands the nearer end of `low`..`high` on an edge within `distance`, else 0.
pub fn snapSpanOffset(low: i32, high: i32, axis: Axis, others: []const Rect, bounds: Rect, distance: i32) i32 {
    const low_shift = if (nearestEdge(low, axis, others, bounds, distance)) |edge| edge - low else null;
    const high_shift = if (nearestEdge(high, axis, others, bounds, distance)) |edge| edge - high else null;
    const low_value = low_shift orelse return high_shift orelse 0;
    const high_value = high_shift orelse return low_value;
    return if (@abs(low_value) <= @abs(high_value)) low_value else high_value;
}

/// `rect` resized to `length` along `axis`, keeping its left or top edge unless that would run it past `bounds`; never under `min_length`.
pub fn withLength(rect: Rect, axis: Axis, length: i32, bounds: Rect, min_length: i32) Rect {
    var resized = rect;
    switch (axis) {
        .x => {
            const span = resizedSpan(resized.left, length, bounds.left, bounds.right, min_length);
            resized.left = span[0];
            resized.right = span[1];
        },
        .y => {
            const span = resizedSpan(resized.top, length, bounds.top, bounds.bottom, min_length);
            resized.top = span[0];
            resized.bottom = span[1];
        },
    }
    return resized;
}

/// The part of `rect` at `point`; `none` well outside it, and `move` inside it away from its edges.
pub fn handleAt(rect: Rect, point: Point) Handle {
    if (point.x < rect.left - HANDLE_HIT_PX or point.x > rect.right + HANDLE_HIT_PX or point.y < rect.top - HANDLE_HIT_PX or point.y > rect.bottom + HANDLE_HIT_PX) return .none;

    const distance_left = @abs(point.x - rect.left);
    const distance_right = @abs(point.x - rect.right);
    const distance_top = @abs(point.y - rect.top);
    const distance_bottom = @abs(point.y - rect.bottom);
    const is_near_left = distance_left <= HANDLE_HIT_PX and distance_left <= distance_right;
    const is_near_right = distance_right <= HANDLE_HIT_PX and distance_right < distance_left;
    const is_near_top = distance_top <= HANDLE_HIT_PX and distance_top <= distance_bottom;
    const is_near_bottom = distance_bottom <= HANDLE_HIT_PX and distance_bottom < distance_top;

    if (is_near_top and is_near_left) return .top_left;
    if (is_near_top and is_near_right) return .top_right;
    if (is_near_bottom and is_near_left) return .bottom_left;
    if (is_near_bottom and is_near_right) return .bottom_right;
    if (is_near_left) return .left;
    if (is_near_right) return .right;
    if (is_near_top) return .top;
    if (is_near_bottom) return .bottom;
    return .move;
}

/// `rect`, as it was when the drag began, with `handle` dragged by `delta`.
pub fn dragged(rect: Rect, handle: Handle, delta: Point, limits: DragLimits) Rect {
    const bounds = limits.bounds;
    var result = rect;
    if (handle == .move) {
        var left = rect.left + delta.x;
        var top = rect.top + delta.y;
        left += snapSpanOffset(left, left + rect.width(), .x, limits.others, bounds, limits.snap_distance);
        top += snapSpanOffset(top, top + rect.height(), .y, limits.others, bounds, limits.snap_distance);
        return .fromSized(.{
            .left = std.math.clamp(left, bounds.left, bounds.right - rect.width()),
            .top = std.math.clamp(top, bounds.top, bounds.bottom - rect.height()),
            .width = rect.width(),
            .height = rect.height(),
        });
    }
    const moves_left = handle == .left or handle == .top_left or handle == .bottom_left;
    const moves_right = handle == .right or handle == .top_right or handle == .bottom_right;
    const moves_top = handle == .top or handle == .top_left or handle == .top_right;
    const moves_bottom = handle == .bottom or handle == .bottom_left or handle == .bottom_right;
    if (moves_left) result.left = std.math.clamp(snapEdge(rect.left + delta.x, .x, limits.others, bounds, limits.snap_distance), bounds.left, rect.right - limits.min_length);
    if (moves_right) result.right = std.math.clamp(snapEdge(rect.right + delta.x, .x, limits.others, bounds, limits.snap_distance), rect.left + limits.min_length, bounds.right);
    if (moves_top) result.top = std.math.clamp(snapEdge(rect.top + delta.y, .y, limits.others, bounds, limits.snap_distance), bounds.top, rect.bottom - limits.min_length);
    if (moves_bottom) result.bottom = std.math.clamp(snapEdge(rect.bottom + delta.y, .y, limits.others, bounds, limits.snap_distance), rect.top + limits.min_length, bounds.bottom);
    return result;
}

/// Right-aligned under `region`; above it, or inside its bottom edge, when there's no room below.
pub fn controlRects(region: Rect, bounds: Rect, metrics: ControlMetrics) Controls {
    const width = metrics.width;
    const height = metrics.height;
    const group_width = width * 2 + metrics.gap;
    const group_height = height * 2 + metrics.gap;

    const x = @max(bounds.left + metrics.margin, @min(region.right - metrics.margin - group_width, bounds.right - metrics.margin - group_width));
    var y = region.bottom + metrics.margin;
    if (y + group_height > bounds.bottom) y = region.top - metrics.margin - group_height;
    if (y < bounds.top) y = @max(bounds.top, region.bottom - metrics.margin - group_height);
    const second_x = x + width + metrics.gap;
    const button_y = y + height + metrics.gap;

    return .{
        .fields = .init(.{
            .width = .fromSized(.{ .left = x, .top = y, .width = width, .height = height }),
            .height = .fromSized(.{ .left = second_x, .top = y, .width = width, .height = height }),
        }),
        .buttons = .init(.{
            .save = .fromSized(.{ .left = x, .top = button_y, .width = width, .height = height }),
            .cancel = .fromSized(.{ .left = second_x, .top = button_y, .width = width, .height = height }),
        }),
    };
}

/// The edge of `others` or `bounds` along `axis` nearest `value`, if one is within `distance`.
fn nearestEdge(value: i32, axis: Axis, others: []const Rect, bounds: Rect, distance: i32) ?i32 {
    var best: ?i32 = null;
    var best_gap = distance;
    considerRect(value, axis, bounds, &best, &best_gap);
    for (others) |other| considerRect(value, axis, other, &best, &best_gap);
    return best;
}

fn considerRect(value: i32, axis: Axis, rect: Rect, best: *?i32, best_gap: *i32) void {
    const edges = switch (axis) {
        .x => [2]i32{ rect.left, rect.right },
        .y => [2]i32{ rect.top, rect.bottom },
    };
    for (edges) |edge| {
        const gap: i32 = @intCast(@abs(edge - value));
        if (gap > best_gap.* or (gap == best_gap.* and best.* != null)) continue;
        best.* = edge;
        best_gap.* = gap;
    }
}

fn resizedSpan(start: i32, length: i32, low: i32, high: i32, min_length: i32) [2]i32 {
    const clamped = @min(@max(length, min_length), high - low);
    const new_start = @max(low, @min(start, high - clamped));
    return .{ new_start, new_start + clamped };
}

const testing = std.testing;

const MONITOR: Rect = .{ .left = 0, .top = 0, .right = 1920, .bottom = 1080 };
const REGION: Rect = .{ .left = 100, .top = 100, .right = 500, .bottom = 400 };
const LIMITS: DragLimits = .{ .others = &.{}, .bounds = MONITOR, .min_length = 10 };
const METRICS: ControlMetrics = .{ .width = 80, .height = 30, .gap = 8, .margin = 8 };

test "an edge within the snap distance of another region's edge snaps onto it" {
    const others = [_]Rect{.{ .left = 100, .top = 100, .right = 500, .bottom = 400 }};
    try testing.expectEqual(500, snapEdge(505, .x, &others, MONITOR, SNAP_DISTANCE_PX));
    try testing.expectEqual(400, snapEdge(394, .y, &others, MONITOR, SNAP_DISTANCE_PX));
}

test "an edge past the snap distance stays where it is" {
    const others = [_]Rect{.{ .left = 100, .top = 100, .right = 500, .bottom = 400 }};
    try testing.expectEqual(520, snapEdge(520, .x, &others, MONITOR, SNAP_DISTANCE_PX));
}

test "the monitor's own edges are snap targets" {
    try testing.expectEqual(1920, snapEdge(1914, .x, &.{}, MONITOR, SNAP_DISTANCE_PX));
    try testing.expectEqual(0, snapEdge(3, .y, &.{}, MONITOR, SNAP_DISTANCE_PX));
}

test "the nearer of two candidate edges wins" {
    const others = [_]Rect{
        .{ .left = 200, .top = 0, .right = 300, .bottom = 100 },
        .{ .left = 306, .top = 0, .right = 400, .bottom = 100 },
    };
    try testing.expectEqual(306, snapEdge(304, .x, &others, MONITOR, SNAP_DISTANCE_PX));
}

test "a moved span snaps by whichever end is nearer an edge" {
    const others = [_]Rect{.{ .left = 600, .top = 0, .right = 900, .bottom = 100 }};
    // Right end 597 is 3 from 600; left end 297 has nothing near.
    try testing.expectEqual(3, snapSpanOffset(297, 597, .x, &others, MONITOR, SNAP_DISTANCE_PX));
    try testing.expectEqual(0, snapSpanOffset(250, 550, .x, &others, MONITOR, SNAP_DISTANCE_PX));
}

test "a span already on an edge doesn't shift to snap its other end" {
    const others = [_]Rect{.{ .left = 600, .top = 0, .right = 900, .bottom = 100 }};
    try testing.expectEqual(0, snapSpanOffset(600, 895, .x, &others, MONITOR, SNAP_DISTANCE_PX));
}

test "a typed width keeps the left edge when it fits" {
    const rect: Rect = .{ .left = 100, .top = 100, .right = 300, .bottom = 300 };
    const resized = withLength(rect, .x, 500, MONITOR, 10);
    try testing.expectEqual(Rect{ .left = 100, .top = 100, .right = 600, .bottom = 300 }, resized);
}

test "a typed height too tall for the space below moves the top up" {
    const rect: Rect = .{ .left = 0, .top = 900, .right = 100, .bottom = 1000 };
    const resized = withLength(rect, .y, 400, MONITOR, 10);
    try testing.expectEqual(Rect{ .left = 0, .top = 680, .right = 100, .bottom = 1080 }, resized);
}

test "a typed length is held between the minimum and the monitor" {
    const rect: Rect = .{ .left = 100, .top = 100, .right = 300, .bottom = 300 };
    try testing.expectEqual(10, withLength(rect, .x, 2, MONITOR, 10).width());
    try testing.expectEqual(Rect{ .left = 0, .top = 100, .right = 1920, .bottom = 300 }, withLength(rect, .x, 5000, MONITOR, 10));
}

test "a press takes hold of the nearest corner or edge, or the whole region inside it" {
    try testing.expectEqual(.top_left, handleAt(REGION, .{ .x = 97, .y = 104 }));
    try testing.expectEqual(.bottom_right, handleAt(REGION, .{ .x = 506, .y = 394 }));
    try testing.expectEqual(.right, handleAt(REGION, .{ .x = 498, .y = 250 }));
    try testing.expectEqual(.top, handleAt(REGION, .{ .x = 300, .y = 95 }));
    try testing.expectEqual(.move, handleAt(REGION, .{ .x = 300, .y = 250 }));
    try testing.expectEqual(.none, handleAt(REGION, .{ .x = 507, .y = 250 }));
}

test "dragging a corner moves its two edges, and never past the opposite ones" {
    try testing.expectEqual(Rect{ .left = 150, .top = 120, .right = 500, .bottom = 400 }, dragged(REGION, .top_left, .{ .x = 50, .y = 20 }, LIMITS));
    try testing.expectEqual(Rect{ .left = 490, .top = 100, .right = 500, .bottom = 400 }, dragged(REGION, .left, .{ .x = 900, .y = 0 }, LIMITS));
}

test "an edge snaps from as far as the limits say" {
    const limits: DragLimits = .{ .others = &.{}, .bounds = MONITOR, .min_length = 10, .snap_distance = 30 };
    try testing.expectEqual(75, dragged(REGION, .left, .{ .x = -25, .y = 0 }, LIMITS).left);
    try testing.expectEqual(0, dragged(REGION, .left, .{ .x = -75, .y = 0 }, limits).left);
}

test "moving a region keeps its size and stops at the monitor's edge" {
    try testing.expectEqual(Rect{ .left = 1520, .top = 780, .right = 1920, .bottom = 1080 }, dragged(REGION, .move, .{ .x = 5000, .y = 5000 }, LIMITS));
    try testing.expectEqual(Rect{ .left = 0, .top = 150, .right = 400, .bottom = 450 }, dragged(REGION, .move, .{ .x = -95, .y = 50 }, LIMITS));
}

test "the controls sit under the region, above it at the screen's bottom, and inside one that fills the screen" {
    try testing.expectEqual(408, controlRects(REGION, MONITOR, METRICS).fields.get(.width).top);
    const low: Rect = .{ .left = 100, .top = 700, .right = 500, .bottom = 1060 };
    try testing.expectEqual(692, controlRects(low, MONITOR, METRICS).buttons.get(.save).bottom);
    const full = controlRects(MONITOR, MONITOR, METRICS);
    try testing.expectEqual(1072, full.buttons.get(.cancel).bottom);
    try testing.expectEqual(1912, full.buttons.get(.cancel).right);
}
