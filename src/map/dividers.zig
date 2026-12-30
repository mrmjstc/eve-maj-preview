//! The lines dividing regions shown together, smooth and as far from the systems either side as they can be; no I/O.
const std = @import("std");
const packing = @import("packing.zig");

const MAX_REGIONS = packing.MAX_REGIONS;

/// Past the 3,500 or so that the largest four regions make with the most border systems, once spread out.
pub const MAX_SITES = 4096;
/// A grid square's side in CCP's map units, well under the gap between regions.
const CELL_SIZE: f32 = 20;
/// The search starts with blocks 2 to this many squares wide, and halves those a line may cross.
const BLOCK_LEVEL = 5;
/// How far past the outermost systems lines are traced, in CCP's map units; by there they're all but straight.
const TRACED_REACH: f32 = 2500;
/// How far a line runs on past where it was traced, in CCP's map units; off the widest panel.
const RUN_OFF_LENGTH: f32 = 100_000;
/// How many points past its regions a line takes to fade out.
const FADE_SPANS: f32 = 2;
/// The cosine of 120 degrees: seen from a point between two regions, their nearest sites are at least that far apart.
const BETWEEN_COSINE: f32 = -0.5;
const MAX_PIECES = 4096;
const MAX_POINTS = 2048;
const MAX_LINES = 32;
/// Between a line's points, in CCP's map units; closer ones would let it bend more sharply.
pub const POINT_SPACING: f32 = 60;
/// So the shortest line has points between its ends for others to end on.
const LEAST_SPANS = 3;
/// Settling moves the points little after this.
const SETTLE_ROUNDS = 200;
/// How much of its way to the middle a point moves each round; more keeps lines further from systems, less makes them smoother.
const CENTERING: f32 = 0.08;
/// Closer to a system than this, in CCP's map units, centering strengthens, as there's less room to stray.
const TIGHT_CLEARANCE: f32 = 50;
const MAX_CENTERING: f32 = 0.5;
/// Smoothing never brings a line closer to a system than this, in CCP's map units.
const LEAST_CLEARANCE: f32 = 35;
/// How far along a line its direction from where several meet is measured, in CCP's map units.
const HEADING_LENGTH: f32 = 125;
const LANE_COUNT = 8;
/// In place of a site where a lane has none.
const FAR_OFF: f32 = 1e9;

/// A place or direction on CCP's map.
const Vector = @Vector(2, f32);
/// Columns and rows of the grid.
const Cell = @Vector(2, i32);
const Lanes = @Vector(LANE_COUNT, f32);
/// By slot.
const Clearances = [MAX_REGIONS]f32;

/// What lines keep clear of: a system, or a point along a gate inside a region.
pub const Site = struct {
    place: Vector,
    /// Its region's place in those shown; for a system past them, that of the region it sits beside.
    slot: u8,
};

pub const Line = struct {
    /// Its first point's place in Dividers.points.
    start: u16,
    /// Two or more.
    count: u16,
    /// Whether its last point leads back to its first, round systems cut off from the rest of their region.
    is_loop: bool,
    /// For its first and last points: the point of the line it ends on, or null where it runs off the map.
    joins: [2]?u16 = @splat(null),
    /// The first and last of its points that lie between its regions, before it runs on past them; null when none do.
    between: ?[2]u16 = null,

    /// Stretches from one point to the next.
    pub fn spanCount(self: Line) usize {
        return if (self.is_loop) self.count else self.count - 1;
    }

    /// 1 between its regions, falling to 0 as it runs on past them; `progress` as placeAt's.
    pub fn presenceAt(self: Line, progress: f32) f32 {
        if (self.is_loop) return 1;
        const between = self.between orelse return 0;
        const past = @max(@as(f32, @floatFromInt(between[0])) - progress, progress - @as(f32, @floatFromInt(between[1])));
        return std.math.clamp(1 - past / FADE_SPANS, 0, 1);
    }
};

