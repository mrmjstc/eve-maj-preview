//! Where Range View puts the systems a jump drive reaches: as far from the middle as they truly are, the way they lie seen from above; no I/O.
const std = @import("std");
const jump_range = @import("jump_range.zig");
const universe = @import("universe.zig");

const MapPoint = universe.MapPoint;
const Reach = jump_range.Reach;
const SystemIndex = universe.SystemIndex;

/// Map units in a light year, fine enough that rounding to one never shows.
pub const UNITS_PER_LIGHT_YEAR = 1000;
/// Past the 465 a jump freighter reaches from W-KXEX, the most from any system.
pub const MAX_SYSTEMS = 512;
/// The longest range's rings; a test holds every ship to it.
pub const MAX_RINGS = 5;

/// Light years between one ring and the next, short of the range's own.
const RING_SPACING: f32 = 2;
/// The room each system gets while few show, as a share of the range.
const WIDEST_GAP: f32 = 0.09;
/// That room once many show, as a share of the range over the square root of their number.
const CROWDED_GAP: f32 = 0.9;
/// Turning systems apart stops sooner, once each has its room.
const SPREAD_ROUNDS = 60;
/// Room this near to enough counts, as closing the last of it takes many rounds.
const ENOUGH_ROOM: f32 = 0.98;

pub const Place = struct {
    system: SystemIndex,
    /// From the origin at 0,0; grows rightwards and down the screen, as CCP's flattened map does.
    point: MapPoint,
};

/// A system as the origin sees it.
const Bearing = struct {
    system: SystemIndex,
    /// In light years.
    distance: f32,
    /// In radians, clockwise from the right of the screen.
    angle: f32,

    fn init(origin: SystemIndex, system: SystemIndex) Bearing {
        const from = universe.systemPosition(origin);
        const to = universe.systemPosition(system);
        // CCP's flattened map looks down on New Eden with z up the screen.
        return .{ .system = system, .distance = jump_range.distanceLightYears(origin, system), .angle = std.math.atan2(from.z - to.z, to.x - from.x) };
    }

    fn isNearer(_: void, first: Bearing, second: Bearing) bool {
        return first.distance < second.distance;
    }

    fn point(self: Bearing) MapPoint {
        const reach = self.distance * UNITS_PER_LIGHT_YEAR;
        return .{ .x = @intFromFloat(@round(reach * @cos(self.angle))), .y = @intFromFloat(@round(reach * @sin(self.angle))) };
    }
};

/// The origin first, then what `reach` includes, nearest first; `buffer` holds what's returned.
pub fn place(reach: *const Reach, buffer: *[MAX_SYSTEMS + 1]Place) []const Place {
    var bearings: [MAX_SYSTEMS]Bearing = undefined;
    var count: usize = 0;
    var systems = reach.systems.iterator(.{});
    while (systems.next()) |index| {
        if (count == MAX_SYSTEMS) break;
        bearings[count] = .init(reach.origin, .fromInt(index));
        count += 1;
    }
    std.mem.sort(Bearing, bearings[0..count], {}, Bearing.isNearer);
    spread(bearings[0..count], jump_range.rangeLightYears(reach.ship));

    buffer[0] = .{ .system = reach.origin, .point = .{ .x = 0, .y = 0 } };
    for (bearings[0..count], buffer[1 .. count + 1]) |bearing, *placed| placed.* = .{ .system = bearing.system, .point = bearing.point() };
    return buffer[0 .. count + 1];
}

/// In light years, the ring at `index` counting out from the origin, the last at the range itself; null past that.
pub fn ringDistance(ship: jump_range.Ship, index: usize) ?f32 {
    const range = jump_range.rangeLightYears(ship);
    const inside = RING_SPACING * @as(f32, @floatFromInt(index));
    return if (inside < range) @min(inside + RING_SPACING, range) else null;
}

/// Turns crowded systems apart around the origin, never nearer or further, as the view tells how far out each is; `bearings` are nearest first.
fn spread(bearings: []Bearing, range: f32) void {
    const gap = range * @min(WIDEST_GAP, CROWDED_GAP / @sqrt(@as(f32, @floatFromInt(@max(1, bearings.len)))));
    for (0..SPREAD_ROUNDS) |_| {
        var is_crowded = false;
        for (bearings, 1..) |*nearer, next| {
            for (bearings[next..]) |*further| {
                const step_out = further.distance - nearer.distance;
                if (step_out >= gap) break;
                const middle_distance = (nearer.distance + further.distance) / 2;
                // Two this near the origin can be at most opposite each other.
                const wanted = @min(std.math.pi, @sqrt(gap * gap - step_out * step_out) / middle_distance);
                const turn = turnBetween(nearer.angle, further.angle);
                if (@abs(turn) >= wanted * ENOUGH_ROOM) continue;
                is_crowded = true;
                const push = (wanted - @abs(turn)) / 2;
                const direction: f32 = if (turn < 0) -1 else 1;
                nearer.angle -= direction * push;
                further.angle += direction * push;
            }
        }
        if (!is_crowded) return;
    }
}

