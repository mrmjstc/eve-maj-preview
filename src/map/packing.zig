//! Where regions shown together sit on a compact map, each keeping the shape CCP draws it in; no I/O.
const std = @import("std");
const universe = @import("universe.zig");

const MapPoint = universe.MapPoint;
const RegionIndex = universe.RegionIndex;

/// The most regions shown at once, as names stop fitting past it.
pub const MAX_REGIONS = 4;
/// The most gates among MAX_REGIONS regions; a test holds the busiest regions to it.
const MAX_GATES = 64;
/// A grid square's side in CCP's map units, about the step its systems sit on.
const CELL_SIZE = 20;
/// Squares kept between regions; a gate inside a region is about three long.
const CLEARANCE = 7;
/// The most rows and columns of a region's grid, with CLEARANCE around it; a test holds every region to it.
const MAX_GRID_CELLS = 96;
/// Width to height of the map the regions are packed for: the Map Panel's default, so resizing the panel never moves regions about.
const ASPECT_RATIO: f32 = 1.4;
/// What a region at right angles to its real direction from another costs, in squares; it keeps north roughly north.
const TURN_COST: f32 = 40;
/// Squares between the places tried first, before every place around the best of them.
const COARSE_STEP = 4;
/// Settling usually stops sooner, once no region moves.
const SETTLE_ROUNDS = 4;

/// A column per bit.
const Row = u128;
comptime {
    std.debug.assert(MAX_GRID_CELLS <= @bitSizeOf(Row));
}
/// Columns and rows of the grid.
const Cell = @Vector(2, i32);
const Vector = @Vector(2, f32);
/// By place in the regions packed.
const Places = [MAX_REGIONS]Cell;
/// By place in the regions packed.
const Slots = std.bit_set.Static(MAX_REGIONS);

/// A box of squares; covers none until something is included.
const Extent = struct {
    /// Its leftmost column and topmost row.
    low: Cell = @splat(std.math.maxInt(i32)),
    /// Its rightmost column and bottom row.
    high: Cell = @splat(std.math.minInt(i32)),

    fn include(self: *Extent, other: Extent) void {
        self.low = @min(self.low, other.low);
        self.high = @max(self.high, other.high);
    }

    fn includeCell(self: *Extent, cell: Cell) void {
        self.include(.{ .low = cell, .high = cell });
    }

    fn moved(self: Extent, shift: Cell) Extent {
        return .{ .low = self.low + shift, .high = self.high + shift };
    }

    fn size(self: Extent) Cell {
        return self.high - self.low;
    }

    fn center(self: Extent) Vector {
        return vectorOf(self.low + self.high) / @as(Vector, @splat(2));
    }
};

