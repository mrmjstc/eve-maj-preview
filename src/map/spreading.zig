//! Spreads the systems of regions shown together evenly over the whole map, each region in a part of its own, with few gates crossing; no I/O.
const std = @import("std");
const packing = @import("packing.zig");

const MAX_REGIONS = packing.MAX_REGIONS;

/// As many as a Layout holds, in whole lanes.
pub const MAX_SYSTEMS = 1208;
/// As many as a Layout holds, in whole lanes.
pub const MAX_GATES = 2288;
/// Width to height of the map the systems are spread for, near the Map Panel's default; other shapes stretch it, so resizing never moves systems about.
const ASPECT_RATIO: f32 = 1.4;
/// The part of the map's width and height left free in its top right corner, where the panel's cards float.
const CARD_CORNER: Vector = .{ 0.26, 0.12 };
/// The part left free in its bottom left corner, where the legend does.
const LEGEND_CORNER: Vector = .{ 0.18, 0.09 };
/// Between a system and the edge of its region's part, in the lengths below.
const REGION_INSET: f32 = 0.45;
/// So the same regions always give the same map.
const SEED = 1;

const LANE_COUNT = 8;
/// Where what isn't on the map is kept: too far for anything to push against or cross.
const FAR_OFF: f32 = 1e6;
/// Keeps the cost of two things in one place finite.
const LEAST_SQUARES: f32 = 1e-3;
/// In place of 0, which nothing can be divided by and which has no logarithm.
const TINY: f32 = 1e-6;

/// What a gate costs per squared length; every length is in units of the map's side per system, about the space between two of them.
const LENGTH_COST: f32 = 0.35;
/// What a system costs for sitting near a gate it isn't on.
const BESIDE_COST: f32 = 0.12;
/// How near that starts.
const BESIDE_REACH: f32 = 0.75;
/// What a system costs for sitting near the map's edge.
const EDGE_COST: f32 = 0.6;
/// Low enough to go through a crossing on the way to a better place.
const UNTANGLING: Costs = .{ .crossing = 40, .turn = 4, .slant = 0, .narrow = 0 };
/// A crossing is only worth it to free a system stuck in a crowd.
const SETTLING: Costs = .{ .crossing = 120, .turn = 4, .slant = 5, .narrow = 10 };
/// The cosine of 30 degrees, the angle under which two gates leaving a system are hard to tell apart.
const NARROW_COSINE: f32 = 0.866;

/// The whole map is laid out up to this many times, for the fewest crossings.
const MAX_TRIES = 4;
/// How many systems to lay out over all those tries, so a large map gets fewer of them.
const TRIED_SYSTEMS = 1000;
/// The junctions are untangled this many times in each, for the best.
const UNTANGLE_TRIES = 3;
const UNTANGLE_ROUNDS = 250;
/// The cost a move may add while untangling, about.
const UNTANGLE_HEAT: Falling = .{ .first = 6, .last = 0.06 };
/// How far a junction moves at random while untangling, in map widths: up to half at first, to get clear of the tangle it starts in.
const UNTANGLE_STEP: Falling = .{ .first = 0.5, .last = 0.025 };
/// The systems grow by this much between two rounds of settling while they unfold.
const UNFOLD_GROWTH: f32 = 1.3;
const UNFOLD_DRIFT_ROUNDS = 8;
const UNFOLD_SETTLE_ROUNDS = 25;
/// From the space between two systems, as those just unfolded still need room, to a fifth of it.
const UNFOLD_STEP: Falling = .{ .first = 1, .last = 0.2 };
/// How often everything drifts apart and settles once all is unfolded.
const LOOSENING_COUNT = 4;
const LOOSENING_DRIFT_ROUNDS = 10;
const LOOSENING_SETTLE_ROUNDS = 4;
/// Short all along, as the systems have only drifted from where they last settled.
const LOOSENING_STEP: Falling = .{ .first = 0.5, .last = 0.3 };
const FINAL_SETTLE_ROUNDS = 60;
/// Far enough at first to change places with a neighbour, then fine enough to even out the space between them.
const FINAL_STEP: Falling = .{ .first = 1.5, .last = 0.05 };
/// A pushed system moves at least this share of its step; the rest is random, so a move that fails one round may work the next.
const PUSHED_SHARE: f32 = 0.3;
/// How near a system hops to those it's linked to; up to HOP_SPARE further at random.
const NEAREST_HOP: f32 = 0.3;
const HOP_SPARE: f32 = 1.4;
/// The furthest a system drifts in one round.
const DRIFT_STEP: f32 = 0.3;
/// How far it drifts for how hard it's pushed, up to DRIFT_STEP.
const DRIFT_GAIN: f32 = 0.15;
/// What's left of a drift after each try that would cross more gates.
const DRIFT_SHRINK: f32 = 0.4;
/// Added to the squared distance of what pushes a system, so one almost on top of it doesn't drown out the rest.
const CROWDING_SOFTENING: f32 = 0.6;
/// A dead end is tried up to the space between two systems from its root, and by halves down to this in a crowd.
const NEAREST_DEAD_END: f32 = 5e-3;
/// How far a bow's tip is first tried from the line between its ends, as a share of that line's length.
const WIDEST_BOW: f32 = 0.5;
/// Below this it runs straight.
const NARROWEST_BOW: f32 = 1e-3;
/// What's left of a bow after each try with a system inside.
const BOW_SHRINK: f32 = 0.7;
/// How much of the widest clear bow is used, as the tip of that one could touch another system.
const BOW_SHARE: f32 = 0.6;
/// Of the grid that stands for the space systems should fill.
const GRID_COLUMNS = 32;
const GRID_ROWS = 24;
const GRID_SQUARES = GRID_COLUMNS * GRID_ROWS;
/// The regions' parts are sized and centred over this many rounds, the centring in the first of them.
const DIVIDE_ROUNDS = 400;
const CENTERING_ROUNDS = 60;
/// The weight a part gains each round for each system it has no room for.
const WEIGHT_GAIN: f32 = 0.3;
/// How much of the way to the middle of its part a centre moves each round.
const CENTERING_SHARE: f32 = 0.1;

/// A place or direction on the map.
const Vector = @Vector(2, f32);
const Lanes = @Vector(LANE_COUNT, f32);
comptime {
    std.debug.assert(MAX_SYSTEMS % LANE_COUNT == 0 and MAX_GATES % LANE_COUNT == 0 and GRID_SQUARES % LANE_COUNT == 0);
}

