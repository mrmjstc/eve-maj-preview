//! Jump Tree's systems: those within a few gate jumps of one, in a row for each jump out, ordered so few gates cross; no I/O.
const std = @import("std");
const geometry = @import("../util/geometry.zig");
const universe = @import("universe.zig");

const MapPoint = universe.MapPoint;
const Size = geometry.Size;
const SystemIndex = universe.SystemIndex;

pub const MAX_JUMPS = 10;
/// The origin's row, then one for each jump out.
pub const MAX_ROWS = MAX_JUMPS + 1;
/// Past the 617 within MAX_JUMPS of Zarzakh, itself included, the most of any system.
pub const MAX_SYSTEMS = 640;
/// Map units in a pixel, fine enough that a zoomed tree stays evenly spaced.
pub const UNITS_PER_PIXEL = 16;

/// How many times the rows are reordered; further sweeps rarely untangle more.
const SWEEPS = 8;
/// How many times each sweep slides every system along its row, stopping sooner once none moves.
const SLIDES = 2;
/// How many times the systems are pulled nearer those they link to; further passes hardly move them.
const SPACING_PASSES = 12;
/// Kept free at each end of a row, for its number and half a name, in pixels.
const SIDE_ROOM: f32 = 48;
/// Between two systems side by side, in pixels, so a name fits between them; a row without room for it uses levels.
const NAME_GAP: f32 = 80;
/// The least a row steps down from one level to the next, in pixels, so a name clears those on the level below.
const LEVEL_HEIGHT: f32 = 16;
/// How much of a row's height its levels take, so rows stay apart.
const LEVELS_SHARE: f32 = 0.8;

pub const JumpTree = struct {
    origin: SystemIndex,
    /// As asked for, though the gates can run out sooner.
    jumps: u8,
    /// Row by row from the origin's, each from left to right.
    systems: [MAX_SYSTEMS]SystemIndex = undefined,
    /// Where each row ends in `systems`.
    row_ends: [MAX_ROWS]u16 = undefined,
    row_count: usize = 0,

    /// `jumps` must be at most MAX_JUMPS.
    pub fn measure(origin: SystemIndex, jumps: u8) JumpTree {
        var tree: JumpTree = .{ .origin = origin, .jumps = jumps };
        tree.systems[0] = origin;
        tree.row_ends[0] = 1;
        tree.row_count = 1;
        var is_taken: universe.SystemSet = .empty;
        is_taken.set(origin.toInt());
        for (1..@as(usize, jumps) + 1) |row_index| {
            var end = tree.row_ends[row_index - 1];
            // A row starts in the order of the systems it's reached from, which already leaves most gates uncrossed.
            for (tree.row(row_index - 1)) |system| {
                var links = universe.neighbours(system);
                while (links.next()) |neighbour| {
                    if (is_taken.isSet(neighbour.toInt())) continue;
                    is_taken.set(neighbour.toInt());
                    tree.systems[end] = neighbour;
                    end += 1;
                }
            }
            if (end == tree.row_ends[row_index - 1]) break;
            tree.row_ends[row_index] = end;
            tree.row_count += 1;
        }
        untangle(&tree);
        return tree;
    }

    /// The origin first.
    pub fn slice(self: *const JumpTree) []const SystemIndex {
        return self.systems[0..self.row_ends[self.row_count - 1]];
    }

    /// How many systems there are to jump to, so without the origin.
    pub fn count(self: *const JumpTree) usize {
        return self.slice().len - 1;
    }

    /// The origin included.
    pub fn covers(self: *const JumpTree, system: SystemIndex) bool {
        return std.mem.findScalar(SystemIndex, self.slice(), system) != null;
    }

    /// As many jumps from the same system.
    pub fn eql(self: *const JumpTree, other: *const JumpTree) bool {
        return self.origin == other.origin and self.jumps == other.jumps;
    }

    /// `index` must be below `row_count`.
    fn row(self: *const JumpTree, index: usize) []const SystemIndex {
        return self.systems[self.rowStart(index)..self.row_ends[index]];
    }

    fn rowStart(self: *const JumpTree, index: usize) usize {
        return if (index == 0) 0 else self.row_ends[index - 1];
    }
};

