//! The stargate map of New Eden, built from CCP's static data by tools/build_universe.py; no I/O.
const std = @import("std");
const sample_systems = @import("sample_systems.zig");

/// Layout in the script's docstring; embedded, so it needs no parsing or allocation.
const DATA = @embedFile("universe.bin");
const HEADER_SIZE = 14;
const SYSTEM_RECORD_SIZE = 26;
const LINK_COUNT: usize = readNumber(6);
const CONSTELLATION_COUNT: usize = readNumber(10);
const NAME_OFFSETS = HEADER_SIZE;
const LINK_OFFSETS = NAME_OFFSETS + (SYSTEM_COUNT + 1) * 2;
const LINKS = LINK_OFFSETS + (SYSTEM_COUNT + 1) * 2;
const BY_ID = LINKS + LINK_COUNT * 2;
const REGION_NAME_OFFSETS = BY_ID + SYSTEM_COUNT * 2;
const CONSTELLATION_NAME_OFFSETS = REGION_NAME_OFFSETS + (REGION_COUNT + 1) * 2;
const REGION_IDS = CONSTELLATION_NAME_OFFSETS + (CONSTELLATION_COUNT + 1) * 2;
const SYSTEMS = REGION_IDS + REGION_COUNT * 4;
const NAMES = SYSTEMS + SYSTEM_COUNT * SYSTEM_RECORD_SIZE;

/// New Eden's, whose systems come first by index; the made-up ones come after.
pub const SYSTEM_COUNT: usize = readNumber(4);
/// The made-up systems included, for arrays by SystemIndex.
pub const SYSTEM_INDEX_COUNT = SYSTEM_COUNT + sample_systems.SYSTEM_COUNT;
/// New Eden's regions with gates, as wormhole space has none; the made-up ones come after.
pub const REGION_COUNT: usize = readNumber(8);
pub const MAX_REGION_SYSTEMS: usize = readNumber(12);
/// In Distances: further than the search went, or not linked by gates at all (Pochven, unreachable pockets).
pub const UNREACHED: u8 = 0xFF;
/// Where high security starts, in the same tenths as SystemInfo.
pub const HIGH_SECURITY_TENTHS = 5;

/// Into the sorted names, then sample_systems.System; wormhole systems have no gates, so they aren't here.
pub const SystemIndex = enum(u16) {
    _,

    /// `index` must be below SYSTEM_INDEX_COUNT.
    pub fn fromInt(index: usize) SystemIndex {
        return @fromBackingInt(@intCast(index));
    }

    pub fn toInt(self: SystemIndex) usize {
        return @backingInt(self);
    }
};

/// Into the regions, sorted by name, then sample_systems.Region.
pub const RegionIndex = enum(u8) {
    _,

    /// `index` must be below REGION_COUNT and sample_systems.REGION_COUNT together.
    pub fn fromInt(index: usize) RegionIndex {
        return @fromBackingInt(@intCast(index));
    }

    pub fn toInt(self: RegionIndex) usize {
        return @backingInt(self);
    }
};

/// Into the constellations' names, then sample_systems.Constellation.
pub const ConstellationIndex = enum(u16) {
    _,

    pub fn fromInt(index: usize) ConstellationIndex {
        return @fromBackingInt(@intCast(index));
    }

    pub fn toInt(self: ConstellationIndex) usize {
        return @backingInt(self);
    }
};

/// Jumps from one system to each other, by SystemIndex.
pub const Distances = [SYSTEM_INDEX_COUNT]u8;
/// By SystemIndex.
pub const SystemSet = std.bit_set.Static(SYSTEM_INDEX_COUNT);

pub const SystemInfo = struct {
    /// CCP's, as ESI names systems; a made-up system's own, which findSystemById doesn't find.
    id: u32,
    /// On CCP's flattened map, where regions keep their places in New Eden; grows rightwards.
    x: i16,
    /// On CCP's flattened map; grows down the screen.
    y: i16,
    constellation: ConstellationIndex,
    region: RegionIndex,
    /// As the game shows it: 5 reads 0.5, and anything at or below 0 is null security.
    security_tenths: i8,
    station_count: u8,
    planet_count: u8,
};