/// The systems to spread and the gates among them.
pub const Network = struct {
    system_count: usize = 0,
    /// Where each system starts, as shares of the map's width and height.
    starts: [MAX_SYSTEMS]Vector = undefined,
    /// Each system's region, by its place in those shown; for a system past them, that of the region it sits beside.
    homes: [MAX_SYSTEMS]u8 = undefined,
    /// Each has at least one system.
    region_count: usize = 0,
    gate_count: usize = 0,
    /// By place in `starts`; no pair twice.
    gates: [MAX_GATES][2]u16 = undefined,
};

/// A map once spread.
pub const Spread = struct {
    /// Which systems it's of, as Layout.spreadKey gives it.
    key: u64,
    system_count: usize,
    /// Each system's place, as shares of the map's width and height, in the order of its Network.
    places: [MAX_SYSTEMS]Vector,
};

/// What a system's place costs for how its gates run.
const Costs = struct {
    /// For each gate crossed.
    crossing: f32,
    /// For a gate at right angles to the way it runs on EVE's map; twice this for one turned right round.
    turn: f32,
    /// For a gate halfway between level and upright.
    slant: f32,
    /// For two gates leaving a system the same way, falling to 0 at NARROW_COSINE.
    narrow: f32,
};

/// Falls from `first` to `last` over some rounds, by the same factor each.
const Falling = struct {
    first: f32,
    last: f32,

    /// `progress`: 0 at the first round, nearly 1 at the last.
    fn valueAt(self: Falling, progress: f32) f32 {
        return self.first * std.math.pow(f32, self.last / self.first, progress);
    }
};

const Link = struct {
    /// The system it leads to.
    slot: u16,
    /// The way there on EVE's map, of length 1.
    heading: Vector,
    /// How many gates it stands for, while the systems along it are folded away.
    span: f32,
    /// Its place in Spreader.lines; undefined until traceLines.
    line: u16 = undefined,
};

/// How a system folded away, to put it back.
const Fold = struct {
    first: Link,
    /// Null for a dead end.
    second: ?Link = null,
    /// The systems either side were already linked, so it goes back beside that link rather than along it.
    is_beside: bool = false,
};

const Places = struct {
    /// By slot; FAR_OFF for what isn't on the map.
    x: [MAX_SYSTEMS]f32 = @splat(FAR_OFF),
    y: [MAX_SYSTEMS]f32 = @splat(FAR_OFF),
};

const Lines = struct {
    first_x: [MAX_GATES]f32 = @splat(FAR_OFF),
    first_y: [MAX_GATES]f32 = @splat(FAR_OFF),
    second_x: [MAX_GATES]f32 = @splat(FAR_OFF),
    second_y: [MAX_GATES]f32 = @splat(FAR_OFF),

    fn set(self: *Lines, line: usize, first: Vector, second: Vector) void {
        self.first_x[line] = first[0];
        self.first_y[line] = first[1];
        self.second_x[line] = second[0];
        self.second_y[line] = second[1];
    }
};

/// A place belongs to the region with the least squared distance to its centre, less its weight, so every region's part is convex.
const Parts = struct {
    count: usize,
    centers: [MAX_REGIONS]Vector = @splat(@splat(0)),
    weights: [MAX_REGIONS]f32 = @splat(0),

    fn partAt(self: *const Parts, place: Vector) usize {
        var best: usize = 0;
        var best_power = std.math.inf(f32);
        for (self.centers[0..self.count], self.weights[0..self.count], 0..) |center, weight, part| {
            const power = squaresOf(place - center) - weight;
            if (power >= best_power) continue;
            best = part;
            best_power = power;
        }
        return best;
    }
};