/// A tree's rows while its systems are moved along them.
const Rows = struct {
    /// Its rows are kept in the order `positions` gives.
    tree: *JumpTree,
    /// Each system's row, by SystemIndex, or universe.UNREACHED outside the tree.
    row_of: [universe.SYSTEM_COUNT]u8 = @splat(universe.UNREACHED),
    /// Each system's place in its row from the left, by SystemIndex.
    positions: [universe.SYSTEM_COUNT]u16 = undefined,

    fn init(tree: *JumpTree) Rows {
        var rows: Rows = .{ .tree = tree };
        for (0..tree.row_count) |row_index| {
            for (tree.row(row_index)) |system| rows.row_of[system.toInt()] = @intCast(row_index);
            rows.number(row_index);
        }
        return rows;
    }

    /// Sets the row's positions from its order in the tree.
    fn number(self: *Rows, row_index: usize) void {
        for (self.tree.row(row_index), 0..) |system, position| self.positions[system.toInt()] = @intCast(position);
    }

    fn mutableRow(self: *Rows, row_index: usize) []SystemIndex {
        return self.tree.systems[self.tree.rowStart(row_index)..self.tree.row_ends[row_index]];
    }

    fn positionOf(self: *const Rows, system: SystemIndex) i32 {
        return self.positions[system.toInt()];
    }

    /// From 0 to 1 along its row, so rows of any length compare.
    fn shareAlong(self: *const Rows, system: SystemIndex) f32 {
        const length: f32 = @floatFromInt(self.tree.row(self.row_of[system.toInt()]).len);
        return (@as(f32, @floatFromInt(self.positions[system.toInt()])) + 0.5) / length;
    }

    /// The systems in the row at `row_index`, which may be off either end, that `system` has gates to.
    fn linksInto(self: *const Rows, system: SystemIndex, row_index: i32) Links {
        return .{ .rows = self, .neighbours = universe.neighbours(system), .row_index = row_index };
    }

    /// How many more gates would cross, or pass a system in their own row, if two systems side by side traded places; below 0 for fewer.
    fn swapCost(self: *const Rows, left: SystemIndex, right: SystemIndex) i32 {
        const row_index: i32 = self.row_of[left.toInt()];
        var cost = self.passingCost(left, right) + self.passingCost(right, left);
        for ([_]i32{ row_index - 1, row_index + 1 }) |other_row| {
            var left_links = self.linksInto(left, other_row);
            while (left_links.next()) |from_left| {
                var right_links = self.linksInto(right, other_row);
                while (right_links.next()) |from_right| cost += std.math.sign(self.positionOf(from_right) - self.positionOf(from_left));
            }
        }
        return cost;
    }

    /// How many more systems the gates along the row would pass if `system` took the place of `other` beside it.
    fn passingCost(self: *const Rows, system: SystemIndex, other: SystemIndex) i32 {
        const direction = self.positionOf(other) - self.positionOf(system);
        var cost: i32 = 0;
        var links = self.linksInto(system, self.row_of[system.toInt()]);
        while (links.next()) |neighbour| {
            if (neighbour == other) continue;
            cost -= std.math.sign(self.positionOf(neighbour) - self.positionOf(system)) * direction;
        }
        return cost;
    }

    /// Trades `system` with the one beside it, `step` being 1 for right and -1 for left; returns swapCost's answer, or null at the row's end.
    fn shift(self: *Rows, system: SystemIndex, step: i32) ?i32 {
        const row = self.mutableRow(self.row_of[system.toInt()]);
        const position = self.positionOf(system);
        const next = position + step;
        if (next < 0 or next >= row.len) return null;
        const other = row[@intCast(next)];
        const cost = if (step > 0) self.swapCost(system, other) else self.swapCost(other, system);
        row[@intCast(position)] = other;
        row[@intCast(next)] = system;
        self.positions[other.toInt()] = @intCast(position);
        self.positions[system.toInt()] = @intCast(next);
        return cost;
    }

    /// Tries `system` everywhere along its row and leaves it where the fewest gates cross; whether that's a new place.
    fn slide(self: *Rows, system: SystemIndex) bool {
        const home = self.positionOf(system);
        var best = home;
        var best_cost: i32 = 0;
        var cost: i32 = 0;
        for ([_]i32{ -1, 1 }) |step| {
            while (self.shift(system, step)) |change| {
                cost += change;
                if (cost >= best_cost) continue;
                best = self.positionOf(system);
                best_cost = cost;
            }
        }
        while (self.positionOf(system) > best) _ = self.shift(system, -1);
        return best != home;
    }

    fn slideAll(self: *Rows) void {
        for (0..SLIDES) |_| {
            var has_moved = false;
            for (1..self.tree.row_count) |row_index| {
                // Copied, as sliding reorders the row.
                var buffer: [MAX_SYSTEMS]SystemIndex = undefined;
                const row = self.tree.row(row_index);
                @memcpy(buffer[0..row.len], row);
                for (buffer[0..row.len]) |system| {
                    if (self.slide(system)) has_moved = true;
                }
            }
            if (!has_moved) return;
        }
    }

    /// Reorders each row by where its systems' links lie, working out from the origin or back toward it.
    fn sweep(self: *Rows, direction: enum { outward, inward }) void {
        const row_count = self.tree.row_count;
        for (1..row_count) |step| {
            const row_index = switch (direction) {
                .outward => step,
                .inward => row_count - step,
            };
            const toward: i32 = switch (direction) {
                .outward => -1,
                .inward => 1,
            };
            const row = self.mutableRow(row_index);
            var pulls: [MAX_SYSTEMS]Pull = undefined;
            for (row, pulls[0..row.len]) |system, *pull| pull.* = .{ .system = system, .share = self.pullOn(system, @as(i32, @intCast(row_index)) + toward) };
            // Stable, so systems pulled alike keep their order.
            std.mem.sort(Pull, pulls[0..row.len], {}, Pull.isFurtherLeft);
            for (row, pulls[0..row.len]) |*system, pull| system.* = pull.system;
            self.number(row_index);
        }
    }

    /// The middle of `system`'s links into the row at `other_row` and along its own, as a share of a row; its own place with none.
    fn pullOn(self: *const Rows, system: SystemIndex, other_row: i32) f32 {
        var sum: f32 = 0;
        var link_count: f32 = 0;
        for ([_]i32{ other_row, self.row_of[system.toInt()] }) |row_index| {
            var links = self.linksInto(system, row_index);
            while (links.next()) |neighbour| {
                sum += self.shareAlong(neighbour);
                link_count += 1;
            }
        }
        return if (link_count == 0) self.shareAlong(system) else sum / link_count;
    }

    /// How many times gates cross each other between rows, or pass a system in their own.
    fn tangles(self: *const Rows) usize {
        var total: usize = 0;
        for (1..self.tree.row_count) |row_index| {
            const row = self.tree.row(row_index);
            const above: i32 = @as(i32, @intCast(row_index)) - 1;
            for (row, 1..) |left, next| {
                for (row[next..]) |right| {
                    var left_links = self.linksInto(left, above);
                    while (left_links.next()) |from_left| {
                        var right_links = self.linksInto(right, above);
                        while (right_links.next()) |from_right| total += @intFromBool(self.positionOf(from_left) > self.positionOf(from_right));
                    }
                }
                var along = self.linksInto(left, @intCast(row_index));
                // Each gate along the row is seen from both ends, so only its left end counts it.
                while (along.next()) |neighbour| total += @intCast(@max(0, self.positionOf(neighbour) - self.positionOf(left) - 1));
            }
        }
        return total;
    }
};

