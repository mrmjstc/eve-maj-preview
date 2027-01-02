//! How the map's markers and gates take their colour from the metric shown; no I/O.
const std = @import("std");
const types = @import("../../config/types.zig");
const map_colors = @import("../../config/map_colors.zig");
const look = @import("look.zig");
const metric_segments = @import("metric_segments.zig");
const ownership = @import("ownership.zig");
const universe = @import("../../map/universe.zig");
const layout_mod = @import("../../map/layout.zig");
const stats_mod = @import("../../map/stats.zig");
const security = @import("../../map/security.zig");

const Layout = layout_mod.Layout;
const MapColors = map_colors.MapColors;
const MapMetric = types.MapMetric;
const Snapshot = stats_mod.Snapshot;
const SystemIndex = universe.SystemIndex;
const SystemStats = stats_mod.SystemStats;
const TrafficSpan = types.TrafficSpan;

/// What's measured once a frame for colouring the map.
pub const MapPaint = struct {
    /// Borrowed for one render.
    colors: *const MapColors,
    metric: MapMetric,
    /// By SystemIndex, what `metric` reads, borrowed for one render; null while none have come.
    traffic: ?[]const SystemStats,
    /// What Eve Stars summed `traffic` over; null for ESI's last hour.
    span: ?TrafficSpan,
    /// The busiest system shown by `metric`, which heat is measured against.
    peak: u32,
    holders: ownership.HolderRanks,
    /// Borrowed for one render; null until ESI's first figures arrive.
    stats: ?*const Snapshot,

    /// What `metric` reads for `system`, or 0 while no traffic has come.
    pub fn metricValue(self: *const MapPaint, system: SystemIndex) u32 {
        const traffic = self.traffic orelse return 0;
        return metric_segments.metricValue(self.metric, traffic[system.toInt()]);
    }

    /// `value` is `system`'s metricValue.
    pub fn markerColor(self: *const MapPaint, system: SystemIndex, value: u32) u32 {
        return switch (self.metric) {
            .security => security.securityColor(self.colors, universe.systemInfo(system).security_tenths),
            .ship_kills, .pod_kills, .npc_kills, .jumps => look.heatColor(self.colors, value, self.peak),
            .npc_delta => if (self.stats) |stats| look.deltaColor(self.colors, stats.systems[system.toInt()].npc_delta, self.peak) else self.colors.quiet_color,
            .sovereignty => self.holders.colorOf(self.colors, if (self.stats) |stats| stats.systems[system.toInt()].holder else null),
            .adm => look.admColor(self.colors, if (self.stats) |stats| stats.admTenths(system) else null),
            .faction_warfare => if (self.stats) |stats| look.warfareColor(self.colors, stats.warfare[system.toInt()]) else self.colors.quiet_color,
        };
    }

    /// Null outside Sovereignty and Faction Warfare, or unless one holder or occupier has both ends, so a grey gate marks where two meet.
    pub fn holderEdgeColor(self: *const MapPaint, first: SystemIndex, second: SystemIndex) ?u32 {
        const stats = self.stats orelse return null;
        if (self.metric == .faction_warfare) {
            const occupier = stats.warfare[first.toInt()].occupier orelse return null;
            if (occupier != stats.warfare[second.toInt()].occupier) return null;
            return look.factionColorOf(occupier);
        }
        if (self.metric != .sovereignty) return null;
        const holder = stats.systems[first.toInt()].holder orelse return null;
        if (holder != stats.systems[second.toInt()].holder) return null;
        return self.holders.colorOf(self.colors, holder);
    }
};

/// The busiest of `layout`'s systems by `metric`, which heat is measured against.
pub fn peakValue(layout: *const Layout, traffic: ?[]const SystemStats, metric: MapMetric) u32 {
    const systems = traffic orelse return 0;
    var peak: u32 = 0;
    for (layout.nodes[0..layout.node_count]) |node| peak = @max(peak, metric_segments.metricValue(metric, systems[node.system.toInt()]));
    return peak;
}

const testing = std.testing;

const DEFAULT_COLORS: MapColors = .{};

fn testPaint(metric: MapMetric, snapshot: ?*const Snapshot, holders: ownership.HolderRanks) MapPaint {
    return .{ .colors = &DEFAULT_COLORS, .metric = metric, .traffic = null, .span = null, .peak = 10, .holders = holders, .stats = snapshot };
}