/// Working memory for spreading one network at a time; too large for a stack.
pub const Spreader = struct {
    size: Vector,
    parts: Parts,
    /// The systems on the map: the junctions, then those unfolded so far.
    slot_count: usize,
    /// Each slot's place in the network: the junctions first, then the rest in the order they unfold.
    systems: [MAX_SYSTEMS]u16,
    homes: [MAX_SYSTEMS]u8,
    /// Where each slot's system starts.
    origins: [MAX_SYSTEMS]Vector,
    places: Places,
    /// How many systems each stands for, itself included, while the others are folded into it.
    masses: [MAX_SYSTEMS]f32,
    /// Of the room its mass needs; 0 for what isn't on the map.
    radii: [MAX_SYSTEMS]f32,
    /// Where each slot's links start in `links`, with room for all its gates.
    link_starts: [MAX_SYSTEMS + 1]u16,
    link_counts: [MAX_SYSTEMS]u16,
    links: [2 * MAX_GATES]Link,
    folds: [MAX_SYSTEMS]Fold,
    /// The links as drawn; those of a system being moved are FAR_OFF.
    lines: Lines,
    line_count: usize,
    grid: struct { x: [GRID_SQUARES]f32, y: [GRID_SQUARES]f32, masses: [GRID_SQUARES]f32 },
    forces: [MAX_SYSTEMS]Vector,
    /// Where the junctions start each try at untangling, and the best try's places.
    starts: Places,
    best: Places,
    random_state: std.Random.DefaultPrng,

    /// Sets the first `network.system_count` of `places`, as Spread.places; slow, so not for the main thread.
    pub fn spread(self: *Spreader, network: *const Network, places: *[MAX_SYSTEMS]Vector) void {
        self.random_state = .init(SEED);
        self.size = mapSize(network.system_count);
        self.divide(network);
        const junction_count = self.sortSlots(network);
        var fewest = std.math.inf(f32);
        for (0..std.math.clamp(TRIED_SYSTEMS / network.system_count, 1, MAX_TRIES)) |_| {
            self.layOut(network, junction_count);
            const crossing_count = self.crossingTotal();
            if (crossing_count >= fewest) continue;
            fewest = crossing_count;
            for (self.systems[0..self.slot_count], 0..) |system, slot| places[system] = self.placeOf(slot) / self.size;
            if (fewest == 0) return;
        }
    }

    fn layOut(self: *Spreader, network: *const Network, junction_count: usize) void {
        self.load(network);
        while (self.slot_count > junction_count) {
            self.slot_count -= 1;
            self.fold(self.slot_count);
        }
        self.traceLines();
        self.untangle();
        self.unfoldAll(network.system_count);
    }

    /// Gives each region a part as large as its systems need, near where it starts.
    fn divide(self: *Spreader, network: *const Network) void {
        self.parts = .{ .count = network.region_count };
        var wanted: [MAX_REGIONS]f32 = @splat(0);
        for (network.starts[0..network.system_count], network.homes[0..network.system_count]) |start, home| {
            wanted[home] += 1;
            self.parts.centers[home] += start * self.size;
        }
        for (self.parts.centers[0..self.parts.count], wanted[0..self.parts.count]) |*center, count| center.* /= @splat(count);

        self.layGrid(@floatFromInt(network.system_count));
        for (0..DIVIDE_ROUNDS) |round| {
            var held: [MAX_REGIONS]f32 = @splat(0);
            var middles: [MAX_REGIONS]Vector = @splat(@splat(0));
            for (self.grid.x, self.grid.y, self.grid.masses) |x, y, mass| {
                const place: Vector = .{ x, y };
                const part = self.parts.partAt(place);
                held[part] += mass;
                middles[part] += scaled(place, mass);
            }
            for (0..self.parts.count) |part| {
                self.parts.weights[part] += WEIGHT_GAIN * (wanted[part] - held[part]);
                if (round >= CENTERING_ROUNDS or held[part] == 0) continue;
                self.parts.centers[part] += scaled(scaled(middles[part], 1 / held[part]) - self.parts.centers[part], CENTERING_SHARE);
            }
        }
    }

    /// Shares `mass` out evenly over the squares systems may fill.
    fn layGrid(self: *Spreader, mass: f32) void {
        const columns_and_rows: Vector = .{ GRID_COLUMNS, GRID_ROWS };
        var filled_count: f32 = 0;
        for (&self.grid.x, &self.grid.y, &self.grid.masses, 0..) |*x, *y, *square_mass, index| {
            const square: Vector = .{ @floatFromInt(index % GRID_COLUMNS), @floatFromInt(index / GRID_COLUMNS) };
            const place = (square + Vector{ 0.5, 0.5 }) / columns_and_rows * self.size;
            x.* = place[0];
            y.* = place[1];
            square_mass.* = if (@reduce(.And, place == self.keptOnMap(place))) 1 else 0;
            filled_count += square_mass.*;
        }
        for (&self.grid.masses) |*square_mass| square_mass.* *= mass / filled_count;
    }

    /// Folds the network away to find the order systems unfold in, and returns how many junctions are left.
    fn sortSlots(self: *Spreader, network: *const Network) usize {
        for (self.systems[0..network.system_count], 0..) |*system, slot| system.* = @intCast(slot);
        self.load(network);
        var is_folded: std.bit_set.Static(MAX_SYSTEMS) = .empty;
        var junction_count = network.system_count;
        var has_folded = true;
        while (has_folded) {
            has_folded = false;
            for (0..network.system_count) |slot| {
                if (!self.canFold(slot)) continue;
                self.fold(slot);
                is_folded.set(slot);
                junction_count -= 1;
                self.systems[junction_count] = @intCast(slot);
                has_folded = true;
            }
        }
        var next: usize = 0;
        for (0..network.system_count) |slot| {
            if (is_folded.isSet(slot)) continue;
            self.systems[next] = @intCast(slot);
            next += 1;
        }
        return junction_count;
    }

    /// Puts every system in the slot `systems` gives it, at its start, with nothing folded.
    fn load(self: *Spreader, network: *const Network) void {
        self.slot_count = network.system_count;
        self.places = .{};
        self.masses = @splat(1);
        self.radii = @splat(0);
        self.link_counts = @splat(0);
        var slots: [MAX_SYSTEMS]u16 = undefined;
        for (self.systems[0..self.slot_count], 0..) |system, slot| {
            slots[system] = @intCast(slot);
            self.origins[slot] = network.starts[system] * self.size;
        }
        const gates = network.gates[0..network.gate_count];
        for (gates) |gate| {
            for (gate) |system| self.link_counts[slots[system]] += 1;
        }
        self.link_starts[0] = 0;
        for (self.link_counts[0..self.slot_count], 0..) |count, slot| self.link_starts[slot + 1] = self.link_starts[slot] + count;
        self.link_counts = @splat(0);
        for (gates) |gate| self.link(slots[gate[0]], slots[gate[1]], 1);
        for (self.systems[0..self.slot_count], 0..) |system, slot| {
            self.homes[slot] = network.homes[system];
            self.setMass(slot, 1);
            const start = self.keptInPart(self.homes[slot], self.origins[slot]);
            self.places.x[slot] = start[0];
            self.places.y[slot] = start[1];
        }
    }

    /// Whether it's a dead end, or along a chain, and all of that inside its region.
    fn canFold(self: *const Spreader, slot: usize) bool {
        const links = self.linksOf(slot);
        if (links.len == 0 or links.len > 2) return false;
        for (links) |own| {
            if (self.homes[own.slot] != self.homes[slot]) return false;
        }
        return true;
    }

    /// Takes it off the map, leaving its mass with those it's linked to, and a chain's ends linked to each other.
    fn fold(self: *Spreader, slot: usize) void {
        const links = self.linksOf(slot);
        const first = links[0];
        var folded: Fold = .{ .first = first };
        self.unlink(first.slot, slot);
        if (links.len == 2) {
            const second = links[1];
            folded.second = second;
            folded.is_beside = self.linkIndex(first.slot, second.slot) != null;
            self.unlink(second.slot, slot);
            if (!folded.is_beside) self.link(first.slot, second.slot, first.span + second.span);
        }
        self.shiftMass(slot, folded, 1);
        self.folds[slot] = folded;
        self.link_counts[slot] = 0;
        self.radii[slot] = 0;
        self.places.x[slot] = FAR_OFF;
        self.places.y[slot] = FAR_OFF;
    }

    /// Adds the mass of `slot` to those `folded` names when `direction` is 1, and takes it back when -1.
    fn shiftMass(self: *Spreader, slot: usize, folded: Fold, direction: f32) void {
        const mass = direction * self.masses[slot];
        const second = folded.second orelse return self.setMass(folded.first.slot, self.masses[folded.first.slot] + mass);
        for ([_]usize{ folded.first.slot, second.slot }) |end| self.setMass(end, self.masses[end] + mass / 2);
    }

    fn setMass(self: *Spreader, slot: usize, mass: f32) void {
        self.masses[slot] = mass;
        self.radii[slot] = @sqrt(mass) / 2;
    }

    fn linksOf(self: *const Spreader, slot: usize) []const Link {
        return self.links[self.link_starts[slot]..][0..self.link_counts[slot]];
    }

    fn link(self: *Spreader, first: usize, second: usize, span: f32) void {
        const heading = unitOf(self.origins[second] - self.origins[first]);
        self.addLink(first, .{ .slot = @intCast(second), .heading = heading, .span = span });
        self.addLink(second, .{ .slot = @intCast(first), .heading = -heading, .span = span });
    }

    fn addLink(self: *Spreader, slot: usize, added: Link) void {
        self.links[self.link_starts[slot] + self.link_counts[slot]] = added;
        self.link_counts[slot] += 1;
    }

    /// The place in `links` of the link from `slot` to `other`.
    fn linkIndex(self: *const Spreader, slot: usize, other: usize) ?usize {
        for (self.linksOf(slot), self.link_starts[slot]..) |own, index| {
            if (own.slot == other) return index;
        }
        return null;
    }

    /// Drops the link from `slot` to `other`, but not the one back.
    fn unlink(self: *Spreader, slot: usize, other: usize) void {
        const dropped = self.linkIndex(slot, other) orelse return;
        self.link_counts[slot] -= 1;
        self.links[dropped] = self.links[self.link_starts[slot] + self.link_counts[slot]];
    }

    fn placeOf(self: *const Spreader, slot: usize) Vector {
        return .{ self.places.x[slot], self.places.y[slot] };
    }

    fn setPlace(self: *Spreader, slot: usize, place: Vector) void {
        self.places.x[slot] = place[0];
        self.places.y[slot] = place[1];
        for (self.linksOf(slot)) |own| self.lines.set(own.line, place, self.placeOf(own.slot));
    }

    /// Takes it and its lines out of the way of trying it elsewhere, until setPlace.
    fn lift(self: *Spreader, slot: usize) void {
        self.places.x[slot] = FAR_OFF;
        self.places.y[slot] = FAR_OFF;
        for (self.linksOf(slot)) |own| self.lines.set(own.line, @splat(FAR_OFF), @splat(FAR_OFF));
    }

    /// Gives each link its line, and draws them.
    fn traceLines(self: *Spreader) void {
        self.lines = .{};
        self.line_count = 0;
        for (0..self.slot_count) |slot| {
            for (self.links[self.link_starts[slot]..][0..self.link_counts[slot]]) |*own| {
                if (own.slot < slot) continue;
                const back = self.linkIndex(own.slot, slot) orelse continue;
                own.line = @intCast(self.line_count);
                self.links[back].line = own.line;
                self.lines.set(own.line, self.placeOf(slot), self.placeOf(own.slot));
                self.line_count += 1;
            }
        }
    }

    /// Moves the junctions about freely, cooling down until they stay put, a few times over.
    fn untangle(self: *Spreader) void {
        self.starts = self.places;
        self.best = self.places;
        var fewest = std.math.inf(f32);
        for (0..UNTANGLE_TRIES) |_| {
            self.usePlaces(&self.starts);
            for (0..UNTANGLE_ROUNDS) |round| {
                const progress = @as(f32, @floatFromInt(round)) / UNTANGLE_ROUNDS;
                const heat = UNTANGLE_HEAT.valueAt(progress);
                const step = self.size[0] * UNTANGLE_STEP.valueAt(progress);
                for (0..self.slot_count) |slot| self.shake(slot, heat, step);
            }
            const crossing_count = self.crossingTotal();
            if (crossing_count >= fewest) continue;
            fewest = crossing_count;
            self.best = self.places;
        }
        self.usePlaces(&self.best);
    }

    fn usePlaces(self: *Spreader, places: *const Places) void {
        self.places = places.*;
        for (0..self.slot_count) |slot| self.setPlace(slot, self.placeOf(slot));
    }

    /// Tries it in a few places up to `step` away, taking a worse one now and then while there's `heat`.
    fn shake(self: *Spreader, slot: usize, heat: f32, step: f32) void {
        const random = self.random_state.random();
        var place = self.placeOf(slot);
        self.lift(slot);
        var cost = self.costAt(slot, place, UNTANGLING);
        for (0..4) |attempt| {
            // The last is near the middle of those it's linked to, which a tangle may keep it far from.
            const wanted = if (attempt < 3) place + self.randomStep(step * @sqrt(random.float(f32))) else self.linkedMiddle(slot, place) + self.randomStep(2 * self.radii[slot] * random.float(f32));
            const tried = self.keptInPart(self.homes[slot], wanted);
            const tried_cost = self.costAt(slot, tried, UNTANGLING);
            if (tried_cost - cost >= -heat * @log(@max(TINY, random.float(f32)))) continue;
            place = tried;
            cost = tried_cost;
        }
        self.setPlace(slot, place);
    }

    fn randomStep(self: *Spreader, length: f32) Vector {
        const angle = self.random_state.random().float(f32) * 2 * std.math.pi;
        return .{ length * @cos(angle), length * @sin(angle) };
    }

    fn randomHop(self: *Spreader) Vector {
        return self.randomStep(NEAREST_HOP + HOP_SPARE * self.random_state.random().float(f32));
    }

    /// `alone` for a system with no links.
    fn linkedMiddle(self: *const Spreader, slot: usize, alone: Vector) Vector {
        const links = self.linksOf(slot);
        if (links.len == 0) return alone;
        var sum: Vector = @splat(0);
        for (links) |own| sum += self.placeOf(own.slot);
        return sum / @as(Vector, @splat(@floatFromInt(links.len)));
    }

    /// Puts the folded systems back a few at a time, giving them room as they come.
    fn unfoldAll(self: *Spreader, system_count: usize) void {
        var stage_end = UNFOLD_GROWTH * @as(f32, @floatFromInt(self.slot_count));
        while (self.slot_count < system_count) {
            self.unfold(self.slot_count);
            self.slot_count += 1;
            if (@as(f32, @floatFromInt(self.slot_count)) < stage_end) continue;
            self.drift(UNFOLD_DRIFT_ROUNDS);
            self.settle(UNFOLD_SETTLE_ROUNDS, UNFOLD_STEP);
            stage_end *= UNFOLD_GROWTH;
        }
        for (0..LOOSENING_COUNT) |_| {
            self.drift(LOOSENING_DRIFT_ROUNDS);
            self.settle(LOOSENING_SETTLE_ROUNDS, LOOSENING_STEP);
        }
        self.settle(FINAL_SETTLE_ROUNDS, FINAL_STEP);
    }

    fn unfold(self: *Spreader, slot: usize) void {
        const folded = self.folds[slot];
        const mass = self.masses[slot];
        self.shiftMass(slot, folded, -1);
        const second = folded.second orelse {
            const place = self.roomiestBeside(folded.first.slot);
            self.setMass(slot, mass);
            self.join(slot, folded.first, self.newLine());
            return self.setPlace(slot, place);
        };
        const from = self.placeOf(folded.first.slot);
        const to = self.placeOf(second.slot);
        var place = from + scaled(to - from, folded.first.span / (folded.first.span + second.span));
        var line: ?u16 = null;
        if (folded.is_beside) {
            place += self.roomiestBow(folded.first.slot, second.slot, place);
        } else if (self.linkIndex(folded.first.slot, second.slot)) |along| {
            line = self.links[along].line;
            self.unlink(folded.first.slot, second.slot);
            self.unlink(second.slot, folded.first.slot);
        }
        self.setMass(slot, mass);
        self.join(slot, folded.first, line orelse self.newLine());
        self.join(slot, second, self.newLine());
        self.setPlace(slot, place);
    }

    /// Links `slot` with the system `end` names, by `line`.
    fn join(self: *Spreader, slot: usize, end: Link, line: u16) void {
        self.addLink(slot, .{ .slot = end.slot, .heading = end.heading, .span = end.span, .line = line });
        self.addLink(end.slot, .{ .slot = @intCast(slot), .heading = -end.heading, .span = end.span, .line = line });
    }

    fn newLine(self: *Spreader) u16 {
        self.line_count += 1;
        return @intCast(self.line_count - 1);
    }

    /// Near `root`, where a dead end has the most room without crossing a line to get there.
    fn roomiestBeside(self: *const Spreader, root: usize) Vector {
        const from = self.placeOf(root);
        const home = self.homes[root];
        // Where every way is blocked, a hair off its root, so the two don't share a place.
        var best = from + Vector{ 1e-3, 1e-3 };
        var best_room: f32 = 0;
        const way_count = 24;
        for (0..way_count) |way| {
            const angle = 2 * std.math.pi * @as(f32, @floatFromInt(way)) / way_count;
            var reach: f32 = 1;
            while (reach > NEAREST_DEAD_END) : (reach /= 2) {
                const place = from + Vector{ reach * @cos(angle), reach * @sin(angle) };
                if (!self.isInPart(home, place)) continue;
                const room = self.roomAt(place);
                if (room <= best_room or self.crossingsOf(from, place) > 0) continue;
                best = place;
                best_room = room;
            }
        }
        return best;
    }

    /// The step from `middle`, on the line between two linked systems, to whichever side has more room for a bow clear of other systems.
    fn roomiestBow(self: *const Spreader, first: usize, second: usize, middle: Vector) Vector {
        const from = self.placeOf(first);
        const to = self.placeOf(second);
        const left: Vector = .{ from[1] - to[1], to[0] - from[0] };
        var best: f32 = 0;
        for ([_]f32{ 1, -1 }) |side| {
            var share: f32 = WIDEST_BOW;
            while (share > NARROWEST_BOW and share > @abs(best)) : (share *= BOW_SHRINK) {
                const tip = middle + scaled(left, side * share);
                if (!self.isInPart(self.homes[first], tip) or self.hasSystemBetween(from, to, tip)) continue;
                best = side * share;
                break;
            }
        }
        return scaled(left, BOW_SHARE * best);
    }

    /// Whether any system but those at the corners is inside the triangle.
    fn hasSystemBetween(self: *const Spreader, first: Vector, second: Vector, third: Vector) bool {
        for (0..self.slot_count) |slot| {
            const place = self.placeOf(slot);
            if (@reduce(.And, place == first) or @reduce(.And, place == second)) continue;
            const turns = [_]f32{ turnOf(first, second, place), turnOf(second, third, place), turnOf(third, first, place) };
            if ((turns[0] >= 0 and turns[1] >= 0 and turns[2] >= 0) or (turns[0] <= 0 and turns[1] <= 0 and turns[2] <= 0)) return true;
        }
        return false;
    }

    /// Everything moves at once from where it's crowded to where it's empty, as charges do in a box that holds the opposite charge evenly.
    fn drift(self: *Spreader, round_count: usize) void {
        for (0..round_count) |_| {
            for (self.forces[0..self.slot_count], 0..) |*force, slot| force.* = self.crowdingAt(self.placeOf(slot));
            for (self.forces[0..self.slot_count], 0..) |force, slot| {
                const from = self.placeOf(slot);
                const length = @max(TINY, lengthOf(force));
                var step = scaled(force, @min(DRIFT_STEP, DRIFT_GAIN * length) / length);
                self.lift(slot);
                const crossing_count = self.crossingsAt(slot, from);
                var place = from;
                for (0..3) |_| {
                    const tried = self.keptInPart(self.homes[slot], from + step);
                    if (self.crossingsAt(slot, tried) <= crossing_count) {
                        place = tried;
                        break;
                    }
                    step = scaled(step, DRIFT_SHRINK);
                }
                self.setPlace(slot, place);
            }
        }
    }

    /// Which way, and how hard, the systems push away from `place` against the space still to fill.
    fn crowdingAt(self: *const Spreader, place: Vector) Vector {
        const softening = lanes(CROWDING_SOFTENING);
        var push_x: Lanes = @splat(0);
        var push_y: Lanes = @splat(0);
        for (0..blockCount(self.slot_count)) |block| {
            const away_x = lanes(place[0]) - laneBlock(&self.places.x, block);
            const away_y = lanes(place[1]) - laneBlock(&self.places.y, block);
            const push = massOf(laneBlock(&self.radii, block)) / (away_x * away_x + away_y * away_y + softening);
            push_x += push * away_x;
            push_y += push * away_y;
        }
        for (0..blockCount(GRID_SQUARES)) |block| {
            const away_x = lanes(place[0]) - laneBlock(&self.grid.x, block);
            const away_y = lanes(place[1]) - laneBlock(&self.grid.y, block);
            const pull = laneBlock(&self.grid.masses, block) / (away_x * away_x + away_y * away_y + softening);
            push_x -= pull * away_x;
            push_y -= pull * away_y;
        }
        return .{ @reduce(.Add, push_x), @reduce(.Add, push_y) };
    }

    /// Moves each system wherever it costs less.
    /// `steps`: how far it looks each round, apart from its hops.
    fn settle(self: *Spreader, round_count: usize, steps: Falling) void {
        const random = self.random_state.random();
        for (0..round_count) |round| {
            const progress = @as(f32, @floatFromInt(round)) / @as(f32, @floatFromInt(round_count));
            const step = steps.valueAt(progress);
            for (0..self.slot_count) |slot| {
                const from = self.placeOf(slot);
                self.lift(slot);
                const push = self.pushAt(slot, from);
                const push_length = @max(TINY, lengthOf(push));
                var tried: [6]Vector = @splat(from);
                tried[0] += scaled(push, @min(step, push_length) / push_length * (PUSHED_SHARE + (1 - PUSHED_SHARE) * random.float(f32)));
                tried[1] += self.randomStep(step * @sqrt(random.float(f32)));
                // The others hop out of a crowd, to beside the systems it's linked to.
                const links = self.linksOf(slot);
                if (links.len > 0) {
                    const own = links[random.uintLessThan(usize, links.len)];
                    const end = self.placeOf(own.slot);
                    const off = @abs(from - end);
                    tried[2] = self.linkedMiddle(slot, from) + self.randomHop();
                    tried[3] = end + self.randomHop();
                    // Where its gate would put it on EVE's map, about a space from the other end.
                    tried[4] = end - scaled(own.heading, (0.8 + 0.6 * random.float(f32)) * @sqrt(own.span));
                    // Straight above, below or beside it, whichever is nearer.
                    tried[5] = if (off[0] < off[1]) .{ end[0], from[1] } else .{ from[0], end[1] };
                }
                var best = from;
                var best_cost = self.costAt(slot, from, SETTLING);
                for (tried) |wanted| {
                    const place = self.keptInPart(self.homes[slot], wanted);
                    const cost = self.costAt(slot, place, SETTLING);
                    if (cost >= best_cost) continue;
                    best = place;
                    best_cost = cost;
                }
                self.setPlace(slot, best);
            }
        }
    }

    /// Which way, and how hard, a lifted system at `place` is pushed: down the slope of closenessAt and of its own links' length cost.
    fn pushAt(self: *const Spreader, slot: usize, place: Vector) Vector {
        var push_x: Lanes = @splat(0);
        var push_y: Lanes = @splat(0);
        for (0..blockCount(self.slot_count)) |block| {
            const away_x = lanes(place[0]) - laneBlock(&self.places.x, block);
            const away_y = lanes(place[1]) - laneBlock(&self.places.y, block);
            const reach = laneBlock(&self.radii, block) + lanes(self.radii[slot]);
            const squares = @max(away_x * away_x + away_y * away_y, lanes(LEAST_SQUARES));
            const push = lanes(2) * reach * reach / (squares * squares);
            push_x += push * away_x;
            push_y += push * away_y;
        }
        var total: Vector = .{ @reduce(.Add, push_x), @reduce(.Add, push_y) };
        for (self.linksOf(slot)) |own| total += scaled(self.placeOf(own.slot) - place, 2 * LENGTH_COST / own.span);
        return total;
    }

    /// What a lifted system costs at `place`: less the more even its room, the shorter and straighter its gates, and the fewer they cross.
    fn costAt(self: *const Spreader, slot: usize, place: Vector, costs: Costs) f32 {
        const radius = self.radii[slot];
        var cost = self.closenessAt(place, radius) + BESIDE_COST * self.besideLines(place, radius);
        for (self.linksOf(slot)) |own| {
            const end = self.placeOf(own.slot);
            const way = unitOf(end - place);
            cost += LENGTH_COST * squaresOf(end - place) / own.span;
            cost += BESIDE_COST * self.besideSystems(place, end);
            cost += costs.turn * (1 - @reduce(.Add, way * own.heading));
            cost += costs.slant * 4 * way[0] * way[0] * way[1] * way[1];
        }
        cost += costs.crossing * self.crossingsAt(slot, place);
        if (costs.narrow > 0) cost += costs.narrow * self.narrowness(slot, place);
        const far_side = self.size - place;
        for ([_]f32{ place[0], place[1], far_side[0], far_side[1] }) |distance| {
            // Some of its room may hang over the edge, so sitting right on it still has a finite cost.
            const room = distance + radius / 2;
            cost += EDGE_COST * radius * radius / @max(LEAST_SQUARES, room * room);
        }
        return cost;
    }

    /// How close the gates of a lifted system at `place` come to others that leave either of their ends.
    fn narrowness(self: *const Spreader, slot: usize, place: Vector) f32 {
        const links = self.linksOf(slot);
        var sum: f32 = 0;
        for (links, 0..) |own, index| {
            const end = self.placeOf(own.slot);
            const way = unitOf(end - place);
            for (links[0..index]) |other| sum += narrownessOf(way, unitOf(self.placeOf(other.slot) - place));
            for (self.linksOf(own.slot)) |next| {
                if (next.slot != slot) sum += narrownessOf(-way, unitOf(self.placeOf(next.slot) - end));
            }
        }
        return sum;
    }

    /// The cost of the other systems being near.
    fn closenessAt(self: *const Spreader, place: Vector, radius: f32) f32 {
        var cost: Lanes = @splat(0);
        for (0..blockCount(self.slot_count)) |block| {
            const away_x = laneBlock(&self.places.x, block) - lanes(place[0]);
            const away_y = laneBlock(&self.places.y, block) - lanes(place[1]);
            const reach = laneBlock(&self.radii, block) + lanes(radius);
            cost += reach * reach / @max(away_x * away_x + away_y * away_y, lanes(LEAST_SQUARES));
        }
        return @reduce(.Add, cost);
    }

    /// The cost of other gates being near.
    fn besideLines(self: *const Spreader, place: Vector, radius: f32) f32 {
        var cost: Lanes = @splat(0);
        for (0..blockCount(self.line_count)) |block| cost += besideCost(self.squaresToLines(block, place), lanes(radius));
        return @reduce(.Add, cost);
    }

    /// The cost of systems being near a gate; the one at `end` adds the same wherever the gate starts.
    fn besideSystems(self: *const Spreader, start: Vector, end: Vector) f32 {
        const along = end - start;
        const length_squares = lanes(@max(TINY, squaresOf(along)));
        var cost: Lanes = @splat(0);
        for (0..blockCount(self.slot_count)) |block| {
            const from_x = laneBlock(&self.places.x, block) - lanes(start[0]);
            const from_y = laneBlock(&self.places.y, block) - lanes(start[1]);
            const progress = clampedShare((from_x * lanes(along[0]) + from_y * lanes(along[1])) / length_squares);
            const away_x = from_x - progress * lanes(along[0]);
            const away_y = from_y - progress * lanes(along[1]);
            cost += besideCost(away_x * away_x + away_y * away_y, laneBlock(&self.radii, block));
        }
        return @reduce(.Add, cost);
    }

    /// From `place` to the nearest point of each line in `block`, squared.
    fn squaresToLines(self: *const Spreader, block: usize, place: Vector) Lanes {
        const first_x = laneBlock(&self.lines.first_x, block);
        const first_y = laneBlock(&self.lines.first_y, block);
        const along_x = laneBlock(&self.lines.second_x, block) - first_x;
        const along_y = laneBlock(&self.lines.second_y, block) - first_y;
        const from_x = lanes(place[0]) - first_x;
        const from_y = lanes(place[1]) - first_y;
        const length_squares = @max(along_x * along_x + along_y * along_y, lanes(TINY));
        const progress = clampedShare((from_x * along_x + from_y * along_y) / length_squares);
        const away_x = from_x - progress * along_x;
        const away_y = from_y - progress * along_y;
        return away_x * away_x + away_y * away_y;
    }

    /// The distance from `place` to the nearest system or gate.
    fn roomAt(self: *const Spreader, place: Vector) f32 {
        var least: Lanes = @splat(std.math.inf(f32));
        for (0..blockCount(self.slot_count)) |block| {
            const away_x = laneBlock(&self.places.x, block) - lanes(place[0]);
            const away_y = laneBlock(&self.places.y, block) - lanes(place[1]);
            least = @min(least, away_x * away_x + away_y * away_y);
        }
        for (0..blockCount(self.line_count)) |block| least = @min(least, self.squaresToLines(block, place));
        return @sqrt(@reduce(.Min, least));
    }

    /// How many lines the gates of a lifted system would cross from `place`.
    fn crossingsAt(self: *const Spreader, slot: usize, place: Vector) f32 {
        var count: f32 = 0;
        for (self.linksOf(slot)) |own| count += self.crossingsOf(place, self.placeOf(own.slot));
        return count;
    }

    /// How many lines the one between two places crosses; those it only shares an end with don't count.
    fn crossingsOf(self: *const Spreader, from: Vector, to: Vector) f32 {
        const along_x = lanes(to[0] - from[0]);
        const along_y = lanes(to[1] - from[1]);
        const none = lanes(0);
        var count: Lanes = none;
        for (0..blockCount(self.line_count)) |block| {
            const first_x = laneBlock(&self.lines.first_x, block);
            const first_y = laneBlock(&self.lines.first_y, block);
            const second_x = laneBlock(&self.lines.second_x, block);
            const second_y = laneBlock(&self.lines.second_y, block);
            const first_side = along_x * (first_y - lanes(from[1])) - along_y * (first_x - lanes(from[0]));
            const second_side = along_x * (second_y - lanes(from[1])) - along_y * (second_x - lanes(from[0]));
            const line_x = second_x - first_x;
            const line_y = second_y - first_y;
            const from_side = line_x * (lanes(from[1]) - first_y) - line_y * (lanes(from[0]) - first_x);
            const to_side = line_x * (lanes(to[1]) - first_y) - line_y * (lanes(to[0]) - first_x);
            count += @select(f32, first_side * second_side < none, @select(f32, from_side * to_side < none, lanes(1), none), none);
        }
        return @reduce(.Add, count);
    }

    /// Twice the crossings there are, as both lines of each count it.
    fn crossingTotal(self: *const Spreader) f32 {
        var total: f32 = 0;
        for (0..self.slot_count) |slot| {
            for (self.linksOf(slot)) |own| {
                if (own.slot > slot) total += self.crossingsOf(self.placeOf(slot), self.placeOf(own.slot));
            }
        }
        return total;
    }

    /// `wanted`, or about the nearest place to it inside the region's part and off the free corners.
    fn keptInPart(self: *const Spreader, home: usize, wanted: Vector) Vector {
        var place = self.keptOnMap(wanted);
        // Each pass can push it back over an edge an earlier one brought it inside.
        for (0..6) |_| {
            var is_inside = true;
            for (0..self.parts.count) |other| {
                if (other == home) continue;
                const excess = self.excessOver(home, other, place) orelse continue;
                place -= excess;
                is_inside = false;
            }
            place = self.keptOnMap(place);
            if (is_inside) break;
        }
        return place;
    }

    fn isInPart(self: *const Spreader, home: usize, place: Vector) bool {
        if (@reduce(.Or, place != self.keptOnMap(place))) return false;
        for (0..self.parts.count) |other| {
            if (other != home and self.excessOver(home, other, place) != null) return false;
        }
        return true;
    }

    /// How far `place` is past the edge of `home` toward `other`, less the room kept along it; null inside.
    fn excessOver(self: *const Spreader, home: usize, other: usize, place: Vector) ?Vector {
        const apart = self.parts.centers[other] - self.parts.centers[home];
        // Two regions can start around the same middle.
        const length = @max(1e-3, lengthOf(apart));
        const unit = scaled(apart, 1 / length);
        const edge = (length * length + self.parts.weights[home] - self.parts.weights[other]) / (2 * length) - REGION_INSET;
        const excess = @reduce(.Add, (place - self.parts.centers[home]) * unit) - edge;
        // Rounding leaves a place just brought to the edge a hair past it.
        return if (excess > 1e-4) scaled(unit, excess) else null;
    }

    /// `wanted`, or about the nearest place to it on the map and off the free corners.
    fn keptOnMap(self: *const Spreader, wanted: Vector) Vector {
        const place = @min(self.size, @max(Vector{ 0, 0 }, wanted));
        const cards: Vector = .{ self.size[0] * (1 - CARD_CORNER[0]), self.size[1] * CARD_CORNER[1] };
        const legend: Vector = .{ self.size[0] * LEGEND_CORNER[0], self.size[1] * (1 - LEGEND_CORNER[1]) };
        // Out of either by whichever of its two sides is nearer.
        if (place[0] > cards[0] and place[1] < cards[1]) {
            return if (place[0] - cards[0] < cards[1] - place[1]) .{ cards[0], place[1] } else .{ place[0], cards[1] };
        }
        if (place[0] < legend[0] and place[1] > legend[1]) {
            return if (legend[0] - place[0] < place[1] - legend[1]) .{ legend[0], place[1] } else .{ place[0], legend[1] };
        }
        return place;
    }
};

