//! Who holds the map's systems and regions, and the colour each holder takes; no I/O.
const std = @import("std");
const map_colors = @import("../../config/map_colors.zig");
const universe = @import("../../map/universe.zig");
const layout = @import("../../map/layout.zig");
const stats = @import("../../map/stats.zig");
const holder_colors = @import("../../map/holder_colors.zig");
const faction_warfare = @import("../../map/faction_warfare.zig");
const color = @import("../../util/color.zig");

const Faction = faction_warfare.Faction;
const HolderIndex = stats.HolderIndex;
const LogoColors = holder_colors.LogoColors;
const MapColors = map_colors.MapColors;
const Snapshot = stats.Snapshot;
const SystemIndex = universe.SystemIndex;

/// How many holders are ranked, so that each has an alliance colour to take.
const MAX_RANKED = MapColors.alliance_color_count;
/// In OKLab; an alliance colour nearer than this to a faction's or a logo's on the map reads as the same one.
const MIN_APART: f32 = 0.08;

/// A holder and how many systems it has, or regions on the whole-map view.
pub const RankedHolder = struct { holder: HolderIndex, system_count: u16 };

/// Who holds the systems shown, most first; only these take the alliance colours.
pub const HolderRanks = struct {
    holders: [MAX_RANKED]RankedHolder = undefined,
    /// By place in `holders`: a faction's own, else its logo's, else the next alliance colour not too close to any of those.
    colors: [MAX_RANKED]u32 = undefined,
    count: usize = 0,
    /// What anyone past the ranked holds, counted as `system_count` is.
    other_count: usize = 0,
    unclaimed_count: usize = 0,
    /// Borrowed for one render, for an unranked holder's own colour.
    snapshot: ?*const Snapshot = null,
    /// Borrowed for one render; null until the first logo colours arrive.
    logos: ?*const LogoColors = null,

    /// `logos` is null until the first logo colours arrive.
    pub fn fromNodes(colors: *const MapColors, snapshot: *const Snapshot, nodes: []const layout.Node, logos: ?*const LogoColors) HolderRanks {
        var held: [layout.MAX_NODES]?HolderIndex = undefined;
        for (nodes, held[0..nodes.len]) |node, *holder| holder.* = snapshot.systems[node.system.toInt()].holder;
        return .fromHolders(colors, snapshot, held[0..nodes.len], logos);
    }

    /// One holder per system or region in `held`, at most MAX_NODES; `logos` is null until the first logo colours arrive.
    pub fn fromHolders(colors: *const MapColors, snapshot: *const Snapshot, held: []const ?HolderIndex, logos: ?*const LogoColors) HolderRanks {
        var ranks: HolderRanks = .{ .snapshot = snapshot, .logos = logos };
        var tally: [layout.MAX_NODES]RankedHolder = undefined;
        var tally_count: usize = 0;
        counting: for (held) |maybe_holder| {
            const holder = maybe_holder orelse {
                ranks.unclaimed_count += 1;
                continue;
            };
            for (tally[0..tally_count]) |*counted| {
                if (counted.holder != holder) continue;
                counted.system_count += 1;
                continue :counting;
            }
            tally[tally_count] = .{ .holder = holder, .system_count = 1 };
            tally_count += 1;
        }
        std.mem.sort(RankedHolder, tally[0..tally_count], {}, holdsMore);
        ranks.count = @min(tally_count, ranks.holders.len);
        @memcpy(ranks.holders[0..ranks.count], tally[0..ranks.count]);
        for (tally[ranks.count..tally_count]) |counted| ranks.other_count += counted.system_count;
        var own_buffer: [MAX_RANKED]?u32 = undefined;
        const own_colors = own_buffer[0..ranks.count];
        for (own_colors, ranks.holders[0..ranks.count]) |*own, ranked| own.* = holderColor(snapshot, ranked.holder, logos);
        const alliance_colors = apartFirst(colors.allianceColors(), own_colors);
        var alliance_index: usize = 0;
        for (own_colors, ranks.colors[0..ranks.count]) |own, *shade| {
            shade.* = own orelse blk: {
                alliance_index += 1;
                break :blk alliance_colors[alliance_index - 1];
            };
        }
        return ranks;
    }

    /// The quiet colour for nobody; an unranked holder keeps its faction's or logo's colour, else it takes other_holder_color.
    pub fn colorOf(self: *const HolderRanks, colors: *const MapColors, maybe_holder: ?HolderIndex) u32 {
        const holder = maybe_holder orelse return colors.quiet_color;
        for (self.holders[0..self.count], self.colors[0..self.count]) |ranked, shade| {
            if (ranked.holder == holder) return shade;
        }
        const snapshot = self.snapshot orelse return colors.other_holder_color;
        return holderColor(snapshot, holder, self.logos) orelse colors.other_holder_color;
    }
};

