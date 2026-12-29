//! Where the pins over the clients' systems go, in the gaps between the other systems wherever there's room; no I/O.
const std = @import("std");
const geometry = @import("../../util/geometry.zig");
const marks = @import("marks.zig");

const Point = geometry.Point;
const Rect = geometry.Rect;

/// Of the head of a pin over one client, the largest first.
const PLAIN_RADII = [_]f32{ 5.5, 4.75, 4 };
/// Of one with a count in it, which needs the room.
const COUNT_RADII = [_]f32{ 6.5, 5.75, 5 };
const LONG_COUNT_RADII = [_]f32{ 8, 7.5, 7 };
/// The first count with two digits.
const LONG_COUNT = 10;
/// From a pin's point to the middle of its head, by its radius.
const LENGTHS = [_]f32{ 1.75, 1.45, 1.2 };
/// The least of that past the radius, so there's always a point to see.
const LEAST_POINT = 1;
/// How far a pin may lean each way, in steps of LEAN_DEGREES; past level, so it can keep off a name right above its system.
const LEAN_STEPS = 10;
const LEAN_DEGREES = 15;
/// Kept free between a pin and what it stays off, for its dark edge.
const CLEARANCE = 1.5;
const COVERED_PIN_COST = 150;
/// A pin over a marker's middle.
const HIDDEN_MARKER_COST = 215;
/// A pin over a marker's edge.
const CLIPPED_MARKER_COST = 115;
/// A pin within CLEARANCE of a marker.
const CROWDED_MARKER_COST = 15;
const COVERED_LABEL_COST = 20;
const SMALLER_COST = 3;
const SHORTER_COST = 1;
const LEAN_STEP_COST = 1;
/// More than fit around one pin, however small the map; any past it are ones the pin can't help covering.
const MAX_NEARBY = 64;
/// How far outside its edge a pin still takes the pointer.
const HIT_MARGIN = 1.5;

const Vector = @Vector(2, f32);

/// A system, or in New Eden a region, with clients in it.
pub const Place = struct {
    /// The client its ring takes its colour from: the active one if it's there, else the first; borrows as Mark does.
    mark: marks.Mark,
    client_count: usize,
    /// The middle of the marker the pin points at.
    x: i32,
    y: i32,
    /// From there to the pin's point, clear of the rings round the marker.
    reach: i32,
};

/// A system's or region's dot.
pub const Marker = struct { x: i32, y: i32, radius: f32 };

/// What a pin keeps off.
pub const Surroundings = struct {
    /// Borrowed for the call.
    markers: []const Marker = &.{},
    /// Borrowed for the call.
    labels: []const Rect = &.{},
};

pub const Pin = struct {
    place: Place,
    /// Not rounded to pixels, which could put it inside the head.
    tip: Vector,
    /// The head's middle.
    head: Vector,
    radius: f32,

    pub fn headPoint(self: *const Pin) Point {
        return .{ .x = @intFromFloat(@round(self.head[0])), .y = @intFromFloat(@round(self.head[1])) };
    }

    /// Negative inside it.
    fn distanceTo(self: *const Pin, point: Vector) f32 {
        return geometry.distanceToTeardrop(point, self.head, self.radius, self.tip);
    }

    fn coversLabel(self: *const Pin, label: Rect) bool {
        const top_left = vector(label.topLeft());
        const bottom_right = vector(.{ .x = label.right, .y = label.bottom });
        for ([_]Vector{ self.head, self.tip }) |end| {
            if (self.distanceTo(std.math.clamp(end, top_left, bottom_right)) < CLEARANCE) return true;
        }
        return false;
    }
};