pub const Dividers = struct {
    points: [MAX_POINTS]Vector = undefined,
    point_count: usize = 0,
    lines: [MAX_LINES]Line = undefined,
    line_count: usize = 0,

    /// Replaces the lines with those between the slots of `sites`, of which there are at most MAX_SITES.
    pub fn trace(self: *Dividers, sites: []const Site) void {
        self.point_count = 0;
        self.line_count = 0;
        if (sites.len == 0) return;
        var tracer: Tracer = .{ .sites = sites, .dividers = self };
        tracer.findPieces();
        tracer.joinPieces();
        tracer.addLines();
        tracer.joinLines();
        const lanes: SiteLanes = .init(sites);
        tracer.settle(&lanes);
        tracer.findBetween(&lanes);
    }

    /// Where `line` is at `progress`, whose whole numbers are its points, on a Catmull-Rom curve through them.
    pub fn placeAt(self: *const Dividers, line: Line, progress: f32) Vector {
        const index: i32 = @intFromFloat(@floor(progress));
        const share = progress - @floor(progress);
        const before = self.pointAt(line, index - 1);
        const from = self.pointAt(line, index);
        const to = self.pointAt(line, index + 1);
        const after = self.pointAt(line, index + 2);
        const slope = to - before;
        const curve = scaled(before, 2) - scaled(from, 5) + scaled(to, 4) - after;
        const twist = scaled(from - to, 3) + after - before;
        return from + scaled(slope + scaled(curve + scaled(twist, share), share), share / 2);
    }

    /// Where `line` runs on from its first or last point to, straight off the map; null for an `end` that joins another line.
    /// `end`: 0 for the first point, 1 for the last.
    pub fn runOff(self: *const Dividers, line: Line, end: usize) ?[2]Vector {
        if (line.is_loop or line.joins[end] != null) return null;
        const last: i32 = line.count - 1;
        const from = self.pointAt(line, if (end == 0) 0 else last);
        const inner = self.pointAt(line, if (end == 0) 1 else last - 1);
        return .{ from, from + scaled(unitOf(from - inner), RUN_OFF_LENGTH) };
    }

    /// Round again past a loop's ends; past any other line's, its points mirrored, so it runs on without bending.
    fn pointAt(self: *const Dividers, line: Line, index: i32) Vector {
        const points = self.points[line.start..][0..line.count];
        const last: i32 = line.count - 1;
        if (line.is_loop) return points[@intCast(@mod(index, last + 1))];
        const held: usize = @intCast(std.math.clamp(index, 0, last));
        const mirrored: usize = @intCast(std.math.clamp(2 * @as(i32, @intCast(held)) - index, 0, last));
        return if (index == held) points[held] else scaled(points[held], 2) - points[mirrored];
    }
};

/// Where pieces meet: the crossing on one of the grid's edges, or the middle of a square where several lines do.
const Spot = struct {
    key: Key,
    place: Vector,

    const Kind = enum(u2) { level_edge, upright_edge, middle };
    /// By its square, or the square right of or below its edge.
    const Key = packed struct(u32) { kind: Kind, column: i15, row: i15 };
};

/// A line's course across one square of the grid.
const Piece = struct {
    spots: [2]Spot,
    /// Whose sites are nearest on its left and right, going from its first spot to its second.
    slots: [2]u8,
};

/// One end of a piece.
const End = packed struct(u16) {
    side: u1,
    piece: u15,

    fn other(self: End) End {
        return .{ .side = ~self.side, .piece = self.piece };
    }
};

/// The pieces joined one after another from `start`, each by the end it's come to from.
const Walk = struct {
    /// Borrowed; outlives the walk.
    tracer: *const Tracer,
    start: End,
    upcoming: ?End,

    fn next(self: *Walk) ?End {
        const end = self.upcoming orelse return null;
        const onward = self.tracer.linkAt(end.other());
        self.upcoming = if (onward == self.start) null else onward;
        return end;
    }
};

