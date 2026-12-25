//! Faction warfare: who occupies each warzone system and how far it's contested, parsed from ESI's reply; no I/O.
const std = @import("std");
const universe = @import("universe.zig");
const log = @import("../log.zig");

const slog = log.Scoped("map");

/// The factions at war; each value is the faction's ID in ESI.
pub const Faction = enum(u32) {
    caldari_state = 500001,
    minmatar_republic = 500002,
    amarr_empire = 500003,
    gallente_federation = 500004,
    guristas_pirates = 500010,
    angel_cartel = 500011,

    /// As ESI names it.
    pub fn name(self: Faction) []const u8 {
        return switch (self) {
            .caldari_state => "Caldari State",
            .minmatar_republic => "Minmatar Republic",
            .amarr_empire => "Amarr Empire",
            .gallente_federation => "Gallente Federation",
            .guristas_pirates => "Guristas Pirates",
            .angel_cartel => "Angel Cartel",
        };
    }
};

pub const State = enum { uncontested, contested, vulnerable, captured };

/// A warzone system's standing; the default is a system outside every warzone.
pub const System = struct {
    /// Null outside every warzone.
    occupier: ?Faction = null,
    /// Null outside every warzone.
    owner: ?Faction = null,
    /// Victory points against the threshold, capped at 100.
    contested_percent: u8 = 0,
    state: State = .uncontested,
};

const Row = struct {
    solar_system_id: u32,
    occupier_faction_id: u32,
    owner_faction_id: u32,
    contested: []const u8,
    victory_points: u32 = 0,
    victory_points_threshold: u32 = 0,
};

/// `body` is /fw/systems/'s reply, written into `systems` by SystemIndex; a system whose occupier isn't a Faction is skipped.
pub fn apply(allocator: std.mem.Allocator, body: []const u8, systems: []System) !void {
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    const rows = try std.json.parseFromSliceLeaky([]const Row, arena.allocator(), body, .{ .ignore_unknown_fields = true, .allocate = .alloc_always });
    var unknown_id: ?u32 = null;
    defer if (unknown_id) |id| slog.warn("Failed to show the systems faction {d} occupies, as it's new to the map", .{id});
    for (rows) |row| {
        const system = universe.findSystemById(row.solar_system_id) orelse continue;
        const occupier = std.enums.fromInt(Faction, row.occupier_faction_id) orelse {
            unknown_id = row.occupier_faction_id;
            continue;
        };
        const percent = if (row.victory_points_threshold == 0) 0 else @min(100, @as(u64, row.victory_points) * 100 / row.victory_points_threshold);
        systems[system.toInt()] = .{
            .occupier = occupier,
            .owner = std.enums.fromInt(Faction, row.owner_faction_id) orelse occupier,
            .contested_percent = @intCast(percent),
            .state = std.meta.stringToEnum(State, row.contested) orelse .contested,
        };
    }
}

const testing = std.testing;

test "apply reads each system's occupier, owner, contest and state" {
    var systems: [universe.SYSTEM_COUNT]System = @splat(.{});
    try apply(testing.allocator,
        \\[{"contested":"contested","occupier_faction_id":500003,"owner_faction_id":500002,"solar_system_id":30002957,"victory_points":37500,"victory_points_threshold":75000},
        \\{"contested":"vulnerable","occupier_faction_id":500004,"owner_faction_id":500004,"solar_system_id":30005295,"victory_points":90000,"victory_points_threshold":75000},
        \\{"contested":"contested","occupier_faction_id":123,"owner_faction_id":123,"solar_system_id":30005296,"victory_points":1,"victory_points_threshold":75000}]
    , &systems);
    const first = systems[universe.findSystemById(30002957).?.toInt()];
    try testing.expectEqual(.amarr_empire, first.occupier);
    try testing.expectEqual(.minmatar_republic, first.owner);
    try testing.expectEqual(50, first.contested_percent);
    try testing.expectEqual(State.contested, first.state);
    const second = systems[universe.findSystemById(30005295).?.toInt()];
    try testing.expectEqual(100, second.contested_percent);
    try testing.expectEqual(State.vulnerable, second.state);
    try testing.expectEqual(null, systems[universe.findSystemById(30005296).?.toInt()].occupier);
    try testing.expectEqual(null, systems[universe.findSystem("Jita").?.toInt()].occupier);
}

test "apply fails on a malformed reply" {
    var systems: [universe.SYSTEM_COUNT]System = @splat(.{});
    try testing.expectError(error.SyntaxError, apply(testing.allocator, "[{not json", &systems));
}