/// Rebuilt each render, one for each system or region with a client in it.
pub const Pins = struct {
    items: [marks.MAX_MARKS]Pin = undefined,
    count: usize = 0,

    /// Each where it hides least, upright and full size if it can be.
    pub fn init(places: []const Place, surroundings: Surroundings) Pins {
        var pins: Pins = .{};
        for (places) |place| {
            pins.items[pins.count] = pins.bestPin(place, surroundings);
            pins.count += 1;
        }
        return pins;
    }

    pub fn slice(self: *const Pins) []const Pin {
        return self.items[0..self.count];
    }

    pub fn coversLabel(self: *const Pins, label: Rect) bool {
        for (self.slice()) |*pin| {
            if (pin.coversLabel(label)) return true;
        }
        return false;
    }

    /// The nearest under the cursor.
    pub fn pinAt(self: *const Pins, x: i32, y: i32) ?*const Pin {
        var nearest: ?*const Pin = null;
        var nearest_distance: f32 = HIT_MARGIN;
        for (self.slice()) |*pin| {
            const distance = pin.distanceTo(vector(.{ .x = x, .y = y }));
            if (distance > nearest_distance) continue;
            nearest_distance = distance;
            nearest = pin;
        }
        return nearest;
    }

    fn bestPin(self: *const Pins, place: Place, surroundings: Surroundings) Pin {
        const radii: []const f32 = if (place.client_count == 1) &PLAIN_RADII else if (place.client_count < LONG_COUNT) &COUNT_RADII else &LONG_COUNT_RADII;
        const longest = @as(f32, @floatFromInt(place.reach)) + radii[0] * (LENGTHS[0] + 1) + CLEARANCE;
        var marker_buffer: [MAX_NEARBY]Marker = undefined;
        const nearby_markers = nearbyMarkers(place, longest, surroundings.markers, &marker_buffer);
        var label_buffer: [MAX_NEARBY]Rect = undefined;
        const nearby_labels = nearbyLabels(place, longest, surroundings.labels, &label_buffer);

        var best: Pin = undefined;
        var lowest_cost: u32 = std.math.maxInt(u32);
        for (radii, 0..) |radius, radius_index| {
            for (LENGTHS, 0..) |length, length_index| {
                const shape_cost: u32 = @intCast(radius_index * SMALLER_COST + length_index * SHORTER_COST);
                var step: i32 = -LEAN_STEPS;
                while (step <= LEAN_STEPS) : (step += 1) {
                    const pin = leaningPin(place, radius, radius * length, @floatFromInt(step * LEAN_DEGREES));
                    const cost = shape_cost + @abs(step) * LEAN_STEP_COST + self.coveringCost(&pin, nearby_markers, nearby_labels);
                    if (cost >= lowest_cost) continue;
                    lowest_cost = cost;
                    best = pin;
                }
            }
        }
        return best;
    }

    fn coveringCost(self: *const Pins, pin: *const Pin, nearby_markers: []const Marker, nearby_labels: []const Rect) u32 {
        var cost: u32 = 0;
        for (nearby_markers) |marker| {
            cost += markerCost(pin.distanceTo(vector(.{ .x = marker.x, .y = marker.y })), marker.radius);
        }
        for (nearby_labels) |label| {
            if (pin.coversLabel(label)) cost += COVERED_LABEL_COST;
        }
        for (self.slice()) |*other| {
            if (pin.distanceTo(other.head) < other.radius + CLEARANCE) cost += COVERED_PIN_COST;
        }
        return cost;
    }
};

/// `distance` is from the pin's edge to the marker's middle.
fn markerCost(distance: f32, marker_radius: f32) u32 {
    if (distance < 0) return HIDDEN_MARKER_COST;
    if (distance < marker_radius) return CLIPPED_MARKER_COST;
    return if (distance < marker_radius + CLEARANCE) CROWDED_MARKER_COST else 0;
}

/// Without `place`'s own.
fn nearbyMarkers(place: Place, reach: f32, all: []const Marker, buffer: *[MAX_NEARBY]Marker) []const Marker {
    var count: usize = 0;
    for (all) |marker| {
        if (marker.x == place.x and marker.y == place.y) continue;
        const offset = vector(.{ .x = marker.x, .y = marker.y }) - vector(.{ .x = place.x, .y = place.y });
        if (@reduce(.Max, @abs(offset)) > reach + marker.radius) continue;
        if (count == buffer.len) break;
        buffer[count] = marker;
        count += 1;
    }
    return buffer[0..count];
}

fn nearbyLabels(place: Place, reach: f32, all: []const Rect, buffer: *[MAX_NEARBY]Rect) []const Rect {
    const margin: i32 = @intFromFloat(@ceil(reach));
    const around: Rect = .fromSized(.{ .left = place.x - margin, .top = place.y - margin, .width = 2 * margin, .height = 2 * margin });
    var count: usize = 0;
    for (all) |label| {
        if (!label.overlaps(around)) continue;
        if (count == buffer.len) break;
        buffer[count] = label;
        count += 1;
    }
    return buffer[0..count];
}

fn leaningPin(place: Place, radius: f32, length: f32, lean_degrees: f32) Pin {
    const lean = std.math.degreesToRadians(lean_degrees);
    const up: Vector = .{ @sin(lean), -@cos(lean) };
    const reach: f32 = @floatFromInt(place.reach);
    const middle = vector(.{ .x = place.x, .y = place.y });
    return .{
        .place = place,
        .tip = middle + up * @as(Vector, @splat(reach)),
        .head = middle + up * @as(Vector, @splat(reach + @max(length, radius + LEAST_POINT))),
        .radius = radius,
    };
}

fn vector(point: Point) Vector {
    return .{ @floatFromInt(point.x), @floatFromInt(point.y) };
}

const testing = std.testing;
const universe = @import("../../map/universe.zig");

fn testPlace(system_name: []const u8, x: i32, y: i32) Place {
    return .{
        .mark = .{
            .system = universe.findSystem(system_name).?,
            .source_window = .fromInt(0x1000),
            .character_name = "Alpha",
            .label = "Alpha",
            .color = 0,
            .is_active = false,
        },
        .client_count = 1,
        .x = x,
        .y = y,
        .reach = 5,
    };
}