const Tracer = struct {
    /// Borrowed.
    sites: []const Site,
    /// Borrowed; gets the lines.
    dividers: *Dividers,
    pieces: [MAX_PIECES]Piece = undefined,
    piece_count: usize = 0,
    /// What each end of each piece leads on to; null where its line ends.
    links: [MAX_PIECES][2]?End = @splat(@splat(null)),
    /// Whose sites are to each point's left and right, in Dividers.points' order.
    point_slots: [MAX_POINTS][2]u8 = undefined,
    /// Whether each line's first and last points end on another line, in Dividers.lines' order.
    ends_on_line: [MAX_LINES][2]bool = undefined,

    /// Every piece midway between the two nearest slots, around the sites.
    fn findPieces(self: *Tracer) void {
        var candidates: [MAX_SITES]u16 = undefined;
        var low: Vector = @splat(std.math.inf(f32));
        var high: Vector = @splat(-std.math.inf(f32));
        for (self.sites, candidates[0..self.sites.len], 0..) |site, *candidate, index| {
            candidate.* = @intCast(index);
            low = @min(low, site.place);
            high = @max(high, site.place);
        }
        const reach: Vector = @splat(TRACED_REACH);
        const block_size: Vector = @splat(CELL_SIZE * (1 << BLOCK_LEVEL));
        const first: Cell = @intFromFloat(@floor((low - reach) / block_size));
        const last: Cell = @intFromFloat(@floor((high + reach) / block_size));
        var row = first[1];
        while (row <= last[1]) : (row += 1) {
            var column = first[0];
            while (column <= last[0]) : (column += 1) self.searchBlock(.{ column << BLOCK_LEVEL, row << BLOCK_LEVEL }, BLOCK_LEVEL, candidates[0..self.sites.len]);
        }
    }

    /// Halves the block from `corner` until its squares hold one piece each, dropping halves no line can cross.
    /// `candidates`: the sites that can be the nearest somewhere in it.
    fn searchBlock(self: *Tracer, corner: Cell, level: u5, candidates: []const u16) void {
        const width = @as(i32, 1) << level;
        const center = placeOf(corner) + @as(Vector, @splat(CELL_SIZE * @as(f32, @floatFromInt(width)) / 2));
        // From the middle to any corner and back, no clearance changes by more.
        const slack = CELL_SIZE * @as(f32, @floatFromInt(width)) * std.math.sqrt2;
        const clearances = self.clearancesAt(center, candidates);
        const nearest = std.mem.min(f32, &clearances);
        var contender_count: usize = 0;
        for (clearances) |clearance| contender_count += @intFromBool(clearance <= nearest + slack);
        if (contender_count < 2) return;

        var kept: [MAX_SITES]u16 = undefined;
        var kept_count: usize = 0;
        for (candidates) |candidate| {
            const site = self.sites[candidate];
            if (clearances[site.slot] > nearest + slack or lengthOf(site.place - center) > clearances[site.slot] + slack) continue;
            kept[kept_count] = candidate;
            kept_count += 1;
        }
        if (level == 0) return self.addSquare(corner, kept[0..kept_count]);
        const half = @divExact(width, 2);
        for ([_]Cell{ .{ 0, 0 }, .{ half, 0 }, .{ 0, half }, .{ half, half } }) |step| self.searchBlock(corner + step, level - 1, kept[0..kept_count]);
    }

    /// The piece crossing the square, or one from each edge crossed to its middle where several lines meet.
    fn addSquare(self: *Tracer, square: Cell, candidates: []const u16) void {
        // Clockwise, so going in over an edge has its second corner on the left.
        const corners = [_]Cell{ square, square + Cell{ 1, 0 }, square + Cell{ 1, 1 }, square + Cell{ 0, 1 } };
        var clearances: [corners.len]Clearances = undefined;
        var slots: [corners.len]u8 = undefined;
        for (corners, &clearances, &slots) |corner, *found, *slot| {
            found.* = self.clearancesAt(placeOf(corner), candidates);
            slot.* = @intCast(std.mem.findMin(f32, found));
        }
        var spots: [corners.len]Spot = undefined;
        var sides: [corners.len][2]u8 = undefined;
        var count: usize = 0;
        for (0..corners.len) |first| {
            const second = (first + 1) % corners.len;
            if (slots[first] == slots[second]) continue;
            const lead = clearances[first][slots[second]] - clearances[first][slots[first]];
            const deficit = clearances[second][slots[first]] - clearances[second][slots[second]];
            const from = placeOf(corners[first]);
            spots[count] = .{
                .key = keyOf(if (first % 2 == 0) .level_edge else .upright_edge, @min(corners[first], corners[second])),
                .place = from + scaled(placeOf(corners[second]) - from, if (lead + deficit > 0) lead / (lead + deficit) else 0.5),
            };
            sides[count] = .{ slots[second], slots[first] };
            count += 1;
        }
        if (count < 2) return;
        if (count == 2) return self.addPiece(.{ .spots = spots[0..2].*, .slots = sides[0] });
        var sum: Vector = @splat(0);
        for (spots[0..count]) |spot| sum += spot.place;
        const middle: Spot = .{ .key = keyOf(.middle, square), .place = scaled(sum, 1 / @as(f32, @floatFromInt(count))) };
        for (spots[0..count], sides[0..count]) |spot, side| self.addPiece(.{ .spots = .{ spot, middle }, .slots = side });
    }

    /// Past MAX_PIECES, leaves it out.
    fn addPiece(self: *Tracer, piece: Piece) void {
        if (self.piece_count == MAX_PIECES) return;
        self.pieces[self.piece_count] = piece;
        self.piece_count += 1;
    }

    /// From `place` to the nearest of each slot's `candidates`, infinite for a slot with none.
    fn clearancesAt(self: *const Tracer, place: Vector, candidates: []const u16) Clearances {
        var clearances: Clearances = @splat(std.math.inf(f32));
        for (candidates) |candidate| {
            const site = self.sites[candidate];
            clearances[site.slot] = @min(clearances[site.slot], lengthOf(site.place - place));
        }
        return clearances;
    }

    /// Links the pieces meeting at each spot; where several lines do, the two running straightest through become one, and the rest end on it.
    fn joinPieces(self: *Tracer) void {
        var buffer: [2 * MAX_PIECES]End = undefined;
        const ends = buffer[0 .. 2 * self.piece_count];
        for (ends, 0..) |*end, index| end.* = .{ .side = @intCast(index % 2), .piece = @intCast(index / 2) };
        std.mem.sort(End, ends, @as(*const Tracer, self), isKeyBefore);
        // The pairs first, as straightestPair follows the lines they make.
        for ([_]bool{ false, true }) |is_joining_lines| {
            var rest: []const End = ends;
            while (rest.len > 0) {
                const met = self.meetingAtFirst(rest);
                rest = rest[met.len..];
                if (met.len < 2 or (met.len > 2) != is_joining_lines) continue;
                const pair = if (is_joining_lines) self.straightestPair(met) else met[0..2].*;
                self.links[pair[0].piece][pair[0].side] = pair[1];
                self.links[pair[1].piece][pair[1].side] = pair[0];
            }
        }
    }

    fn isKeyBefore(self: *const Tracer, first: End, second: End) bool {
        return @as(u32, @bitCast(self.spotAt(first).key)) < @as(u32, @bitCast(self.spotAt(second).key));
    }

    /// Those of `ends`, which are sorted by key, at the first's spot.
    fn meetingAtFirst(self: *const Tracer, ends: []const End) []const End {
        var count: usize = 1;
        while (count < ends.len and self.spotAt(ends[count]).key == self.spotAt(ends[0]).key) count += 1;
        return ends[0..count];
    }

    fn straightestPair(self: *const Tracer, ends: []const End) [2]End {
        var best: [2]End = ends[0..2].*;
        var best_cosine = std.math.inf(f32);
        for (ends, 0..) |first, index| {
            for (ends[index + 1 ..]) |second| {
                const cosine = @reduce(.Add, self.headingFrom(first) * self.headingFrom(second));
                if (cosine >= best_cosine) continue;
                best = .{ first, second };
                best_cosine = cosine;
            }
        }
        return best;
    }

    /// Which way the line leaves `end`, as a unit step.
    fn headingFrom(self: *const Tracer, end: End) Vector {
        const from = self.spotAt(end).place;
        var place = from;
        var walk = self.walkFrom(end);
        while (walk.next()) |near| {
            place = self.spotAt(near.other()).place;
            if (lengthOf(place - from) >= HEADING_LENGTH) break;
        }
        return unitOf(place - from);
    }

    fn walkFrom(self: *const Tracer, end: End) Walk {
        return .{ .tracer = self, .start = end, .upcoming = end };
    }

    fn spotAt(self: *const Tracer, end: End) Spot {
        return self.pieces[end.piece].spots[end.side];
    }

    fn linkAt(self: *const Tracer, end: End) ?End {
        return self.links[end.piece][end.side];
    }

    /// A line from every loose end, then one round each loop left.
    fn addLines(self: *Tracer) void {
        var walked: std.bit_set.Static(MAX_PIECES) = .empty;
        for ([_]bool{ false, true }) |is_loop| {
            for (0..self.piece_count) |piece| {
                for ([_]u1{ 0, 1 }) |side| {
                    const end: End = .{ .side = side, .piece = @intCast(piece) };
                    if (walked.isSet(piece) or (!is_loop and self.linkAt(end) != null)) continue;
                    var walk = self.walkFrom(end);
                    while (walk.next()) |near| walked.set(near.piece);
                    self.addLine(end, is_loop);
                }
            }
        }
    }

    /// The pieces from `start` on as evenly spaced points; leaves out a line there's no room for.
    fn addLine(self: *Tracer, start: End, is_loop: bool) void {
        const dividers = self.dividers;
        var length: f32 = 0;
        var last = start;
        var measuring = self.walkFrom(start);
        while (measuring.next()) |near| {
            last = near.other();
            length += lengthOf(self.spotAt(last).place - self.spotAt(near).place);
        }
        const span_count = @max(LEAST_SPANS, @as(usize, @intFromFloat(@round(length / POINT_SPACING))));
        const count = span_count + @intFromBool(!is_loop);
        if (dividers.line_count == MAX_LINES or dividers.point_count + count > MAX_POINTS) return;

        const spacing = length / @as(f32, @floatFromInt(span_count));
        const start_index = dividers.point_count;
        var passed: f32 = 0;
        var placing = self.walkFrom(start);
        while (placing.next()) |near| {
            const from = self.spotAt(near).place;
            const along = self.spotAt(near.other()).place - from;
            const piece_length = lengthOf(along);
            const slots = self.pieces[near.piece].slots;
            // Rounding can put the last point just past the last piece.
            const is_last = near.other() == last;
            while (dividers.point_count < start_index + count) {
                const wanted = spacing * @as(f32, @floatFromInt(dividers.point_count - start_index));
                if (wanted > passed + piece_length and !is_last) break;
                const share = if (piece_length > 0) @min(1, (wanted - passed) / piece_length) else 0;
                dividers.points[dividers.point_count] = from + scaled(along, share);
                self.point_slots[dividers.point_count] = if (near.side == 0) slots else .{ slots[1], slots[0] };
                dividers.point_count += 1;
            }
            passed += piece_length;
        }
        dividers.lines[dividers.line_count] = .{ .start = @intCast(start_index), .count = @intCast(count), .is_loop = is_loop };
        self.ends_on_line[dividers.line_count] = .{ !is_loop and self.spotAt(start).key.kind == .middle, !is_loop and self.spotAt(last).key.kind == .middle };
        dividers.line_count += 1;
    }

    /// Finds the point each line ending on another ends at.
    fn joinLines(self: *Tracer) void {
        const dividers = self.dividers;
        for (dividers.lines[0..dividers.line_count], self.ends_on_line[0..dividers.line_count]) |*line, ends_on_line| {
            const own_points = [_]usize{ line.start, line.start + line.count - 1 };
            for (&line.joins, ends_on_line, own_points) |*join, is_joined, own| {
                if (is_joined) join.* = self.nearestPoint(line.*, own);
            }
        }
    }

    /// The point nearest the end of `line` at `own`, past its neighbours there, as a line can end on itself.
    fn nearestPoint(self: *const Tracer, line: Line, own: usize) ?u16 {
        const points = self.dividers.points[0..self.dividers.point_count];
        var nearest: ?u16 = null;
        var nearest_length = std.math.inf(f32);
        for (points, 0..) |point, index| {
            const is_in_line = index >= line.start and index < line.start + line.count;
            if (is_in_line and @max(index, own) - @min(index, own) <= 2) continue;
            // Two ends joined to each other would chase one another off the map.
            if (self.isJoinedEnd(index)) continue;
            const length = lengthOf(point - points[own]);
            if (length >= nearest_length) continue;
            nearest = @intCast(index);
            nearest_length = length;
        }
        return nearest;
    }

    fn isJoinedEnd(self: *const Tracer, index: usize) bool {
        for (self.dividers.lines[0..self.dividers.line_count], self.ends_on_line[0..self.dividers.line_count]) |line, ends_on_line| {
            if (ends_on_line[0] and index == line.start) return true;
            if (ends_on_line[1] and index == line.start + line.count - 1) return true;
        }
        return false;
    }

    /// Moves every point toward the middle of the gap it's in while smoothing its line, until the two balance.
    fn settle(self: *Tracer, lanes: *const SiteLanes) void {
        const dividers = self.dividers;
        const points = dividers.points[0..dividers.point_count];
        for (0..SETTLE_ROUNDS) |_| {
            var buffer: [MAX_POINTS]Vector = undefined;
            const settled = buffer[0..points.len];
            for (dividers.lines[0..dividers.line_count]) |line| {
                for (0..line.count) |index| settled[line.start + index] = self.settledPoint(lanes, line, index);
            }
            @memcpy(points, settled);
            for (dividers.lines[0..dividers.line_count]) |line| {
                for (0..line.spanCount()) |span| self.keepSpanClear(lanes, line, span);
            }
            for (dividers.lines[0..dividers.line_count]) |line| {
                if (line.joins[0]) |join| points[line.start] = points[join];
                if (line.joins[1]) |join| points[line.start + line.count - 1] = points[join];
            }
        }
    }

    /// Moves the points either side of a stretch until its middle clears the sites near it, which two clear points can still cut across.
    fn keepSpanClear(self: *Tracer, lanes: *const SiteLanes, line: Line, span: usize) void {
        const from = line.start + span;
        const to = line.start + (span + 1) % line.count;
        const points = &self.dividers.points;
        const middle = scaled(points[from] + points[to], 0.5);
        const right = rightOf(unitOf(points[to] - points[from]));
        var push: f32 = 0;
        for (self.point_slots[from], [_]f32{ 1, -1 }) |slot, away| {
            const apart = middle - lanes.nearest(slot, middle);
            const distance = lengthOf(apart);
            if (distance >= LEAST_CLEARANCE) continue;
            const across = away * @reduce(.Add, apart * right);
            const along_squared = distance * distance - across * across;
            push += away * (@sqrt(@max(0, LEAST_CLEARANCE * LEAST_CLEARANCE - along_squared)) - across);
        }
        if (push == 0) return;
        points[from] += scaled(right, push / 2);
        points[to] += scaled(right, push / 2);
    }

    fn settledPoint(self: *const Tracer, lanes: *const SiteLanes, line: Line, index: usize) Vector {
        const at: i32 = @intCast(index);
        const place = self.dividers.pointAt(line, at);
        const before = self.dividers.pointAt(line, at - 1);
        const after = self.dividers.pointAt(line, at + 1);
        // Resists bending rather than length, which would pull a line across the systems it goes round.
        const outer = self.dividers.pointAt(line, at - 2) + self.dividers.pointAt(line, at + 2);
        const smoothing = scaled(scaled(before + after, 4) - scaled(place, 6) - outer, 1.0 / 16.0);

        const slots = self.point_slots[line.start + index];
        const left_site = lanes.nearest(slots[0], place);
        const right_site = lanes.nearest(slots[1], place);
        const left_clearance = lengthOf(left_site - place);
        const right_clearance = lengthOf(right_site - place);
        const clearance = @min(left_clearance, right_clearance);
        const along = unitOf(after - before);
        const right = rightOf(along);
        const tightness = TIGHT_CLEARANCE / @max(1, clearance);
        const strength = @min(MAX_CENTERING, CENTERING * @max(1, tightness * tightness));
        const moved = place + smoothing + scaled(right, strength * (right_clearance - left_clearance) / 2);

        const nearest_site = if (left_clearance < right_clearance) left_site else right_site;
        const kept_clearance = @min(LEAST_CLEARANCE, (left_clearance + right_clearance) / 2);
        if (lengthOf(moved - nearest_site) >= kept_clearance) return moved;
        return nearest_site + scaled(unitOf(moved - nearest_site), kept_clearance);
    }

    /// Finds where each line runs on past its regions.
    fn findBetween(self: *const Tracer, lanes: *const SiteLanes) void {
        const dividers = self.dividers;
        for (dividers.lines[0..dividers.line_count]) |*line| line.between = .{ 0, line.count - 1 };
        // A line's end can only be judged after the line it joins, so the longest chain takes a round for each.
        for (0..dividers.line_count) |_| {
            for (dividers.lines[0..dividers.line_count]) |*line| {
                if (!line.is_loop) line.between = self.shortened(lanes, line.*);
            }
        }
    }

    /// `line`'s `between`, moved in from each end that no line shows at to the first point with its regions either side.
    fn shortened(self: *const Tracer, lanes: *const SiteLanes, line: Line) ?[2]u16 {
        var between = line.between orelse return null;
        for (line.joins, 0..) |join, end| {
            if (join) |point| {
                if (self.isShownAt(point)) continue;
            }
            while (!self.isBetween(lanes, line.start + between[end])) {
                if (between[0] == between[1]) return null;
                if (end == 0) between[0] += 1 else between[1] -= 1;
            }
        }
        return between;
    }

    fn isShownAt(self: *const Tracer, point: u16) bool {
        for (self.dividers.lines[0..self.dividers.line_count]) |line| {
            if (point < line.start or point >= line.start + line.count) continue;
            const between = line.between orelse return false;
            return point >= line.start + between[0] and point <= line.start + between[1];
        }
        return false;
    }

    /// Whether the nearest sites either side lie about opposite each other, rather than both behind the line.
    fn isBetween(self: *const Tracer, lanes: *const SiteLanes, point: usize) bool {
        const place = self.dividers.points[point];
        const slots = self.point_slots[point];
        const to_left = lanes.nearest(slots[0], place) - place;
        const to_right = lanes.nearest(slots[1], place) - place;
        return @reduce(.Add, to_left * to_right) <= BETWEEN_COSINE * lengthOf(to_left) * lengthOf(to_right);
    }
};

