//! Spreads characters over a sov timer's constellation, each to the nearest system with room; no I/O.
const std = @import("std");
const universe = @import("universe.zig");
const evestars = @import("evestars.zig");

const SystemIndex = universe.SystemIndex;

/// Past New Eden's largest constellation, of 13 systems.
pub const MAX_SYSTEMS = 16;
/// As many as Eve Stars' targets hold.
pub const MAX_CHARACTERS = evestars.MAX_TARGETS;

pub const Character = struct {
    id: u64,
    /// Null when unknown, which places the character after those with one.
    location: ?SystemIndex,
};

/// The characters sent to one system.
pub const Leg = struct {
    system: SystemIndex,
    /// Into Plan.character_ids.
    start: usize,
    end: usize,
};

/// One leg per system that gets anyone, the timer's system first.
pub const Plan = struct {
    legs: [MAX_SYSTEMS]Leg = undefined,
    leg_count: usize = 0,
    /// In leg order.
    character_ids: [MAX_CHARACTERS]u64 = undefined,

    pub fn slice(self: *const Plan) []const Leg {
        return self.legs[0..self.leg_count];
    }

    pub fn characterIds(self: *const Plan, leg: Leg) []const u64 {
        return self.character_ids[leg.start..leg.end];
    }
};

/// Shares differ by one at most; short of characters, the systems nearest the timer's go first.
pub fn spread(timer_system: SystemIndex, characters: []const Character) Plan {
    const placed = characters[0..@min(characters.len, MAX_CHARACTERS)];
    var systems_buffer: [MAX_SYSTEMS]SystemIndex = undefined;
    const all_systems = systemsByNearness(timer_system, &systems_buffer);
    const systems = all_systems[0..@min(all_systems.len, placed.len)];
    if (systems.len == 0) return .{};

    var jumps: [MAX_SYSTEMS][MAX_CHARACTERS]u8 = undefined;
    var distances: universe.Distances = undefined;
    for (systems, 0..) |system, slot| {
        universe.measureDistances(system, universe.UNREACHED - 1, &distances);
        for (placed, 0..) |character, index| {
            jumps[slot][index] = if (character.location) |location| distances[location.toInt()] else universe.UNREACHED;
        }
    }

    var room: [MAX_SYSTEMS]usize = undefined;
    for (room[0..systems.len], 0..) |*slots_left, slot| {
        slots_left.* = placed.len / systems.len + @intFromBool(slot < placed.len % systems.len);
    }

    // Nearest pairs first, ties in system then character order; UNREACHED last takes everyone still unplaced.
    var slot_of: [MAX_CHARACTERS]?usize = @splat(null);
    for (0..@as(usize, universe.UNREACHED) + 1) |jump_count| {
        for (0..systems.len) |slot| {
            for (0..placed.len) |index| {
                if (room[slot] == 0) break;
                if (slot_of[index] != null or jumps[slot][index] != jump_count) continue;
                slot_of[index] = slot;
                room[slot] -= 1;
            }
        }
    }

    var result: Plan = .{};
    var id_count: usize = 0;
    for (systems, 0..) |system, slot| {
        const start = id_count;
        for (placed, slot_of[0..placed.len]) |character, character_slot| {
            if (character_slot != slot) continue;
            result.character_ids[id_count] = character.id;
            id_count += 1;
        }
        result.legs[result.leg_count] = .{ .system = system, .start = start, .end = id_count };
        result.leg_count += 1;
    }
    return result;
}

/// How many systems `system`'s constellation has.
pub fn systemCount(system: SystemIndex) usize {
    var buffer: [MAX_SYSTEMS]SystemIndex = undefined;
    return constellationSystems(system, &buffer).len;
}

/// The timer's constellation, its own system first and the rest by jumps from it; `buffer` holds what's returned.
fn systemsByNearness(timer_system: SystemIndex, buffer: *[MAX_SYSTEMS]SystemIndex) []SystemIndex {
    const systems = constellationSystems(timer_system, buffer);
    var distances: universe.Distances = undefined;
    universe.measureDistances(timer_system, universe.UNREACHED - 1, &distances);
    std.sort.insertion(SystemIndex, systems, &distances, nearerFirst);
    return systems;
}

/// In SystemIndex order; `buffer` holds what's returned.
fn constellationSystems(system: SystemIndex, buffer: *[MAX_SYSTEMS]SystemIndex) []SystemIndex {
    const constellation = universe.systemInfo(system).constellation;
    var count: usize = 0;
    for (0..universe.SYSTEM_COUNT) |index| {
        const member: SystemIndex = .fromInt(index);
        if (universe.systemInfo(member).constellation != constellation) continue;
        // Every constellation fits, as a test below proves.
        if (count == MAX_SYSTEMS) break;
        buffer[count] = member;
        count += 1;
    }
    return buffer[0..count];
}