/// A place on CCP's flattened map, in its units.
pub const MapPoint = struct { x: i32, y: i32 };

/// Where a system really is, in light years, unlike SystemInfo's flattened x and y.
pub const Position = struct { x: f32, y: f32, z: f32 };

/// A system's gate neighbours.
pub const Neighbours = struct {
    /// Into New Eden's links, then sample_systems.LINKS.
    next_link: usize,
    end: usize,

    pub fn next(self: *Neighbours) ?SystemIndex {
        if (self.next_link == self.end) return null;
        defer self.next_link += 1;
        if (self.next_link >= LINK_COUNT) return .fromInt(SYSTEM_COUNT + sample_systems.LINKS[self.next_link - LINK_COUNT]);
        return .fromInt(readNumber(LINKS + self.next_link * 2));
    }
};

comptime {
    std.debug.assert(std.mem.eql(u8, DATA[0..4], "EVEU"));
}

pub fn sampleSystem(system: sample_systems.System) SystemIndex {
    return .fromInt(SYSTEM_COUNT + @backingInt(system));
}

pub fn sampleRegion(region: sample_systems.Region) RegionIndex {
    return .fromInt(REGION_COUNT + @backingInt(region));
}

/// Among New Eden's; ignores case.
pub fn findSystem(name: []const u8) ?SystemIndex {
    var low: usize = 0;
    var high: usize = SYSTEM_COUNT;
    while (low < high) {
        const middle = low + (high - low) / 2;
        const system: SystemIndex = .fromInt(middle);
        switch (std.ascii.orderIgnoreCase(systemName(system), name)) {
            .eq => return system,
            .lt => low = middle + 1,
            .gt => high = middle,
        }
    }
    return null;
}

/// For typed text: a name with a digit or hyphen matches in any case, but one that's a word ("Pain") only as it's spelled.
pub fn mentionedSystem(text: []const u8) ?SystemIndex {
    const system = findSystem(text) orelse return null;
    const name = systemName(system);
    for (name) |byte| {
        if (byte == '-' or std.ascii.isDigit(byte)) return system;
    }
    return if (std.mem.eql(u8, name, text)) system else null;
}

/// By CCP's ID, as ESI gives it; null for what has no gates.
pub fn findSystemById(id: u32) ?SystemIndex {
    var low: usize = 0;
    var high: usize = SYSTEM_COUNT;
    while (low < high) {
        const middle = low + (high - low) / 2;
        const system: SystemIndex = .fromInt(readNumber(BY_ID + middle * 2));
        switch (std.math.order(systemInfo(system).id, id)) {
            .eq => return system,
            .lt => low = middle + 1,
            .gt => high = middle,
        }
    }
    return null;
}

/// By CCP's ID, which unlike a RegionIndex outlives a map update; searched linearly, as there are only a few dozen.
pub fn findRegionById(id: u32) ?RegionIndex {
    for (0..REGION_COUNT) |index| {
        const region: RegionIndex = .fromInt(index);
        if (regionId(region) == id) return region;
    }
    return null;
}

/// Borrows from the embedded map, so it lasts as long as the app.
pub fn systemName(system: SystemIndex) []const u8 {
    if (madeUpSystem(system)) |made_up| return sample_systems.record(made_up).name;
    return nameAt(NAME_OFFSETS + system.toInt() * 2);
}

/// Borrows from the embedded map, so it lasts as long as the app.
pub fn regionName(region: RegionIndex) []const u8 {
    if (madeUpRegion(region)) |made_up| return sample_systems.regionName(made_up);
    return nameAt(REGION_NAME_OFFSETS + region.toInt() * 2);
}

/// Borrows from the embedded map, so it lasts as long as the app.
pub fn constellationName(constellation: ConstellationIndex) []const u8 {
    if (constellation.toInt() >= CONSTELLATION_COUNT) return sample_systems.constellationName(std.enums.values(sample_systems.Constellation)[constellation.toInt() - CONSTELLATION_COUNT]);
    return nameAt(CONSTELLATION_NAME_OFFSETS + constellation.toInt() * 2);
}