/// The sites slot by slot, for finding the nearest LANE_COUNT at a time; settling does little else.
const SiteLanes = struct {
    x: [lane_group_count][LANE_COUNT]f32,
    y: [lane_group_count][LANE_COUNT]f32,
    /// Where each slot's lanes start, and then where the last's end.
    starts: [MAX_REGIONS + 1]usize,

    /// A slot's last lanes can go unfilled.
    const lane_group_count = MAX_SITES / LANE_COUNT + MAX_REGIONS;

    fn init(sites: []const Site) SiteLanes {
        var lanes: SiteLanes = .{ .x = @splat(@splat(FAR_OFF)), .y = @splat(@splat(FAR_OFF)), .starts = undefined };
        var group: usize = 0;
        for (lanes.starts[0..MAX_REGIONS], 0..) |*start, slot| {
            start.* = group;
            var lane: usize = 0;
            for (sites) |site| {
                if (site.slot != slot) continue;
                lanes.x[group][lane] = site.place[0];
                lanes.y[group][lane] = site.place[1];
                lane += 1;
                if (lane < LANE_COUNT) continue;
                lane = 0;
                group += 1;
            }
            if (lane > 0) group += 1;
        }
        lanes.starts[MAX_REGIONS] = group;
        return lanes;
    }

    /// The nearest to `place` of the sites of `slot`, which has at least one.
    fn nearest(self: *const SiteLanes, slot: u8, place: Vector) Vector {
        const place_x: Lanes = @splat(place[0]);
        const place_y: Lanes = @splat(place[1]);
        var best_squares: Lanes = @splat(std.math.inf(f32));
        var best_x: Lanes = @splat(FAR_OFF);
        var best_y: Lanes = @splat(FAR_OFF);
        const start = self.starts[slot];
        const end = self.starts[slot + 1];
        for (self.x[start..end], self.y[start..end]) |group_x, group_y| {
            const x: Lanes = group_x;
            const y: Lanes = group_y;
            const squares = (x - place_x) * (x - place_x) + (y - place_y) * (y - place_y);
            const is_nearer = squares < best_squares;
            best_squares = @select(f32, is_nearer, squares, best_squares);
            best_x = @select(f32, is_nearer, x, best_x);
            best_y = @select(f32, is_nearer, y, best_y);
        }
        const squares: [LANE_COUNT]f32 = best_squares;
        const lane = std.mem.findMin(f32, &squares);
        const xs: [LANE_COUNT]f32 = best_x;
        const ys: [LANE_COUNT]f32 = best_y;
        return .{ xs[lane], ys[lane] };
    }
};