/// Each region's holder of the most systems, null where its unclaimed systems outnumber every holder's.
pub fn regionHolders(snapshot: *const Snapshot) [universe.REGION_COUNT]?HolderIndex {
    comptime std.debug.assert(universe.REGION_COUNT <= layout.MAX_NODES);
    // Past every holder, so a region's unclaimed systems sort last.
    const unclaimed_key: u16 = std.math.maxInt(u16);
    // Sorted by region then holder, each run is one holder's systems in one region.
    var sort_keys: [universe.SYSTEM_COUNT]u32 = undefined;
    for (snapshot.systems, &sort_keys, 0..) |system_stats, *sort_key, system| {
        const holder_key = if (system_stats.holder) |holder| @backingInt(holder) else unclaimed_key;
        sort_key.* = @as(u32, @backingInt(universe.systemInfo(.fromInt(system)).region)) << 16 | holder_key;
    }
    std.mem.sort(u32, &sort_keys, {}, std.sort.asc(u32));

    var holders: [universe.REGION_COUNT]?HolderIndex = @splat(null);
    var best_counts: [universe.REGION_COUNT]usize = @splat(0);
    var run_start: usize = 0;
    for (sort_keys, 0..) |sort_key, index| {
        if (index + 1 < sort_keys.len and sort_keys[index + 1] == sort_key) continue;
        const run_length = index + 1 - run_start;
        run_start = index + 1;
        const region = sort_key >> 16;
        // Strictly more, so a holder keeps a tie over the unclaimed systems, which come last.
        if (run_length <= best_counts[region]) continue;
        best_counts[region] = run_length;
        const holder_key: u16 = @truncate(sort_key);
        holders[region] = if (holder_key == unclaimed_key) null else .fromInt(holder_key);
    }
    return holders;
}

/// Each region's occupier of the most warzone systems, null for a region outside the warzones.
pub fn regionOccupiers(snapshot: *const Snapshot) [universe.REGION_COUNT]?Faction {
    var counts: [universe.REGION_COUNT]std.EnumArray(Faction, u16) = @splat(.initFill(0));
    for (snapshot.warfare, 0..) |system, index| {
        const occupier = system.occupier orelse continue;
        counts[universe.systemInfo(.fromInt(index)).region.toInt()].getPtr(occupier).* += 1;
    }
    var occupiers: [universe.REGION_COUNT]?Faction = @splat(null);
    for (&occupiers, &counts) |*occupier, *region_counts| {
        var best: u16 = 0;
        for (std.enums.values(Faction)) |faction| {
            const count = region_counts.get(faction);
            if (count <= best) continue;
            best = count;
            occupier.* = faction;
        }
    }
    return occupiers;
}

/// A faction's own colour, or an alliance's logo's; null when neither is known.
fn holderColor(snapshot: *const Snapshot, holder: HolderIndex, logos: ?*const LogoColors) ?u32 {
    if (holder.toInt() >= snapshot.holder_ids.items.len) return null;
    const id = snapshot.holder_ids.items[holder.toInt()];
    if (holder_colors.factionColor(id)) |faction_color| return faction_color;
    const known = logos orelse return null;
    const logo_color = known.get(id) orelse return null;
    return if (logo_color == holder_colors.NO_COLOR) null else logo_color;
}

/// `alliance_colors` in order, but with those too close to one of `own_colors` moved to the end.
fn apartFirst(alliance_colors: [MAX_RANKED]u32, own_colors: []const ?u32) [MAX_RANKED]u32 {
    var own_labs: [MAX_RANKED]color.Oklab = undefined;
    var own_count: usize = 0;
    for (own_colors) |maybe_own| {
        own_labs[own_count] = color.rgbToOklab(maybe_own orelse continue);
        own_count += 1;
    }
    var ordered: [MAX_RANKED]u32 = undefined;
    var apart_count: usize = 0;
    var near_count: usize = 0;
    for (alliance_colors) |shade| {
        if (isApart(color.rgbToOklab(shade), own_labs[0..own_count])) {
            ordered[apart_count] = shade;
            apart_count += 1;
        } else {
            near_count += 1;
            ordered[ordered.len - near_count] = shade;
        }
    }
    std.mem.reverse(u32, ordered[apart_count..]);
    return ordered;
}

fn isApart(lab: color.Oklab, others: []const color.Oklab) bool {
    for (others) |other| {
        if (color.oklabDistance(lab, other) < MIN_APART) return false;
    }
    return true;
}

fn holdsMore(_: void, first: RankedHolder, second: RankedHolder) bool {
    if (first.system_count != second.system_count) return first.system_count > second.system_count;
    return first.holder.toInt() < second.holder.toInt();
}

const testing = std.testing;

const DEFAULT_COLORS: MapColors = .{};