/// A region's systems and gates on the grid.
const Shape = struct {
    /// Around its systems, CLEARANCE in from the grid's own corner.
    extent: Extent = .{},
    taken: [MAX_GRID_CELLS]Row = @splat(0),
    /// Every square nearer than CLEARANCE to one in `taken`.
    kept_clear: [MAX_GRID_CELLS]Row = @splat(0),

    fn init(region: RegionIndex) Shape {
        var shape: Shape = .{};
        for (0..universe.SYSTEM_INDEX_COUNT) |index| {
            const info = universe.systemInfo(.fromInt(index));
            if (info.region == region) shape.extent.includeCell(cellOf(info));
        }
        for (0..universe.SYSTEM_INDEX_COUNT) |index| {
            const info = universe.systemInfo(.fromInt(index));
            if (info.region != region) continue;
            // Also takes the square of a system with no gates inside its region.
            shape.takeLine(cellOf(info), cellOf(info));
            var links = universe.neighbours(.fromInt(index));
            while (links.next()) |neighbour| {
                const other = universe.systemInfo(neighbour);
                if (other.region == region) shape.takeLine(cellOf(info), cellOf(other));
            }
        }
        shape.keepClear();
        return shape;
    }

    fn takeLine(self: *Shape, from: Cell, to: Cell) void {
        const step_count = @max(1, @reduce(.Max, @abs(to - from)));
        for (0..step_count + 1) |step| {
            const progress: Vector = @splat(@as(f32, @floatFromInt(step)) / @as(f32, @floatFromInt(step_count)));
            const along: Cell = @intFromFloat(@round(vectorOf(to - from) * progress));
            const place = from + along - self.corner();
            const row_index: usize = @intCast(place[1]);
            self.taken[row_index] |= @as(Row, 1) << @intCast(place[0]);
        }
    }

    fn keepClear(self: *Shape) void {
        var row_step: i32 = 1 - CLEARANCE;
        while (row_step < CLEARANCE) : (row_step += 1) {
            for (self.taken, 0..) |row, taken_index| {
                if (row == 0) continue;
                var widened = row;
                var column_step: u7 = 1;
                while (row_step * row_step + @as(i32, column_step) * column_step < CLEARANCE * CLEARANCE) : (column_step += 1) {
                    widened |= row << column_step | row >> column_step;
                }
                const row_index: usize = @intCast(@as(i32, @intCast(taken_index)) + row_step);
                self.kept_clear[row_index] |= widened;
            }
        }
    }

    /// Of the grid, whose rows start there.
    fn corner(self: *const Shape) Cell {
        return self.extent.low - @as(Cell, @splat(CLEARANCE));
    }

    /// Whether `other`, moved by `shift`, comes nearer than CLEARANCE.
    fn isCrowdedBy(self: *const Shape, other: *const Shape, shift: Cell) bool {
        const apart = other.corner() + shift - self.corner();
        if (@reduce(.Or, @abs(apart) >= @as(@Vector(2, u32), @splat(MAX_GRID_CELLS)))) return false;
        const first_row: usize = @intCast(@max(0, -apart[1]));
        const end_row: usize = @intCast(@min(MAX_GRID_CELLS, MAX_GRID_CELLS - apart[1]));
        for (other.taken[first_row..end_row], first_row..) |row, row_index| {
            const moved = if (apart[0] >= 0) row << @intCast(apart[0]) else row >> @intCast(-apart[0]);
            if (moved & self.kept_clear[@intCast(@as(i32, @intCast(row_index)) + apart[1])] != 0) return true;
        }
        return false;
    }
};

/// Between two of the regions packed.
const Gate = struct {
    first_slot: usize,
    second_slot: usize,
    /// From its first system to its second, before either region moves.
    apart: Vector,
};