fn keyOf(kind: Spot.Kind, cell: Cell) Spot.Key {
    return .{ .kind = kind, .column = @intCast(cell[0]), .row = @intCast(cell[1]) };
}

/// The square's top left corner.
fn placeOf(cell: Cell) Vector {
    return scaled(@floatFromInt(cell), CELL_SIZE);
}

fn scaled(vector: Vector, factor: f32) Vector {
    return vector * @as(Vector, @splat(factor));
}

fn lengthOf(vector: Vector) f32 {
    return @sqrt(@reduce(.Add, vector * vector));
}

/// A quarter turn clockwise, as rows run down.
fn rightOf(direction: Vector) Vector {
    return .{ -direction[1], direction[0] };
}

/// No length for no direction.
fn unitOf(vector: Vector) Vector {
    const length = lengthOf(vector);
    return if (length > 0) scaled(vector, 1 / length) else vector;
}

const testing = std.testing;

/// A row of systems a gate apart, going right from `x`,`y`.
fn addRow(sites: []Site, x: f32, y: f32, slot: u8) void {
    for (sites, 0..) |*site, index| site.* = .{ .place = .{ x + 65 * @as(f32, @floatFromInt(index)), y }, .slot = slot };
}

/// The least distance from any line to any of `sites`, sampled along the curves.
fn closestApproach(dividers: *const Dividers, sites: []const Site) f32 {
    var closest = std.math.inf(f32);
    for (dividers.lines[0..dividers.line_count]) |line| {
        for (0..line.spanCount() * 4 + 1) |quarter| {
            const place = dividers.placeAt(line, @as(f32, @floatFromInt(quarter)) / 4);
            for (sites) |site| closest = @min(closest, lengthOf(site.place - place));
        }
    }
    return closest;
}