/// The map's width and height, in about the space between two of its systems.
pub fn mapSize(system_count: usize) Vector {
    const height = @sqrt(@as(f32, @floatFromInt(system_count)) / ASPECT_RATIO);
    return .{ height * ASPECT_RATIO, height };
}

fn lanes(value: f32) Lanes {
    return @splat(value);
}

/// `values` has a whole number of blocks.
fn laneBlock(values: []const f32, block: usize) Lanes {
    return values[block * LANE_COUNT ..][0..LANE_COUNT].*;
}

/// The blocks holding the first `count` values; the rest of the last one is FAR_OFF.
fn blockCount(count: usize) usize {
    return (count + LANE_COUNT - 1) / LANE_COUNT;
}

/// The mass setMass gave `radius`; 0 for what isn't on the map, unlike `masses`.
fn massOf(radius: Lanes) Lanes {
    return lanes(4) * radius * radius;
}

fn clampedShare(share: Lanes) Lanes {
    return @min(lanes(1), @max(lanes(0), share));
}

/// Nothing from BESIDE_REACH off, and rising fast from there.
fn besideCost(squares: Lanes, radius: Lanes) Lanes {
    const wanted = massOf(radius) / @max(squares, lanes(LEAST_SQUARES));
    return @max(lanes(0), wanted - lanes(1 / (BESIDE_REACH * BESIDE_REACH)));
}