/// The shorter way round from one angle to another, negative anticlockwise.
fn turnBetween(from: f32, to: f32) f32 {
    return @mod(to - from + std.math.pi, 2 * std.math.pi) - std.math.pi;
}

const testing = std.testing;

fn reachFrom(name: []const u8, ship: jump_range.Ship) !Reach {
    return .measure(universe.findSystem(name) orelse return error.TestExpectedSystem, ship);
}

fn distanceOut(point: MapPoint) f32 {
    const x: f32 = @floatFromInt(point.x);
    const y: f32 = @floatFromInt(point.y);
    return @sqrt(x * x + y * y) / UNITS_PER_LIGHT_YEAR;
}

fn placeOf(places: []const Place, name: []const u8) !MapPoint {
    const system = universe.findSystem(name) orelse return error.TestExpectedSystem;
    for (places) |placed| {
        if (placed.system == system) return placed.point;
    }
    return error.TestExpectedPlace;
}

test "every system in reach sits as far from the middle as it truly is, however crowded" {
    for ([_][]const u8{ "1DQ1-A", "Amamake", "W-KXEX" }) |name| {
        const reach = try reachFrom(name, .jump_freighter);
        var buffer: [MAX_SYSTEMS + 1]Place = undefined;
        const places = place(&reach, &buffer);
        try testing.expectEqual(reach.count + 1, places.len);
        try testing.expectEqual(reach.origin, places[0].system);
        for (places[1..]) |placed| {
            try testing.expect(reach.includes(placed.system));
            try testing.expectApproxEqAbs(jump_range.distanceLightYears(reach.origin, placed.system), distanceOut(placed.point), 0.002);
        }
    }
}

test "systems lie the way they do on CCP's map" {
    const reach = try reachFrom("M-OEE8", .jump_freighter);
    var buffer: [MAX_SYSTEMS + 1]Place = undefined;
    const places = place(&reach, &buffer);
    // The Citadel is south of Tribute, and Vale of the Silent east of it.
    try testing.expect((try placeOf(places, "Kedama")).y > 0);
    try testing.expect((try placeOf(places, "V-NL3K")).x > 0);
    try testing.expect((try placeOf(places, "E-7U8U")).y < 0);
}

test "systems that crowd each other are turned apart, and the rest stay put" {
    var bearings = [_]Bearing{
        .{ .system = .fromInt(0), .distance = 4, .angle = 1 },
        .{ .system = .fromInt(1), .distance = 4, .angle = 1 },
        .{ .system = .fromInt(2), .distance = 5, .angle = -2 },
    };
    spread(&bearings, 6);
    try testing.expect(@abs(turnBetween(bearings[0].angle, bearings[1].angle)) * 4 >= 6 * WIDEST_GAP * ENOUGH_ROOM);
    try testing.expectApproxEqAbs(@as(f32, 1), (bearings[0].angle + bearings[1].angle) / 2, 0.001);
    try testing.expectEqual(-2, bearings[2].angle);
}

test "turning apart takes the shorter way across the angles' seam" {
    try testing.expectApproxEqAbs(@as(f32, 0.2), turnBetween(std.math.pi - 0.1, -std.math.pi + 0.1), 0.001);
    try testing.expectApproxEqAbs(@as(f32, -0.2), turnBetween(-std.math.pi + 0.1, std.math.pi - 0.1), 0.001);
}

test "rings step out to end at the ship's range, and fit their array" {
    try testing.expectEqual(2, ringDistance(.command_carrier, 0).?);
    try testing.expectEqual(6, ringDistance(.command_carrier, 2).?);
    try testing.expectEqual(7.5, ringDistance(.command_carrier, 3).?);
    try testing.expectEqual(null, ringDistance(.command_carrier, 4));
    try testing.expectEqual(6, ringDistance(.titan, 2).?);
    try testing.expectEqual(null, ringDistance(.titan, 3));
    for (jump_range.SHIPS) |ship| try testing.expectEqual(null, ringDistance(ship, MAX_RINGS));
}