/// Changes whenever the map data does.
pub fn fingerprint() u64 {
    return std.hash.Wyhash.hash(0, DATA);
}

/// CCP's; a made-up region's is below any of those.
pub fn regionId(region: RegionIndex) u32 {
    if (madeUpRegion(region)) |made_up| return @as(u32, @backingInt(made_up)) + 1;
    return std.mem.readInt(u32, DATA[REGION_IDS + region.toInt() * 4 ..][0..4], .little);
}

pub fn systemInfo(system: SystemIndex) SystemInfo {
    if (madeUpSystem(system)) |made_up| return madeUpInfo(made_up);
    const record = DATA[SYSTEMS + system.toInt() * SYSTEM_RECORD_SIZE ..][0..SYSTEM_RECORD_SIZE];
    return .{
        .id = std.mem.readInt(u32, record[0..4], .little),
        .x = std.mem.readInt(i16, record[4..6], .little),
        .y = std.mem.readInt(i16, record[6..8], .little),
        .constellation = .fromInt(std.mem.readInt(u16, record[8..10], .little)),
        .region = .fromInt(record[10]),
        .security_tenths = @bitCast(record[11]),
        .station_count = record[12],
        .planet_count = record[13],
    };
}

/// New Eden's systems only, as the made-up ones have none.
pub fn systemPosition(system: SystemIndex) Position {
    std.debug.assert(system.toInt() < SYSTEM_COUNT);
    const record = DATA[SYSTEMS + system.toInt() * SYSTEM_RECORD_SIZE ..][0..SYSTEM_RECORD_SIZE];
    return .{
        .x = @bitCast(std.mem.readInt(u32, record[14..18], .little)),
        .y = @bitCast(std.mem.readInt(u32, record[18..22], .little)),
        .z = @bitCast(std.mem.readInt(u32, record[22..26], .little)),
    };
}

pub fn neighbours(system: SystemIndex) Neighbours {
    if (system.toInt() >= SYSTEM_COUNT) {
        const offsets = sample_systems.LINK_OFFSETS[system.toInt() - SYSTEM_COUNT ..][0..2];
        return .{ .next_link = LINK_COUNT + offsets[0], .end = LINK_COUNT + offsets[1] };
    }
    return .{
        .next_link = readNumber(LINK_OFFSETS + system.toInt() * 2),
        .end = readNumber(LINK_OFFSETS + (system.toInt() + 1) * 2),
    };
}

/// `max_jumps` must be below UNREACHED.
pub fn measureDistances(start: SystemIndex, max_jumps: u8, distances: *Distances) void {
    measureDistancesFrom(&.{start}, max_jumps, &.empty, distances);
}

/// To the nearest of `starts`, never passing through `blocked`, which stays UNREACHED; `max_jumps` must be below UNREACHED.
pub fn measureDistancesFrom(starts: []const SystemIndex, max_jumps: u8, blocked: *const SystemSet, distances: *Distances) void {
    @memset(distances, UNREACHED);
    var queue: [SYSTEM_INDEX_COUNT]SystemIndex = undefined;
    var tail: usize = 0;
    for (starts) |start| {
        if (distances[start.toInt()] == 0 or blocked.isSet(start.toInt())) continue;
        distances[start.toInt()] = 0;
        queue[tail] = start;
        tail += 1;
    }
    var head: usize = 0;
    while (head < tail) : (head += 1) {
        const system = queue[head];
        const jumps = distances[system.toInt()];
        if (jumps >= max_jumps) break;
        var links = neighbours(system);
        while (links.next()) |neighbour| {
            if (distances[neighbour.toInt()] != UNREACHED or blocked.isSet(neighbour.toInt())) continue;
            distances[neighbour.toInt()] = jumps + 1;
            queue[tail] = neighbour;
            tail += 1;
        }
    }
}

/// Null for one of New Eden's.
fn madeUpSystem(system: SystemIndex) ?sample_systems.System {
    if (system.toInt() < SYSTEM_COUNT) return null;
    return std.enums.values(sample_systems.System)[system.toInt() - SYSTEM_COUNT];
}