fn scaled(vector: Vector, factor: f32) Vector {
    return vector * @as(Vector, @splat(factor));
}

fn squaresOf(vector: Vector) f32 {
    return @reduce(.Add, vector * vector);
}

fn lengthOf(vector: Vector) f32 {
    return @sqrt(squaresOf(vector));
}

/// For two gates that leave a system along `first` and `second`: 1 for the same way, 0 from NARROW_COSINE off.
fn narrownessOf(first: Vector, second: Vector) f32 {
    return @max(0, @reduce(.Add, first * second) - NARROW_COSINE) / (1 - NARROW_COSINE);
}

/// Of length 1, or 0 when `vector` is.
fn unitOf(vector: Vector) Vector {
    return scaled(vector, 1 / @max(TINY, lengthOf(vector)));
}

/// Above 0 when `point` is on one side of the line from `start` to `end`, below on the other.
fn turnOf(start: Vector, end: Vector, point: Vector) f32 {
    const along = end - start;
    const from = point - start;
    return along[0] * from[1] - along[1] * from[0];
}

const testing = std.testing;

/// Down each of a test ladder's two sides.
const LADDER_LENGTH = 9;
const LADDER_SYSTEMS = 2 * LADDER_LENGTH;

/// A ladder of systems for each region, with a dead end on every rung and one gate to the next ladder, all starting in a jumble.
fn ladders(region_count: usize) Network {
    var network: Network = .{ .region_count = region_count };
    var random_state: std.Random.DefaultPrng = .init(5);
    const random = random_state.random();
    for (0..region_count) |region| {
        const first: u16 = @intCast(network.system_count);
        for (0..LADDER_SYSTEMS + LADDER_LENGTH) |_| {
            network.starts[network.system_count] = .{ (@as(f32, @floatFromInt(region)) + random.float(f32)) / @as(f32, @floatFromInt(region_count)), random.float(f32) };
            network.homes[network.system_count] = @intCast(region);
            network.system_count += 1;
        }
        for (0..LADDER_LENGTH) |index| {
            const rung = first + 2 * @as(u16, @intCast(index));
            addGate(&network, rung, rung + 1);
            addGate(&network, rung, first + LADDER_SYSTEMS + @as(u16, @intCast(index)));
            if (index + 1 == LADDER_LENGTH) break;
            addGate(&network, rung, rung + 2);
            addGate(&network, rung + 1, rung + 3);
        }
        if (region > 0) addGate(&network, first, first - LADDER_LENGTH - 1);
    }
    return network;
}