test "no sites, or those of one region, make no line" {
    var dividers: Dividers = .{};
    dividers.trace(&.{});
    try testing.expectEqual(0, dividers.line_count);
    var sites: [10]Site = undefined;
    addRow(&sites, 0, 0, 0);
    dividers.trace(&sites);
    try testing.expectEqual(0, dividers.line_count);
}

test "a line between two rows runs straight down the middle, and off the map both ways" {
    var sites: [20]Site = undefined;
    addRow(sites[0..10], 0, 0, 0);
    addRow(sites[10..], 0, 140, 1);
    var dividers: Dividers = .{};
    dividers.trace(&sites);
    try testing.expectEqual(1, dividers.line_count);
    const line = dividers.lines[0];
    try testing.expect(!line.is_loop);
    for (dividers.points[0..dividers.point_count]) |point| try testing.expectApproxEqAbs(70, point[1], 0.5);
    const first_run = dividers.runOff(line, 0).?;
    const last_run = dividers.runOff(line, 1).?;
    try testing.expect(@min(first_run[1][0], last_run[1][0]) < -90_000);
    try testing.expect(@max(first_run[1][0], last_run[1][0]) > 90_000);
}

test "a line is all there between two rows, and gone soon after it passes their ends" {
    var sites: [20]Site = undefined;
    addRow(sites[0..10], 0, 0, 0);
    addRow(sites[10..], 0, 140, 1);
    var dividers: Dividers = .{};
    dividers.trace(&sites);
    const line = dividers.lines[0];
    for (0..line.count) |index| {
        const progress: f32 = @floatFromInt(index);
        const x = dividers.placeAt(line, progress)[0];
        const past = @max(-x, x - 585);
        if (past <= 0) try testing.expectEqual(1, line.presenceAt(progress));
        if (past > 200) try testing.expectEqual(0, line.presenceAt(progress));
    }
}