/// Null for one of New Eden's.
fn madeUpRegion(region: RegionIndex) ?sample_systems.Region {
    if (region.toInt() < REGION_COUNT) return null;
    return std.enums.values(sample_systems.Region)[region.toInt() - REGION_COUNT];
}

fn madeUpInfo(system: sample_systems.System) SystemInfo {
    const record = sample_systems.record(system);
    return .{
        .id = @as(u32, @backingInt(system)) + 1,
        .x = record.x,
        .y = record.y,
        .constellation = .fromInt(CONSTELLATION_COUNT + @backingInt(record.constellation)),
        .region = sampleRegion(sample_systems.regionOf(record.constellation)),
        .security_tenths = record.security_tenths,
        .station_count = 0,
        .planet_count = 0,
    };
}

/// `offset_position` holds a name's start offset, and the next number its end.
fn nameAt(offset_position: usize) []const u8 {
    const start: usize = readNumber(offset_position);
    const end: usize = readNumber(offset_position + 2);
    return DATA[NAMES + start .. NAMES + end];
}

fn readNumber(position: usize) u16 {
    return std.mem.readInt(u16, DATA[position..][0..2], .little);
}

const testing = std.testing;

fn jumpsBetween(from: []const u8, to: []const u8) !u8 {
    var distances: Distances = undefined;
    measureDistances(findSystem(from) orelse return error.TestExpectedSystem, UNREACHED - 1, &distances);
    return distances[(findSystem(to) orelse return error.TestExpectedSystem).toInt()];
}

test "mentionedSystem takes a name with a digit or hyphen in any case, and one like a word only as it's spelled" {
    try testing.expectEqualStrings("C-J6MT", systemName(mentionedSystem("c-j6mt").?));
    try testing.expectEqualStrings("Pain", systemName(mentionedSystem("Pain").?));
    try testing.expect(mentionedSystem("pain") == null);
}

test "findSystem ignores case and misses what isn't a gated system" {
    try testing.expectEqualStrings("C-J6MT", systemName(findSystem("c-j6mt").?));
    try testing.expectEqualStrings("Old Man Star", systemName(findSystem("OLD MAN STAR").?));
    try testing.expect(findSystem("Not A System") == null);
    try testing.expect(findSystem("") == null);
}

test "every system's name finds that system" {
    for (0..SYSTEM_COUNT) |index| {
        const system: SystemIndex = .fromInt(index);
        try testing.expectEqual(system, findSystem(systemName(system)).?);
    }
}

test "distances match ESI's shortest routes" {
    try testing.expectEqual(11, try jumpsBetween("Jita", "Amarr"));
    try testing.expectEqual(26, try jumpsBetween("Jita", "C-J6MT"));
    try testing.expectEqual(33, try jumpsBetween("Amarr", "1DQ1-A"));
    try testing.expectEqual(8, try jumpsBetween("Dodixie", "Tama"));
    try testing.expectEqual(0, try jumpsBetween("Jita", "Jita"));
}

test "findSystemById reverses every system's id, and misses wormhole systems" {
    for (0..SYSTEM_COUNT) |index| {
        const system: SystemIndex = .fromInt(index);
        try testing.expectEqual(system, findSystemById(systemInfo(system).id).?);
    }
    try testing.expectEqual(findSystem("Jita").?, findSystemById(30000142).?);
    try testing.expect(findSystemById(31000005) == null);
}

test "a system's record reads its region, constellation and security" {
    const jita = systemInfo(findSystem("Jita").?);
    try testing.expectEqualStrings("The Forge", regionName(jita.region));
    try testing.expectEqualStrings("Kimotoro", constellationName(jita.constellation));
    try testing.expectEqual(9, jita.security_tenths);
    try testing.expect(jita.station_count > 0);
    try testing.expect(systemInfo(findSystem("C-J6MT").?).security_tenths < 0);
    try testing.expect(jita.x != 0 or jita.y != 0);
}