const Packer = struct {
    region_count: usize,
    /// By place in the regions packed, like every slot here.
    shapes: [MAX_REGIONS]Shape = undefined,
    gates: [MAX_GATES]Gate = undefined,
    gate_count: usize = 0,

    fn init(regions: []const RegionIndex) Packer {
        var packer: Packer = .{ .region_count = regions.len };
        for (regions, packer.shapes[0..regions.len]) |region, *shape| shape.* = .init(region);
        for (0..universe.SYSTEM_INDEX_COUNT) |index| {
            const info = universe.systemInfo(.fromInt(index));
            const first_slot = std.mem.findScalar(RegionIndex, regions, info.region) orelse continue;
            var links = universe.neighbours(.fromInt(index));
            while (links.next()) |neighbour| {
                const other = universe.systemInfo(neighbour);
                // Each gate is seen from both ends, so only the lower system's end adds it.
                if (neighbour.toInt() < index or other.region == info.region or packer.gate_count == MAX_GATES) continue;
                const second_slot = std.mem.findScalar(RegionIndex, regions, other.region) orelse continue;
                packer.gates[packer.gate_count] = .{ .first_slot = first_slot, .second_slot = second_slot, .apart = vectorOf(cellOf(other) - cellOf(info)) };
                packer.gate_count += 1;
            }
        }
        return packer;
    }

    /// The cheapest found starting from each region in turn, as the one placed first shapes the rest.
    fn bestPlaces(self: *const Packer) Places {
        var best: Places = @splat(@splat(0));
        var best_cost = std.math.inf(f32);
        for (0..self.region_count) |first_slot| {
            const places = self.placesAround(first_slot);
            const cost = self.costOf(&places, self.allSlots());
            if (cost >= best_cost) continue;
            best = places;
            best_cost = cost;
        }
        return best;
    }

    /// Adds the regions one by one to the one at `first_slot`, then settles each again until none moves.
    fn placesAround(self: *const Packer, first_slot: usize) Places {
        var places: Places = @splat(@splat(0));
        var placed: Slots = .empty;
        placed.set(first_slot);
        while (self.mostLinked(placed)) |slot| {
            placed.set(slot);
            places[slot] = self.settled(slot, places, placed, std.math.inf(f32));
        }
        for (0..SETTLE_ROUNDS) |_| {
            const before = places;
            for (0..self.region_count) |slot| places[slot] = self.settled(slot, places, placed, self.costOf(&places, placed));
            if (std.meta.eql(before, places)) break;
        }
        return places;
    }

    /// The region not yet placed with the most gates to those that are; null once all are placed.
    fn mostLinked(self: *const Packer, placed: Slots) ?usize {
        var gate_counts: [MAX_REGIONS]usize = @splat(0);
        for (self.gates[0..self.gate_count]) |gate| {
            if (placed.isSet(gate.first_slot)) gate_counts[gate.second_slot] += 1;
            if (placed.isSet(gate.second_slot)) gate_counts[gate.first_slot] += 1;
        }
        var best: ?usize = null;
        for (gate_counts[0..self.region_count], 0..) |gate_count, slot| {
            if (placed.isSet(slot)) continue;
            if (best == null or gate_count > gate_counts[best.?]) best = slot;
        }
        return best;
    }

    /// The cheapest clear place for the region at `slot` among the rest of `placed`, or its own when none costs less than `current_cost`.
    fn settled(self: *const Packer, slot: usize, places: Places, placed: Slots, current_cost: f32) Cell {
        var others = placed;
        others.unset(slot);
        const around = self.extentOf(&places, others);
        const own = self.shapes[slot].extent;
        const clearance: Cell = @splat(CLEARANCE);
        // Its first place is wholly clear of the others, so there's always one to find.
        var search: Search = .{ .packer = self, .slot = slot, .places = places, .placed = placed, .best = places[slot], .best_cost = current_cost };
        search.scan(around.low - own.high - clearance, around.high - own.low + clearance, COARSE_STEP);
        const step: Cell = @splat(COARSE_STEP);
        search.scan(search.best - step, search.best + step, 1);
        return search.best;
    }

    /// In squares: how long the gates run, how small the map gets drawn, and how far regions turn from their real directions.
    fn costOf(self: *const Packer, places: *const Places, placed: Slots) f32 {
        var length: f32 = 0;
        var gate_count: f32 = 0;
        for (self.gates[0..self.gate_count]) |gate| {
            if (!placed.isSet(gate.first_slot) or !placed.isSet(gate.second_slot)) continue;
            length += lengthOf(gate.apart + vectorOf(places[gate.second_slot] - places[gate.first_slot]));
            gate_count += 1;
        }
        const size = vectorOf(self.extentOf(places, placed).size());
        var turn: f32 = 0;
        for (0..self.region_count) |first| {
            for (first + 1..self.region_count) |second| {
                if (!placed.isSet(first) or !placed.isSet(second)) continue;
                const real = self.shapes[second].extent.center() - self.shapes[first].extent.center();
                turn += 1 - cosineBetween(real, real + vectorOf(places[second] - places[first]));
            }
        }
        return length / @max(1, gate_count) + @max(size[0] / ASPECT_RATIO, size[1]) + TURN_COST * turn;
    }

    fn extentOf(self: *const Packer, places: *const Places, placed: Slots) Extent {
        var extent: Extent = .{};
        for (self.shapes[0..self.region_count], places[0..self.region_count], 0..) |*shape, place, slot| {
            if (placed.isSet(slot)) extent.include(shape.extent.moved(place));
        }
        return extent;
    }

    fn isClear(self: *const Packer, slot: usize, places: *const Places, placed: Slots) bool {
        for (self.shapes[0..self.region_count], places[0..self.region_count], 0..) |*other, place, other_slot| {
            if (other_slot == slot or !placed.isSet(other_slot)) continue;
            if (other.isCrowdedBy(&self.shapes[slot], places[slot] - place)) return false;
        }
        return true;
    }

    fn allSlots(self: *const Packer) Slots {
        var slots: Slots = .empty;
        slots.setRangeValue(.{ .start = 0, .end = self.region_count }, true);
        return slots;
    }
};