test "a line rounds the end of a row, far from its last system where there's room" {
    // As a row reaching over the corner of the next region.
    var sites: [30]Site = undefined;
    addRow(sites[0..10], 0, 0, 0);
    addRow(sites[10..20], -100, 140, 1);
    addRow(sites[20..], -900, -200, 1);
    var dividers: Dividers = .{};
    dividers.trace(&sites);
    try testing.expect(closestApproach(&dividers, &sites) > 60);
}

test "where three regions meet, one line runs through and another ends on it" {
    var sites: [30]Site = undefined;
    addRow(sites[0..10], 0, 0, 0);
    addRow(sites[10..20], -400, 300, 1);
    addRow(sites[20..], 400, 300, 2);
    var dividers: Dividers = .{};
    dividers.trace(&sites);
    try testing.expectEqual(2, dividers.line_count);
    var join_count: usize = 0;
    for (dividers.lines[0..dividers.line_count]) |line| {
        for (line.joins, [_]usize{ line.start, line.start + line.count - 1 }, 0..) |join, own, end| {
            const joined = join orelse continue;
            join_count += 1;
            try testing.expectEqual(dividers.points[joined], dividers.points[own]);
            try testing.expectEqual(null, dividers.runOff(line, end));
            // It doesn't fade where another line carries on from it.
            try testing.expectEqual(1, line.presenceAt(@floatFromInt(own - line.start)));
        }
    }
    try testing.expectEqual(1, join_count);
}