/// A system's gates into one row.
const Links = struct {
    /// Borrowed; outlives the links.
    rows: *const Rows,
    neighbours: universe.Neighbours,
    row_index: i32,

    fn next(self: *Links) ?SystemIndex {
        while (self.neighbours.next()) |neighbour| {
            if (self.rows.row_of[neighbour.toInt()] == self.row_index) return neighbour;
        }
        return null;
    }
};

/// Where along its row a system's links would have it.
const Pull = struct {
    system: SystemIndex,
    /// From 0 to 1.
    share: f32,

    fn isFurtherLeft(_: void, first: Pull, second: Pull) bool {
        return first.share < second.share;
    }
};

/// Neighbours in a row that would come too close, moved as one.
const Block = struct {
    /// Of where each would go, less the gaps before it.
    sum: f32,
    count: usize,

    fn middle(self: Block) f32 {
        return self.sum / @as(f32, @floatFromInt(self.count));
    }
};

/// How many systems are within `jumps` of `origin`, itself left out; quicker than measuring a tree, which also orders it.
pub fn countWithin(origin: SystemIndex, jumps: u8) usize {
    var distances: universe.Distances = undefined;
    universe.measureDistances(origin, jumps, &distances);
    var count: usize = 0;
    for (distances) |distance| count += @intFromBool(distance != universe.UNREACHED);
    return count - 1;
}