/// Systems `spacing` apart around one at 200, 150.
fn testGrid(comptime spacing: i32) [25]Marker {
    var grid: [25]Marker = undefined;
    for (&grid, 0..) |*marker, index| {
        const column: i32 = @intCast(index % 5);
        const row: i32 = @intCast(index / 5);
        marker.* = .{ .x = 200 + (column - 2) * spacing, .y = 150 + (row - 2) * spacing, .radius = 3.5 };
    }
    return grid;
}

fn coveredCount(pin: *const Pin, markers: []const Marker) usize {
    var count: usize = 0;
    for (markers) |marker| {
        if (pin.distanceTo(vector(.{ .x = marker.x, .y = marker.y })) < marker.radius) count += 1;
    }
    return count;
}

test "a pin with room to itself is upright and full size" {
    const pins: Pins = .init(&.{testPlace("Jita", 200, 150)}, .{});
    const pin = pins.slice()[0];
    try testing.expectEqual(PLAIN_RADII[0], pin.radius);
    try testing.expectEqual(200, pin.head[0]);
    try testing.expectEqual(150 - 5, pin.tip[1]);
}

test "a pin among systems 14 pixels apart covers none of them, with a count too" {
    const grid = testGrid(14);
    for ([_]usize{ 1, 3 }) |client_count| {
        var place = testPlace("Jita", 200, 150);
        place.client_count = client_count;
        const pins: Pins = .init(&.{place}, .{ .markers = &grid });
        try testing.expectEqual(0, coveredCount(&pins.slice()[0], &grid));
    }
}

test "every pin has a point outside its head, however short it is" {
    for (PLAIN_RADII ++ COUNT_RADII ++ LONG_COUNT_RADII) |radius| {
        for (LENGTHS) |length| {
            var step: i32 = -LEAN_STEPS;
            while (step <= LEAN_STEPS) : (step += 1) {
                const pin = leaningPin(testPlace("Jita", 200, 150), radius, radius * length, @floatFromInt(step * LEAN_DEGREES));
                const spine = pin.tip - pin.head;
                try testing.expect(@sqrt(@reduce(.Add, spine * spine)) > radius);
            }
        }
    }
}

test "a pin leans off a system above it before it shrinks" {
    const above: Marker = .{ .x = 200, .y = 134, .radius = 3.5 };
    const pins: Pins = .init(&.{testPlace("Jita", 200, 150)}, .{ .markers = &.{above} });
    const pin = pins.slice()[0];
    try testing.expectEqual(0, coveredCount(&pin, &.{above}));
    try testing.expect(pin.head[0] != 200);
    try testing.expectEqual(PLAIN_RADII[0], pin.radius);
}

test "a pin leans off a name, but would rather cover it than a system" {
    const name: Rect = .{ .left = 180, .top = 128, .right = 220, .bottom = 140 };
    const leaning: Pins = .init(&.{testPlace("Jita", 200, 150)}, .{ .labels = &.{name} });
    try testing.expect(!leaning.coversLabel(name));

    const all_around: Rect = .{ .left = 100, .top = 100, .right = 300, .bottom = 200 };
    const grid = testGrid(16);
    const pins: Pins = .init(&.{testPlace("Jita", 200, 150)}, .{ .markers = &grid, .labels = &.{all_around} });
    try testing.expectEqual(0, coveredCount(&pins.slice()[0], &grid));
}

test "a pin keeps off its own system's name, above or beside it" {
    const names = [_]Rect{
        .{ .left = 178, .top = 130, .right = 222, .bottom = 145 },
        .{ .left = 207, .top = 142, .right = 251, .bottom = 157 },
    };
    for (names) |name| {
        const pins: Pins = .init(&.{testPlace("Jita", 200, 150)}, .{ .labels = &.{name} });
        try testing.expect(!pins.coversLabel(name));
        try testing.expectEqual(PLAIN_RADII[0], pins.slice()[0].radius);
    }
}

test "pins on neighbouring systems keep off each other" {
    const pins: Pins = .init(&.{ testPlace("Jita", 200, 150), testPlace("Perimeter", 192, 150) }, .{});
    const shown = pins.slice();
    try testing.expect(shown[0].distanceTo(shown[1].head) >= shown[1].radius);
}

test "the pointer finds a pin by its head and point, and the nearer of two" {
    const pins: Pins = .init(&.{ testPlace("Jita", 200, 150), testPlace("Perimeter", 192, 150) }, .{});
    for (pins.slice()) |*pin| {
        const head = pin.headPoint();
        try testing.expectEqual(pin, pins.pinAt(head.x, head.y).?);
    }
    try testing.expectEqual(null, pins.pinAt(20, 20));
}