/// One region tried in place after place.
const Search = struct {
    /// Borrowed; outlives the search.
    packer: *const Packer,
    slot: usize,
    places: Places,
    placed: Slots,
    best: Cell,
    best_cost: f32,

    fn scan(self: *Search, from: Cell, to: Cell, step: i32) void {
        var row = from[1];
        while (row <= to[1]) : (row += step) {
            var column = from[0];
            while (column <= to[0]) : (column += step) {
                self.places[self.slot] = .{ column, row };
                const cost = self.packer.costOf(&self.places, self.placed);
                if (cost >= self.best_cost or !self.packer.isClear(self.slot, &self.places, self.placed)) continue;
                self.best = .{ column, row };
                self.best_cost = cost;
            }
        }
    }
};

/// How far to move each of `regions`, by its place there, so they fit into each other's empty space with short gates between them.
/// `regions`: at most MAX_REGIONS.
pub fn regionOffsets(regions: []const RegionIndex) [MAX_REGIONS]MapPoint {
    var offsets: [MAX_REGIONS]MapPoint = @splat(.{ .x = 0, .y = 0 });
    if (regions.len < 2) return offsets;
    const packer: Packer = .init(regions);
    for (packer.bestPlaces(), &offsets) |place, *offset| offset.* = .{ .x = place[0] * CELL_SIZE, .y = place[1] * CELL_SIZE };
    return offsets;
}

fn cellOf(info: universe.SystemInfo) Cell {
    const point: Vector = .{ @floatFromInt(info.x), @floatFromInt(info.y) };
    return @intFromFloat(@round(point / @as(Vector, @splat(CELL_SIZE))));
}

fn vectorOf(cell: Cell) Vector {
    return @floatFromInt(cell);
}

fn lengthOf(vector: Vector) f32 {
    return @sqrt(@reduce(.Add, vector * vector));
}

/// 1 the same way, -1 the opposite way; 0 when either has no length.
fn cosineBetween(first: Vector, second: Vector) f32 {
    const lengths = lengthOf(first) * lengthOf(second);
    return if (lengths > 0) @reduce(.Add, first * second) / lengths else 0;
}

const testing = std.testing;

fn regionNamed(name: []const u8) !RegionIndex {
    for (0..universe.REGION_COUNT) |index| {
        const region: RegionIndex = .fromInt(index);
        if (std.mem.eql(u8, universe.regionName(region), name)) return region;
    }
    return error.TestExpectedRegion;
}

/// Around a region's systems on CCP's map, moved by `offset`.
fn movedExtent(region: RegionIndex, offset: MapPoint) Extent {
    var extent: Extent = .{};
    for (0..universe.SYSTEM_COUNT) |index| {
        const info = universe.systemInfo(.fromInt(index));
        if (info.region != region) continue;
        extent.includeCell(.{ @as(i32, info.x) + offset.x, @as(i32, info.y) + offset.y });
    }
    return extent;
}

/// In CCP's map units, from any system of one of `regions` to the nearest of another.
fn nearestApart(regions: []const RegionIndex, offsets: []const MapPoint) f32 {
    var nearest = std.math.inf(f32);
    for (0..universe.SYSTEM_COUNT) |index| {
        const info = universe.systemInfo(.fromInt(index));
        const slot = std.mem.findScalar(RegionIndex, regions, info.region) orelse continue;
        for (index + 1..universe.SYSTEM_COUNT) |other_index| {
            const other = universe.systemInfo(.fromInt(other_index));
            const other_slot = std.mem.findScalar(RegionIndex, regions, other.region) orelse continue;
            if (other_slot == slot) continue;
            const apart: Cell = .{
                @as(i32, info.x) + offsets[slot].x - other.x - offsets[other_slot].x,
                @as(i32, info.y) + offsets[slot].y - other.y - offsets[other_slot].y,
            };
            nearest = @min(nearest, lengthOf(vectorOf(apart)));
        }
    }
    return nearest;
}