test "neighbours lists a system's gates" {
    var links = neighbours(findSystem("Jita").?);
    var has_perimeter = false;
    while (links.next()) |neighbour| {
        if (std.mem.eql(u8, systemName(neighbour), "Perimeter")) has_perimeter = true;
    }
    try testing.expect(has_perimeter);
}

test "regions are sorted by name and found by their saved id" {
    for (1..REGION_COUNT) |index| {
        const region: RegionIndex = .fromInt(index);
        try testing.expect(std.ascii.orderIgnoreCase(regionName(.fromInt(index - 1)), regionName(region)) == .lt);
    }
    const forge = findRegionById(10000002).?;
    try testing.expectEqualStrings("The Forge", regionName(forge));
    try testing.expect(findRegionById(1) == null);
}

test "measureDistances stops at max_jumps" {
    var distances: Distances = undefined;
    const jita = findSystem("Jita").?;
    measureDistances(jita, 1, &distances);
    try testing.expectEqual(0, distances[jita.toInt()]);
    try testing.expectEqual(1, distances[findSystem("Perimeter").?.toInt()]);
    try testing.expectEqual(UNREACHED, distances[findSystem("Amarr").?.toInt()]);
}

test "measureDistancesFrom counts jumps to the nearest start" {
    var distances: Distances = undefined;
    const jita = findSystem("Jita").?;
    const amarr = findSystem("Amarr").?;
    measureDistancesFrom(&.{ jita, amarr, jita }, 1, &.empty, &distances);
    try testing.expectEqual(0, distances[jita.toInt()]);
    try testing.expectEqual(0, distances[amarr.toInt()]);
    try testing.expectEqual(1, distances[findSystem("Perimeter").?.toInt()]);
    try testing.expectEqual(1, distances[findSystem("Ashab").?.toInt()]);
    try testing.expectEqual(UNREACHED, distances[findSystem("Dodixie").?.toInt()]);
}

test "measureDistancesFrom never starts from or enters a blocked system" {
    var distances: Distances = undefined;
    const jita = findSystem("Jita").?;
    const perimeter = findSystem("Perimeter").?;
    var blocked: SystemSet = .empty;
    blocked.set(perimeter.toInt());
    measureDistancesFrom(&.{ jita, perimeter }, 3, &blocked, &distances);
    try testing.expectEqual(0, distances[jita.toInt()]);
    try testing.expectEqual(UNREACHED, distances[perimeter.toInt()]);
    try testing.expectEqual(1, distances[findSystem("Maurasi").?.toInt()]);
}

test "no made-up system or region can be found by name or ID, nor reached from New Eden" {
    var starts: [SYSTEM_COUNT]SystemIndex = undefined;
    for (&starts, 0..) |*start, index| start.* = .fromInt(index);
    var distances: Distances = undefined;
    measureDistancesFrom(&starts, UNREACHED - 1, &.empty, &distances);
    for (std.enums.values(sample_systems.System)) |made_up| {
        const system = sampleSystem(made_up);
        try testing.expect(findSystem(systemName(system)) == null);
        try testing.expect(findSystemById(systemInfo(system).id) == null);
        try testing.expectEqual(UNREACHED, distances[system.toInt()]);
    }
    for (std.enums.values(sample_systems.Region)) |made_up| {
        const region = sampleRegion(made_up);
        try testing.expect(findRegionById(regionId(region)) == null);
        for (0..REGION_COUNT) |index| try testing.expect(!std.ascii.eqlIgnoreCase(regionName(region), regionName(.fromInt(index))));
    }
}

test "the made-up systems' gates run both ways and join them all" {
    var distances: Distances = undefined;
    measureDistances(sampleSystem(.o7_pvq), UNREACHED - 1, &distances);
    for (std.enums.values(sample_systems.System)) |made_up| {
        const system = sampleSystem(made_up);
        try testing.expect(distances[system.toInt()] != UNREACHED);
        var links = neighbours(system);
        while (links.next()) |neighbour| {
            var back = neighbours(neighbour);
            const leads_back = while (back.next()) |other| {
                if (other == system) break true;
            } else false;
            try testing.expect(leads_back);
        }
    }
}