test "a line round a system cut off from its region never fades" {
    const line: Line = .{ .start = 0, .count = 8, .is_loop = true };
    try testing.expectEqual(1, line.presenceAt(0));
    try testing.expectEqual(1, line.presenceAt(8));
}

test "a system cut off from its region gets a loop round it, with no loose end" {
    var sites: [61]Site = undefined;
    for (0..6) |row| addRow(sites[row * 10 ..][0..10], 0, 65 * @as(f32, @floatFromInt(row)) + @as(f32, if (row < 3) 0 else 200), 0);
    sites[60] = .{ .place = .{ 300, 230 }, .slot = 1 };
    var dividers: Dividers = .{};
    dividers.trace(&sites);
    try testing.expectEqual(1, dividers.line_count);
    const line = dividers.lines[0];
    try testing.expect(line.is_loop);
    try testing.expectEqual(line.count, line.spanCount());
    try testing.expectEqual(null, dividers.runOff(line, 0));
    try testing.expectEqual(dividers.placeAt(line, 0), dividers.placeAt(line, @floatFromInt(line.count)));
}

test "a curve passes through its line's points" {
    var dividers: Dividers = .{};
    dividers.points[0..3].* = .{ .{ 0, 0 }, .{ 60, 10 }, .{ 120, 80 } };
    const line: Line = .{ .start = 0, .count = 3, .is_loop = false };
    for (dividers.points[0..3], 0..) |point, index| try testing.expectEqual(point, dividers.placeAt(line, @floatFromInt(index)));
}

test "the nearest site is found in any lane, and only in its own slot" {
    var sites: [21]Site = undefined;
    addRow(sites[0..11], 0, 0, 0);
    addRow(sites[11..], 0, 100, 2);
    const lanes: SiteLanes = .init(&sites);
    for (sites) |site| try testing.expectEqual(site.place, lanes.nearest(site.slot, site.place + Vector{ 5, 5 }));
}