test "the peak is the busiest system on the map, and zero before any figures" {
    var snapshot: Snapshot = try .init(testing.allocator);
    defer snapshot.deinit();
    var layout: Layout = .{};
    layout.nodes[0] = .{ .system = .fromInt(0), .x = 0, .y = 0 };
    layout.nodes[1] = .{ .system = .fromInt(1), .x = 0, .y = 0 };
    layout.node_count = 2;
    snapshot.systems[0].jumps = 4;
    snapshot.systems[1].jumps = 9;
    // Busier, but not on the map.
    snapshot.systems[2].jumps = 500;
    try testing.expectEqual(9, peakValue(&layout, snapshot.systems, .jumps));
    try testing.expectEqual(0, peakValue(&layout, null, .jumps));
}

test "markers that need ESI's figures stay quiet until they come" {
    try testing.expectEqual(DEFAULT_COLORS.quiet_color, testPaint(.npc_delta, null, .{}).markerColor(.fromInt(0), 5));
    try testing.expectEqual(DEFAULT_COLORS.quiet_color, testPaint(.adm, null, .{}).markerColor(.fromInt(0), 5));
    try testing.expectEqual(DEFAULT_COLORS.quiet_color, testPaint(.faction_warfare, null, .{}).markerColor(.fromInt(0), 5));
}

test "a sovereignty marker takes its holder's colour" {
    var snapshot: Snapshot = try .init(testing.allocator);
    defer snapshot.deinit();
    snapshot.systems[0].holder = .fromInt(3);
    snapshot.systems[1].holder = null;
    const held = [_]?stats_mod.HolderIndex{ .fromInt(3), null };
    const paint = testPaint(.sovereignty, &snapshot, .fromHolders(&DEFAULT_COLORS, &snapshot, &held, null));
    try testing.expectEqual(paint.holders.colorOf(&DEFAULT_COLORS, .fromInt(3)), paint.markerColor(.fromInt(0), 0));
    try testing.expectEqual(DEFAULT_COLORS.quiet_color, paint.markerColor(.fromInt(1), 0));
}

test "an ADM marker takes its hub's strength, and stays quiet without a hub" {
    var snapshot: Snapshot = try .init(testing.allocator);
    defer snapshot.deinit();
    snapshot.hubs[0] = .{ .adm_tenths = 10 };
    snapshot.hubs[1] = .{ .adm_tenths = 60 };
    const paint = testPaint(.adm, &snapshot, .{});
    try testing.expectEqual(DEFAULT_COLORS.low_adm_color, paint.markerColor(.fromInt(0), 0));
    try testing.expectEqual(DEFAULT_COLORS.high_adm_color, paint.markerColor(.fromInt(1), 0));
    try testing.expectEqual(DEFAULT_COLORS.quiet_color, paint.markerColor(.fromInt(2), 0));
}

test "a gate takes its holder's colour only when one holder has both ends" {
    var snapshot: Snapshot = try .init(testing.allocator);
    defer snapshot.deinit();
    snapshot.systems[0].holder = .fromInt(3);
    snapshot.systems[1].holder = .fromInt(3);
    snapshot.systems[2].holder = .fromInt(4);
    const held = [_]?stats_mod.HolderIndex{ .fromInt(3), .fromInt(3), .fromInt(4) };
    const paint = testPaint(.sovereignty, &snapshot, .fromHolders(&DEFAULT_COLORS, &snapshot, &held, null));
    try testing.expectEqual(paint.holders.colorOf(&DEFAULT_COLORS, .fromInt(3)), paint.holderEdgeColor(.fromInt(0), .fromInt(1)).?);
    try testing.expect(paint.holderEdgeColor(.fromInt(1), .fromInt(2)) == null);
    // Unclaimed at both ends.
    try testing.expect(paint.holderEdgeColor(.fromInt(3), .fromInt(4)) == null);
    try testing.expect(testPaint(.jumps, &snapshot, paint.holders).holderEdgeColor(.fromInt(0), .fromInt(1)) == null);
}

test "a warzone gate takes its occupier's colour only when one faction holds both ends" {
    var snapshot: Snapshot = try .init(testing.allocator);
    defer snapshot.deinit();
    snapshot.warfare[0].occupier = .caldari_state;
    snapshot.warfare[1].occupier = .caldari_state;
    snapshot.warfare[2].occupier = .minmatar_republic;
    const paint = testPaint(.faction_warfare, &snapshot, .{});
    try testing.expectEqual(look.factionColorOf(.caldari_state), paint.holderEdgeColor(.fromInt(0), .fromInt(1)).?);
    try testing.expect(paint.holderEdgeColor(.fromInt(1), .fromInt(2)) == null);
    try testing.expect(paint.holderEdgeColor(.fromInt(3), .fromInt(4)) == null);
}