fn addGate(network: *Network, first: u16, second: u16) void {
    network.gates[network.gate_count] = .{ first, second };
    network.gate_count += 1;
}

fn testSpreader() !*Spreader {
    return testing.allocator.create(Spreader);
}

test "gates that can be drawn without crossing end up that way from a jumble" {
    const spreader = try testSpreader();
    defer testing.allocator.destroy(spreader);
    const network = ladders(1);
    var places: [MAX_SYSTEMS]Vector = undefined;
    spreader.spread(&network, &places);
    try testing.expectEqual(0, spreader.crossingTotal());
    try testing.expectEqual(network.system_count, spreader.slot_count);
    try testing.expectEqual(network.gate_count, spreader.line_count);
}

test "each region keeps to its own part of the map, off the free corners" {
    const spreader = try testSpreader();
    defer testing.allocator.destroy(spreader);
    const network = ladders(3);
    var places: [MAX_SYSTEMS]Vector = undefined;
    spreader.spread(&network, &places);
    for (places[0..network.system_count], network.homes[0..network.system_count]) |share, home| {
        const place = share * spreader.size;
        try testing.expectEqual(home, spreader.parts.partAt(place));
        try testing.expect(share[0] < 1 - CARD_CORNER[0] + 0.001 or share[1] > CARD_CORNER[1] - 0.001);
        try testing.expect(share[0] > LEGEND_CORNER[0] - 0.001 or share[1] < 1 - LEGEND_CORNER[1] + 0.001);
        try testing.expect(@reduce(.And, share >= Vector{ 0, 0 }) and @reduce(.And, share <= Vector{ 1, 1 }));
    }
}