test "holders rank by systems held, past the colours sum up, and the unclaimed count apart" {
    var snapshot: Snapshot = try .init(testing.allocator);
    defer snapshot.deinit();
    var nodes: [MAX_RANKED + 5]layout.Node = undefined;
    for (&nodes, 0..) |*node, index| {
        const system: SystemIndex = .fromInt(index);
        node.* = .{ .system = system, .x = 0, .y = 0 };
        snapshot.systems[system.toInt()].holder = .fromInt(index);
    }
    snapshot.systems[0].holder = .fromInt(7);
    snapshot.systems[1].holder = .fromInt(7);
    snapshot.systems[2].holder = null;
    const ranks: HolderRanks = .fromNodes(&DEFAULT_COLORS, &snapshot, &nodes, null);
    try testing.expectEqual(HolderIndex.fromInt(7), ranks.holders[0].holder);
    try testing.expectEqual(3, ranks.holders[0].system_count);
    try testing.expectEqual(MAX_RANKED, ranks.count);
    try testing.expectEqual(1, ranks.unclaimed_count);
    try testing.expect(ranks.other_count > 0);
    try testing.expectEqual(DEFAULT_COLORS.alliance1_color, ranks.colorOf(&DEFAULT_COLORS, .fromInt(7)));
    try testing.expectEqual(DEFAULT_COLORS.quiet_color, ranks.colorOf(&DEFAULT_COLORS, null));
}

test "a holder is coloured as its faction, else its logo, else by the next alliance colour" {
    var snapshot: Snapshot = try .init(testing.allocator);
    defer snapshot.deinit();
    // Guristas Pirates, an alliance with a logo colour, one whose logo had none, and one not yet looked at.
    const ids = [_]u32{ 500010, 99000001, 99000002, 99000003 };
    var nodes: [ids.len]layout.Node = undefined;
    for (&nodes, ids, 0..) |*node, id, index| {
        const system: SystemIndex = .fromInt(index);
        node.* = .{ .system = system, .x = 0, .y = 0 };
        snapshot.systems[system.toInt()].holder = .fromInt(index);
        try snapshot.holder_ids.append(testing.allocator, id);
    }
    var logos: LogoColors = .{};
    logos.put(99000001, 0xFF123456);
    logos.put(99000002, holder_colors.NO_COLOR);
    const ranks: HolderRanks = .fromNodes(&DEFAULT_COLORS, &snapshot, &nodes, &logos);
    try testing.expectEqual(holder_colors.factionColor(500010).?, ranks.colorOf(&DEFAULT_COLORS, .fromInt(0)));
    try testing.expectEqual(0xFF123456, ranks.colorOf(&DEFAULT_COLORS, .fromInt(1)));
    try testing.expectEqual(DEFAULT_COLORS.alliance1_color, ranks.colorOf(&DEFAULT_COLORS, .fromInt(2)));
    try testing.expectEqual(DEFAULT_COLORS.alliance2_color, ranks.colorOf(&DEFAULT_COLORS, .fromInt(3)));
}

test "alliance colours like one already on the map wait until the rest are used" {
    const defaults = DEFAULT_COLORS.allianceColors();
    try testing.expectEqual(defaults, apartFirst(defaults, &.{ null, null }));
    // A shade off the second and the fourth.
    const ordered = apartFirst(defaults, &.{ null, defaults[1] - 1, defaults[3] - 1 });
    try testing.expectEqualSlices(u32, &.{ defaults[0], defaults[2] }, ordered[0..2]);
    try testing.expectEqualSlices(u32, defaults[4..], ordered[2 .. MAX_RANKED - 2]);
    try testing.expectEqualSlices(u32, &.{ defaults[1], defaults[3] }, ordered[MAX_RANKED - 2 ..]);
}

test "a holder past the ranked keeps its faction's colour" {
    var snapshot: Snapshot = try .init(testing.allocator);
    defer snapshot.deinit();
    // Each ranked alliance holds two systems; Caldari State, last, holds one.
    var nodes: [2 * MAX_RANKED + 1]layout.Node = undefined;
    for (&nodes, 0..) |*node, index| {
        const system: SystemIndex = .fromInt(index);
        node.* = .{ .system = system, .x = 0, .y = 0 };
        snapshot.systems[system.toInt()].holder = .fromInt(index / 2);
    }
    for (0..MAX_RANKED) |index| try snapshot.holder_ids.append(testing.allocator, 99000000 + @as(u32, @intCast(index)));
    try snapshot.holder_ids.append(testing.allocator, 500001);
    const ranks: HolderRanks = .fromNodes(&DEFAULT_COLORS, &snapshot, &nodes, null);
    try testing.expectEqual(MAX_RANKED, ranks.count);
    try testing.expectEqual(holder_colors.factionColor(500001).?, ranks.colorOf(&DEFAULT_COLORS, .fromInt(MAX_RANKED)));
}

test "a region goes to the holder of most of its systems, and one nobody holds stays unclaimed" {
    var snapshot: Snapshot = try .init(testing.allocator);
    defer snapshot.deinit();
    const region = universe.systemInfo(.fromInt(0)).region;
    for (snapshot.systems, 0..) |*system_stats, system| {
        if (universe.systemInfo(.fromInt(system)).region == region) system_stats.holder = .fromInt(4);
    }
    snapshot.systems[0].holder = .fromInt(2);
    const holders = regionHolders(&snapshot);
    try testing.expectEqual(HolderIndex.fromInt(4), holders[region.toInt()]);
    try testing.expectEqual(null, holders[(region.toInt() + 1) % universe.REGION_COUNT]);
}