/// How far down an area `height` pixels tall the row at `index` starts, or the one before it ends, in map units.
pub fn rowTop(tree: *const JumpTree, height: i32, index: usize) i32 {
    const share = @as(f32, @floatFromInt(index)) / @as(f32, @floatFromInt(tree.row_count));
    return @intFromFloat(@round(share * @as(f32, @floatFromInt(height)) * UNITS_PER_PIXEL));
}

/// Where the tree's systems go in an area `room` in size, in slice()'s order and map units from its top left; `buffer` holds what's returned.
pub fn place(tree: *const JumpTree, room: Size, buffer: *[MAX_SYSTEMS]MapPoint) []const MapPoint {
    const room_width: f32 = @floatFromInt(room.width);
    const row_height = @as(f32, @floatFromInt(room.height)) / @as(f32, @floatFromInt(tree.row_count));
    var widest: usize = 1;
    for (0..tree.row_count) |row_index| widest = @max(widest, tree.row(row_index).len);
    const width = @min(@max(0, room_width - 2 * SIDE_ROOM), roomyGap(row_height) * @as(f32, @floatFromInt(widest - 1)));

    var columns: [MAX_SYSTEMS]f32 = undefined;
    spaceRows(tree, width, row_height, &columns);
    const left = (room_width - width) / 2;
    for (0..tree.row_count) |row_index| {
        const start = tree.rowStart(row_index);
        const end = tree.row_ends[row_index];
        const level_count = levelCount(gapIn(end - start, width, row_height), row_height);
        const middle = (@as(f32, @floatFromInt(row_index)) + 0.5) * row_height;
        for (columns[start..end], buffer[start..end], 0..) |column, *point, position| {
            const level: f32 = @floatFromInt(position % level_count);
            const levels: f32 = @floatFromInt(level_count);
            const y = middle + (level - (levels - 1) / 2) * row_height * LEVELS_SHARE / levels;
            point.* = .{ .x = @intFromFloat(@round((left + column) * UNITS_PER_PIXEL)), .y = @intFromFloat(@round(y * UNITS_PER_PIXEL)) };
        }
    }
    return buffer[0..tree.slice().len];
}

/// Reorders the rows a few times, keeping the order in which the fewest gates cross.
fn untangle(tree: *JumpTree) void {
    var rows: Rows = .init(tree);
    rows.slideAll();
    var best = tree.systems;
    var fewest = rows.tangles();
    for (0..SWEEPS) |index| {
        if (fewest == 0) break;
        rows.sweep(if (index % 2 == 0) .inward else .outward);
        rows.slideAll();
        const tangles = rows.tangles();
        if (tangles >= fewest) continue;
        best = tree.systems;
        fewest = tangles;
    }
    tree.systems = best;
}

