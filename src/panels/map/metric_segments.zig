//! Which metrics each of the map's metric bar segments shows, and the value a metric reads from a system; no I/O.
const std = @import("std");
const types = @import("../../config/types.zig");
const stats_mod = @import("../../map/stats.zig");

const MapMetric = types.MapMetric;
const SystemStats = stats_mod.SystemStats;

/// Left to right.
pub const SEGMENT_ORDER = std.enums.values(MetricSegment);

/// A button in the bar along the map's bottom; one with a second metric flips to it when clicked again.
pub const MetricSegment = enum { security, kills, npc, jumps, sovereignty, faction_warfare };

/// The metric `segment` shows: the map's `current` one if it belongs to the segment, else the segment's first.
pub fn shownMetric(segment: MetricSegment, current: MapMetric) MapMetric {
    return if (segmentOf(current) == segment) current else segmentMetrics(segment)[0];
}

pub fn segmentOf(metric: MapMetric) MetricSegment {
    return switch (metric) {
        .security => .security,
        .ship_kills, .pod_kills => .kills,
        .npc_kills, .npc_delta => .npc,
        .jumps => .jumps,
        .sovereignty, .adm => .sovereignty,
        .faction_warfare => .faction_warfare,
    };
}

/// A click on the segment showing `current` moves on to its next metric; on any other, picks that segment's first.
pub fn metricAfterClick(current: MapMetric, segment: MetricSegment) MapMetric {
    const metrics = segmentMetrics(segment);
    const index = std.mem.findScalar(MapMetric, metrics, current) orelse return metrics[0];
    return metrics[(index + 1) % metrics.len];
}

/// Those the span bar sums over a longer span; NPC delta is ESI's change on the hour, so it isn't one.
pub fn isSpannedMetric(metric: MapMetric) bool {
    return switch (metric) {
        .ship_kills, .pod_kills, .npc_kills, .jumps => true,
        .security, .npc_delta, .sovereignty, .adm, .faction_warfare => false,
    };
}

/// Zero for a metric that colours by the system rather than its traffic.
pub fn metricValue(metric: MapMetric, stats: SystemStats) u32 {
    return switch (metric) {
        .security, .sovereignty, .adm, .faction_warfare => 0,
        .ship_kills => stats.ship_kills,
        .pod_kills => stats.pod_kills,
        .npc_kills => stats.npc_kills,
        .npc_delta => @abs(stats.npc_delta),
        .jumps => stats.jumps,
    };
}

/// The metrics a segment shows; a first click picks the first.
fn segmentMetrics(segment: MetricSegment) []const MapMetric {
    return switch (segment) {
        .security => &.{.security},
        .kills => &.{ .ship_kills, .pod_kills },
        .npc => &.{ .npc_kills, .npc_delta },
        .jumps => &.{.jumps},
        .sovereignty => &.{ .sovereignty, .adm },
        .faction_warfare => &.{.faction_warfare},
    };
}

const testing = std.testing;

test "metricValue counts ships and pods apart, and Security counts nothing" {
    const stats: SystemStats = .{ .ship_kills = 3, .pod_kills = 2, .npc_kills = 40, .jumps = 9 };
    try testing.expectEqual(3, metricValue(.ship_kills, stats));
    try testing.expectEqual(2, metricValue(.pod_kills, stats));
    try testing.expectEqual(40, metricValue(.npc_kills, stats));
    try testing.expectEqual(9, metricValue(.jumps, stats));
    try testing.expectEqual(0, metricValue(.security, stats));
}

test "every metric sits in its own segment's list" {
    for (std.enums.values(MapMetric)) |metric| {
        try testing.expect(std.mem.findScalar(MapMetric, segmentMetrics(segmentOf(metric)), metric) != null);
    }
}

test "a segment shows the map's metric while it's that segment's, and its first otherwise" {
    try testing.expectEqual(MapMetric.npc_delta, shownMetric(.npc, .npc_delta));
    try testing.expectEqual(MapMetric.npc_kills, shownMetric(.npc, .jumps));
    try testing.expectEqual(MapMetric.security, shownMetric(.security, .security));
}

test "a second click on a segment flips to its other metric, and another segment starts at its first" {
    try testing.expectEqual(MapMetric.ship_kills, metricAfterClick(.security, .kills));
    try testing.expectEqual(MapMetric.pod_kills, metricAfterClick(.ship_kills, .kills));
    try testing.expectEqual(MapMetric.ship_kills, metricAfterClick(.pod_kills, .kills));
    try testing.expectEqual(MapMetric.adm, metricAfterClick(.sovereignty, .sovereignty));
    try testing.expectEqual(MapMetric.jumps, metricAfterClick(.jumps, .jumps));
    try testing.expectEqual(MapMetric.jumps, metricAfterClick(.pod_kills, .jumps));
}

test "only the traffic metrics a span sums take the span bar" {
    try testing.expect(isSpannedMetric(.ship_kills));
    try testing.expect(isSpannedMetric(.jumps));
    try testing.expect(!isSpannedMetric(.npc_delta));
    try testing.expect(!isSpannedMetric(.security));
}