test "every region fits its grid, with room to keep clear of" {
    for (0..universe.REGION_COUNT) |index| {
        const shape: Shape = .init(.fromInt(index));
        try testing.expect(@reduce(.Max, shape.extent.size()) + 2 * CLEARANCE < MAX_GRID_CELLS);
    }
}

test "the gates among the regions with the most fit their array" {
    var gate_counts: [universe.REGION_COUNT]usize = @splat(0);
    for (0..universe.SYSTEM_COUNT) |index| {
        const region = universe.systemInfo(.fromInt(index)).region;
        var links = universe.neighbours(.fromInt(index));
        while (links.next()) |neighbour| gate_counts[region.toInt()] += @intFromBool(universe.systemInfo(neighbour).region != region);
    }
    std.mem.sort(usize, &gate_counts, {}, std.sort.desc(usize));
    var end_count: usize = 0;
    for (gate_counts[0..MAX_REGIONS]) |count| end_count += count;
    try testing.expect(end_count / 2 <= MAX_GATES);
}

test "a shape is crowded by one on top of it or just beside it, but not one a clearance away" {
    const shape: Shape = .init(try regionNamed("Delve"));
    const width = shape.extent.size()[0];
    try testing.expect(shape.isCrowdedBy(&shape, .{ 0, 0 }));
    for ([_]i32{ -1, 1 }) |side| {
        try testing.expect(shape.isCrowdedBy(&shape, .{ side * @divTrunc(width, 2), 0 }));
        try testing.expect(!shape.isCrowdedBy(&shape, .{ side * (width + CLEARANCE), 0 }));
        try testing.expect(!shape.isCrowdedBy(&shape, .{ 0, side * 1000 }));
    }
}

test "a lone region keeps CCP's place" {
    const offsets = regionOffsets(&.{try regionNamed("The Forge")});
    try testing.expectEqual(MapPoint{ .x = 0, .y = 0 }, offsets[0]);
}

test "neighbouring regions keep clear of each other, on roughly the sides they lie in New Eden" {
    var is_checked: [universe.REGION_COUNT][universe.REGION_COUNT]bool = @splat(@splat(false));
    for (0..universe.SYSTEM_COUNT) |index| {
        const region = universe.systemInfo(.fromInt(index)).region;
        var links = universe.neighbours(.fromInt(index));
        while (links.next()) |neighbour| {
            const other = universe.systemInfo(neighbour).region;
            if (other.toInt() <= region.toInt() or is_checked[region.toInt()][other.toInt()]) continue;
            is_checked[region.toInt()][other.toInt()] = true;
            const regions = [_]RegionIndex{ region, other };
            const packer: Packer = .init(&regions);
            const places = packer.bestPlaces();
            try testing.expect(packer.isClear(1, &places, packer.allSlots()));
            const real = packer.shapes[1].extent.center() - packer.shapes[0].extent.center();
            try testing.expect(cosineBetween(real, real + vectorOf(places[1] - places[0])) > 0);
        }
    }
}

test "regions fit into each other's empty space, their systems still well over a gate's length apart" {
    const regions = [_]RegionIndex{ try regionNamed("Delve"), try regionNamed("Fountain"), try regionNamed("Querious"), try regionNamed("Period Basis") };
    const offsets = regionOffsets(&regions);
    try testing.expect(nearestApart(&regions, &offsets) > 100);
    var overlap_count: usize = 0;
    for (regions, offsets, 0..) |region, offset, slot| {
        const extent = movedExtent(region, offset);
        for (regions[slot + 1 ..], offsets[slot + 1 ..]) |other, other_offset| {
            const other_extent = movedExtent(other, other_offset);
            overlap_count += @intFromBool(@reduce(.And, extent.low < other_extent.high) and @reduce(.And, other_extent.low < extent.high));
        }
    }
    try testing.expect(overlap_count > 0);
}