/// Sets how far along `width` each system goes, as near the middle of those it links to as its row's gap and order allow.
fn spaceRows(tree: *const JumpTree, width: f32, row_height: f32, columns: *[MAX_SYSTEMS]f32) void {
    var index_of: [universe.SYSTEM_COUNT]u16 = @splat(MAX_SYSTEMS);
    for (tree.slice(), 0..) |system, index| index_of[system.toInt()] = @intCast(index);
    for (0..tree.row_count) |row_index| {
        const row = columns[tree.rowStart(row_index)..tree.row_ends[row_index]];
        const gap = gapIn(row.len, width, row_height);
        const start = (width - gap * @as(f32, @floatFromInt(row.len - 1))) / 2;
        for (row, 0..) |*column, position| column.* = start + gap * @as(f32, @floatFromInt(position));
    }
    for (0..SPACING_PASSES) |pass| {
        for (0..tree.row_count) |step| {
            const row_index = if (pass % 2 == 0) tree.row_count - 1 - step else step;
            const start = tree.rowStart(row_index);
            const end = tree.row_ends[row_index];
            var wanted: [MAX_SYSTEMS]f32 = undefined;
            for (tree.row(row_index), wanted[0 .. end - start], start..) |system, *column, index| {
                var sum: f32 = 0;
                var link_count: f32 = 0;
                var links = universe.neighbours(system);
                while (links.next()) |neighbour| {
                    const other = index_of[neighbour.toInt()];
                    // A gate along the row would pull its own ends together rather than line the rows up.
                    if (other == MAX_SYSTEMS or (other >= start and other < end)) continue;
                    sum += columns[other];
                    link_count += 1;
                }
                column.* = if (link_count == 0) columns[index] else sum / link_count;
            }
            keepApart(wanted[0 .. end - start], gapIn(end - start, width, row_height), width);
            @memcpy(columns[start..end], wanted[0 .. end - start]);
        }
    }
}

/// Moves `columns` as little as it takes to put each at least `gap` past the one before; `width` must have room for them all.
fn keepApart(columns: []f32, gap: f32, width: f32) void {
    // With the gaps before each taken off, keeping them apart only means keeping them in order.
    var blocks: [MAX_SYSTEMS]Block = undefined;
    var block_count: usize = 0;
    for (columns, 0..) |column, position| {
        blocks[block_count] = .{ .sum = column - gap * @as(f32, @floatFromInt(position)), .count = 1 };
        block_count += 1;
        while (block_count > 1 and blocks[block_count - 2].middle() > blocks[block_count - 1].middle()) {
            blocks[block_count - 2].sum += blocks[block_count - 1].sum;
            blocks[block_count - 2].count += blocks[block_count - 1].count;
            block_count -= 1;
        }
    }
    const furthest = @max(0, width - gap * @as(f32, @floatFromInt(columns.len - 1)));
    var position: usize = 0;
    for (blocks[0..block_count]) |block| {
        for (0..block.count) |_| {
            columns[position] = std.math.clamp(block.middle(), 0, furthest) + gap * @as(f32, @floatFromInt(position));
            position += 1;
        }
    }
}

/// What a row with room to spare keeps between its systems: as much as lies between the rows, if that's more than names need.
fn roomyGap(row_height: f32) f32 {
    return @max(NAME_GAP, row_height);
}

/// The least between two systems side by side in a row of `count`, in pixels.
fn gapIn(count: usize, width: f32, row_height: f32) f32 {
    const roomy = roomyGap(row_height);
    return if (count < 2) roomy else @min(roomy, width / @as(f32, @floatFromInt(count - 1)));
}

/// How many levels a row's systems step down through, as names need more room than `gap`.
fn levelCount(gap: f32, row_height: f32) usize {
    const most = @max(1, @floor(row_height * LEVELS_SHARE / LEVEL_HEIGHT));
    return @intFromFloat(std.math.clamp(@ceil(NAME_GAP / @max(1, gap)), 1, most));
}

const testing = std.testing;

const TEST_ROOM: Size = .{ .width = 712, .height = 400 };

fn treeFrom(name: []const u8, jumps: u8) !JumpTree {
    return .measure(universe.findSystem(name) orelse return error.TestExpectedSystem, jumps);
}

fn isNamedFirst(_: void, first: SystemIndex, second: SystemIndex) bool {
    return first.toInt() < second.toInt();
}

test "a tree's rows hold the systems as many jumps out" {
    const tree = try treeFrom("C-J6MT", 2);
    try testing.expectEqual(3, tree.row_count);
    try testing.expectEqual(1, tree.row(0).len);
    try testing.expectEqual(5, tree.row(1).len);
    try testing.expectEqual(9, tree.row(2).len);
    try testing.expectEqual(14, tree.count());
    var distances: universe.Distances = undefined;
    universe.measureDistances(tree.origin, 2, &distances);
    for (0..tree.row_count) |row_index| {
        for (tree.row(row_index)) |system| try testing.expectEqual(row_index, distances[system.toInt()]);
    }
    try testing.expect(tree.covers(tree.origin));
    try testing.expect(!tree.covers(universe.findSystem("Jita").?));
}