test "systems keep apart, and reach near every side of the map" {
    const spreader = try testSpreader();
    defer testing.allocator.destroy(spreader);
    const network = ladders(2);
    var places: [MAX_SYSTEMS]Vector = undefined;
    spreader.spread(&network, &places);
    var low: Vector = @splat(1);
    var high: Vector = @splat(0);
    for (places[0..network.system_count], 0..) |place, index| {
        low = @min(low, place);
        high = @max(high, place);
        for (places[0..index]) |other| try testing.expect(lengthOf((place - other) * spreader.size) > 0.4);
    }
    try testing.expect(@reduce(.And, low < Vector{ 0.1, 0.1 }) and @reduce(.And, high > Vector{ 0.9, 0.9 }));
}

test "gates keep about the way they run on EVE's map" {
    const spreader = try testSpreader();
    defer testing.allocator.destroy(spreader);
    const column_count = 6;
    const row_count = 5;
    var network: Network = .{ .system_count = column_count * row_count, .region_count = 1, .homes = @splat(0) };
    for (0..network.system_count) |index| {
        const column = index % column_count;
        network.starts[index] = .{ @as(f32, @floatFromInt(column)) / column_count, @as(f32, @floatFromInt(index / column_count)) / row_count };
        if (column > 0) addGate(&network, @intCast(index), @intCast(index - 1));
        if (index >= column_count) addGate(&network, @intCast(index), @intCast(index - column_count));
    }
    var places: [MAX_SYSTEMS]Vector = undefined;
    spreader.spread(&network, &places);
    for (network.gates[0..network.gate_count]) |gate| {
        const way = unitOf((places[gate[1]] - places[gate[0]]) * spreader.size);
        const heading = unitOf((network.starts[gate[1]] - network.starts[gate[0]]) * spreader.size);
        try testing.expect(@reduce(.Add, way * heading) > 0.7);
    }
}

test "the same network always gives the same map" {
    const spreader = try testSpreader();
    defer testing.allocator.destroy(spreader);
    const network = ladders(1);
    var places: [MAX_SYSTEMS]Vector = undefined;
    spreader.spread(&network, &places);
    var again: [MAX_SYSTEMS]Vector = undefined;
    spreader.spread(&network, &again);
    try testing.expectEqualSlices(Vector, places[0..network.system_count], again[0..network.system_count]);
}

test "systems with no gates, or only a chain of them, are spread too" {
    const spreader = try testSpreader();
    defer testing.allocator.destroy(spreader);
    var network: Network = .{ .system_count = 12, .region_count = 1, .starts = @splat(.{ 0.5, 0.5 }), .homes = @splat(0) };
    for (0..5) |index| addGate(&network, @intCast(index), @intCast(index + 1));
    var places: [MAX_SYSTEMS]Vector = undefined;
    spreader.spread(&network, &places);
    for (places[0..network.system_count], 0..) |place, index| {
        for (places[0..index]) |other| try testing.expect(lengthOf((place - other) * spreader.size) > 0.4);
    }
}
