//! Sovereignty hubs: each held system's Activity Defense Multiplier (ADM) and vulnerability window, parsed from ESI's reply; no I/O.
const std = @import("std");
const universe = @import("universe.zig");
const time = @import("../util/time.zig");
const log = @import("../log.zig");

const slog = log.Scoped("map");

/// EVE keeps every ADM from 1.0 to 6.0.
pub const MIN_ADM_TENTHS = 10;
pub const MAX_ADM_TENTHS = 60;

pub const Hub = struct {
    /// MIN_ADM_TENTHS to MAX_ADM_TENTHS; the higher it is, the harder the hub is to take.
    adm_tenths: u8,
    /// The start of its running or next vulnerability window, in seconds since 1970, UTC; 0 when ESI gives none.
    start_seconds: i64 = 0,
    /// That window's end, likewise; 0 when ESI gives none, so it reads as long over.
    end_seconds: i64 = 0,

    /// Leaves both times 0 when `row` has no window, or one it can't read.
    fn setWindow(self: *Hub, row: Row) !void {
        const start = row.vulnerable_start_time orelse return;
        const end = row.vulnerable_end_time orelse return;
        const start_seconds = try time.parseUtcSeconds(start);
        self.end_seconds = try time.parseUtcSeconds(end);
        self.start_seconds = start_seconds;
    }
};

const Row = struct {
    solar_system_id: u32,
    vulnerability_occupancy_level: ?f32 = null,
    vulnerable_start_time: ?[]const u8 = null,
    vulnerable_end_time: ?[]const u8 = null,
};

/// `body` is /sovereignty/structures/'s reply, written into `hubs` by SystemIndex; a structure without an ADM is skipped.
pub fn apply(allocator: std.mem.Allocator, body: []const u8, hubs: []?Hub) !void {
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    const rows = try std.json.parseFromSliceLeaky([]const Row, arena.allocator(), body, .{ .ignore_unknown_fields = true, .allocate = .alloc_always });
    // Logged once, as a change to how ESI writes times would fail thousands of rows.
    var unreadable_count: usize = 0;
    var last_error: ?anyerror = null;
    defer if (last_error) |err| slog.warn("Failed to read when {d} sov hubs are vulnerable: {}", .{ unreadable_count, err });
    for (rows) |row| {
        const system = universe.findSystemById(row.solar_system_id) orelse continue;
        const level = row.vulnerability_occupancy_level orelse continue;
        var hub: Hub = .{ .adm_tenths = @intFromFloat(std.math.clamp(@round(level * 10), MIN_ADM_TENTHS, MAX_ADM_TENTHS)) };
        hub.setWindow(row) catch |err| {
            unreadable_count += 1;
            last_error = err;
        };
        hubs[system.toInt()] = hub;
    }
}

/// Each region's average ADM in tenths; null for a region without a hub.
pub fn regionAverages(hubs: []const ?Hub) [universe.REGION_COUNT]?u8 {
    var sums: [universe.REGION_COUNT]u32 = @splat(0);
    var counts: [universe.REGION_COUNT]u32 = @splat(0);
    for (hubs, 0..) |maybe_hub, index| {
        const hub = maybe_hub orelse continue;
        const region = universe.systemInfo(.fromInt(index)).region.toInt();
        sums[region] += hub.adm_tenths;
        counts[region] += 1;
    }
    var averages: [universe.REGION_COUNT]?u8 = @splat(null);
    for (&averages, sums, counts) |*average, sum, count| {
        if (count > 0) average.* = @intCast(sum / count);
    }
    return averages;
}

const testing = std.testing;

const HELD_ID = 30000208;

fn indexOf(system_id: u32) usize {
    return universe.findSystemById(system_id).?.toInt();
}

test "apply reads a hub's ADM and window, and skips wormholes and structures without an ADM" {
    var hubs: [universe.SYSTEM_COUNT]?Hub = @splat(null);
    try apply(testing.allocator,
        \\[{"alliance_id":99003581,"solar_system_id":30000208,"structure_id":1034510825648,"structure_type_id":32458,"vulnerability_occupancy_level":4.2,"vulnerable_end_time":"2026-12-27T12:30:00Z","vulnerable_start_time":"2026-12-27T09:30:00Z"},
        \\{"solar_system_id":31000005,"vulnerability_occupancy_level":3.0},
        \\{"solar_system_id":30000142}]
    , &hubs);
    const hub = hubs[indexOf(HELD_ID)].?;
    try testing.expectEqual(42, hub.adm_tenths);
    try testing.expectEqual(try time.parseUtcSeconds("2026-12-27T09:30:00Z"), hub.start_seconds);
    try testing.expectEqual(3 * std.time.s_per_hour, hub.end_seconds - hub.start_seconds);
    try testing.expectEqual(null, hubs[indexOf(30000142)]);
}

test "a hub without a window, or with an unreadable one, keeps its ADM" {
    var hubs: [universe.SYSTEM_COUNT]?Hub = @splat(null);
    try apply(testing.allocator,
        \\[{"solar_system_id":30000208,"vulnerability_occupancy_level":6.0},
        \\{"solar_system_id":30000142,"vulnerability_occupancy_level":2.5,"vulnerable_end_time":"later","vulnerable_start_time":"2026-12-27T09:30:00Z"}]
    , &hubs);
    try testing.expectEqual(Hub{ .adm_tenths = 60 }, hubs[indexOf(HELD_ID)].?);
    try testing.expectEqual(Hub{ .adm_tenths = 25 }, hubs[indexOf(30000142)].?);
}

test "an ADM outside EVE's range is brought into it" {
    var hubs: [universe.SYSTEM_COUNT]?Hub = @splat(null);
    try apply(testing.allocator, "[{\"solar_system_id\":30000208,\"vulnerability_occupancy_level\":0},{\"solar_system_id\":30000142,\"vulnerability_occupancy_level\":1e9}]", &hubs);
    try testing.expectEqual(MIN_ADM_TENTHS, hubs[indexOf(HELD_ID)].?.adm_tenths);
    try testing.expectEqual(MAX_ADM_TENTHS, hubs[indexOf(30000142)].?.adm_tenths);
}

test "a region's average covers only its hubs, and a region without one has none" {
    var hubs: [universe.SYSTEM_COUNT]?Hub = @splat(null);
    const jita = universe.findSystem("Jita").?;
    const perimeter = universe.findSystem("Perimeter").?;
    hubs[jita.toInt()] = .{ .adm_tenths = 20 };
    hubs[perimeter.toInt()] = .{ .adm_tenths = 50 };
    const averages = regionAverages(&hubs);
    try testing.expectEqual(35, averages[universe.systemInfo(jita).region.toInt()].?);
    try testing.expectEqual(null, averages[universe.systemInfo(universe.findSystem("Amarr").?).region.toInt()]);
}

test "apply fails on a malformed reply" {
    var hubs: [universe.SYSTEM_COUNT]?Hub = @splat(null);
    try testing.expectError(error.SyntaxError, apply(testing.allocator, "[{not json", &hubs));
}