fn nearerFirst(distances: *const universe.Distances, first: SystemIndex, second: SystemIndex) bool {
    return distances[first.toInt()] < distances[second.toInt()];
}

const testing = std.testing;

fn testSystems(timer_name: []const u8, buffer: *[MAX_SYSTEMS]SystemIndex) ![]SystemIndex {
    return systemsByNearness(universe.findSystem(timer_name) orelse return error.TestExpectedSystem, buffer);
}

test "every constellation fits in MAX_SYSTEMS" {
    const counts = try testing.allocator.alloc(u8, std.math.maxInt(u16) + 1);
    defer testing.allocator.free(counts);
    @memset(counts, 0);
    for (0..universe.SYSTEM_COUNT) |index| {
        const constellation = universe.systemInfo(.fromInt(index)).constellation.toInt();
        counts[constellation] += 1;
        try testing.expect(counts[constellation] <= MAX_SYSTEMS);
    }
}

test "the timer's system comes first, then the rest of its constellation by jumps from it" {
    var buffer: [MAX_SYSTEMS]SystemIndex = undefined;
    const systems = try testSystems("Jita", &buffer);
    try testing.expectEqual(universe.findSystem("Jita").?, systems[0]);
    try testing.expect(systems.len > 2);
    var distances: universe.Distances = undefined;
    universe.measureDistances(systems[0], universe.UNREACHED - 1, &distances);
    for (systems[1..], systems[0 .. systems.len - 1]) |system, previous| {
        try testing.expectEqual(universe.systemInfo(systems[0]).constellation, universe.systemInfo(system).constellation);
        try testing.expect(distances[previous.toInt()] <= distances[system.toInt()]);
    }
}

test "more characters than systems are shared out evenly, the timer's system taking the extra" {
    var buffer: [MAX_SYSTEMS]SystemIndex = undefined;
    const systems = try testSystems("Jita", &buffer);
    var characters: [MAX_CHARACTERS]Character = undefined;
    const character_count = systems.len * 2 + 1;
    for (characters[0..character_count], 0..) |*character, index| character.* = .{ .id = index, .location = systems[0] };
    const result = spread(systems[0], characters[0..character_count]);
    try testing.expectEqual(systems.len, result.leg_count);
    try testing.expectEqual(3, result.characterIds(result.slice()[0]).len);
    for (result.slice()[1..], systems[1..]) |leg, system| {
        try testing.expectEqual(system, leg.system);
        try testing.expectEqual(2, result.characterIds(leg).len);
    }
    try testing.expectEqual(character_count, result.slice()[result.leg_count - 1].end);
}

test "fewer characters than systems go to the timer's system and those nearest it" {
    var buffer: [MAX_SYSTEMS]SystemIndex = undefined;
    const systems = try testSystems("Jita", &buffer);
    const result = spread(systems[0], &.{ .{ .id = 1, .location = null }, .{ .id = 2, .location = null } });
    try testing.expectEqual(2, result.leg_count);
    try testing.expectEqual(systems[0], result.slice()[0].system);
    try testing.expectEqual(systems[1], result.slice()[1].system);
}

test "each character goes to the nearest system with room, whatever order they're listed in" {
    var buffer: [MAX_SYSTEMS]SystemIndex = undefined;
    const systems = try testSystems("Jita", &buffer);
    const result = spread(systems[0], &.{ .{ .id = 1, .location = systems[1] }, .{ .id = 2, .location = systems[0] } });
    try testing.expectEqualSlices(u64, &.{2}, result.characterIds(result.slice()[0]));
    try testing.expectEqualSlices(u64, &.{1}, result.characterIds(result.slice()[1]));
}

test "a character with no known system fills what the others leave" {
    var buffer: [MAX_SYSTEMS]SystemIndex = undefined;
    const systems = try testSystems("Jita", &buffer);
    const result = spread(systems[0], &.{ .{ .id = 1, .location = null }, .{ .id = 2, .location = systems[0] } });
    try testing.expectEqualSlices(u64, &.{2}, result.characterIds(result.slice()[0]));
    try testing.expectEqualSlices(u64, &.{1}, result.characterIds(result.slice()[1]));
}

test "systemCount counts the whole constellation" {
    var buffer: [MAX_SYSTEMS]SystemIndex = undefined;
    const jita = universe.findSystem("Jita").?;
    try testing.expectEqual((try testSystems("Jita", &buffer)).len, systemCount(jita));
}

test "no characters make an empty plan" {
    try testing.expectEqual(0, spread(universe.findSystem("Jita").?, &.{}).leg_count);
}