test "every system's largest tree fits, and countWithin agrees with one" {
    var most: usize = 0;
    var largest: SystemIndex = .fromInt(0);
    for (0..universe.SYSTEM_COUNT) |index| {
        const count = countWithin(.fromInt(index), MAX_JUMPS);
        if (count <= most) continue;
        most = count;
        largest = .fromInt(index);
    }
    try testing.expect(most < MAX_SYSTEMS);
    try testing.expectEqualStrings("Zarzakh", universe.systemName(largest));
    const tree = try treeFrom("Jita", 3);
    try testing.expectEqual(tree.count(), countWithin(tree.origin, 3));
}

test "untangling leaves a quiet tree uncrossed, and a busy one with under half the crossings it had unordered" {
    var delve = try treeFrom("1DQ1-A", 5);
    try testing.expectEqual(0, Rows.init(&delve).tangles());

    var busy = try treeFrom("Jita", 4);
    const settled = Rows.init(&busy).tangles();
    for (0..busy.row_count) |row_index| std.mem.sort(SystemIndex, busy.systems[busy.rowStart(row_index)..busy.row_ends[row_index]], {}, isNamedFirst);
    const by_name = Rows.init(&busy).tangles();
    try testing.expect(settled * 2 < by_name);
}

test "trading places costs what it adds to the tangles" {
    var tree = try treeFrom("Amamake", 3);
    var rows: Rows = .init(&tree);
    for (1..tree.row_count) |row_index| {
        for (1..tree.row(row_index).len) |position| {
            const before: i32 = @intCast(rows.tangles());
            const cost = rows.shift(tree.row(row_index)[position - 1], 1).?;
            try testing.expectEqual(before + cost, @as(i32, @intCast(rows.tangles())));
        }
    }
}

test "places keep each row in its own band and order, inside the room" {
    const cases = [_]struct { name: []const u8, jumps: u8 }{ .{ .name = "C-J6MT", .jumps = 2 }, .{ .name = "1DQ1-A", .jumps = 10 }, .{ .name = "Jita", .jumps = 5 } };
    for (cases) |case| {
        const tree = try treeFrom(case.name, case.jumps);
        var buffer: [MAX_SYSTEMS]MapPoint = undefined;
        const points = place(&tree, TEST_ROOM, &buffer);
        try testing.expectEqual(tree.slice().len, points.len);
        for (0..tree.row_count) |row_index| {
            const row = points[tree.rowStart(row_index)..tree.row_ends[row_index]];
            for (row, 0..) |point, position| {
                try testing.expect(point.y > rowTop(&tree, TEST_ROOM.height, row_index));
                try testing.expect(point.y < rowTop(&tree, TEST_ROOM.height, row_index + 1));
                try testing.expect(point.x > 0 and point.x < TEST_ROOM.width * UNITS_PER_PIXEL);
                if (position > 0) try testing.expect(point.x > row[position - 1].x);
            }
        }
    }
}

test "a crowded row steps down through levels, and a roomy one stays level" {
    try testing.expectEqual(1, levelCount(80, 100));
    try testing.expectEqual(2, levelCount(50, 100));
    try testing.expectEqual(4, levelCount(20, 100));
    try testing.expectEqual(3, levelCount(20, 60));
    try testing.expectEqual(1, levelCount(5, 20));
    try testing.expectEqual(1, levelCount(0, 0));
}

test "a room with no space for a tree still places it" {
    const tree = try treeFrom("Jita", 3);
    var buffer: [MAX_SYSTEMS]MapPoint = undefined;
    try testing.expectEqual(tree.slice().len, place(&tree, .{ .width = 0, .height = 0 }, &buffer).len);
}

test "keeping apart moves only what's too close, and stays inside the width" {
    var columns = [_]f32{ 10, 12, 50, 99 };
    keepApart(&columns, 10, 100);
    for ([_]f32{ 6, 16, 50, 99 }, columns) |expected, column| try testing.expectApproxEqAbs(expected, column, 0.001);
    var crowded = [_]f32{ 95, 98, 99 };
    keepApart(&crowded, 10, 100);
    for ([_]f32{ 80, 90, 100 }, crowded) |expected, column| try testing.expectApproxEqAbs(expected, column, 0.001);
}
