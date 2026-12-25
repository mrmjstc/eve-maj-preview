//! The marks the Map Panel draws: system markers, rings, gates, exits and intel halos.
const std = @import("std");
const layout = @import("layout.zig");
const map_colors = @import("../config/map_colors.zig");
const color = @import("../util/color.zig");
const pixel_buffer = @import("../util/pixel_buffer.zig");

const MapColors = map_colors.MapColors;

/// A system's marker, before the marker scale; the Map Panel grows a busy one.
pub const NODE_RADIUS: f32 = 3.5;
/// Just outside a client's ring, so neither hides the other; before the marker scale.
const INTEL_HALO_RADIUS: f32 = 11;
/// Before the marker scale.
const INTEL_HALO_PEAK_RADIUS: f32 = 20;
/// Around a marked system's marker.
pub const RING_GAP: f32 = 3;
pub const RING_THICKNESS: f32 = 1.5;
const EXIT_RADIUS: f32 = 2;

pub fn intelColor(colors: *const MapColors, is_clear: bool) u32 {
    return if (is_clear) colors.clear_intel_color else colors.intel_color;
}

/// At its largest when new, shrinking evenly to its resting size over `shrink_ms`.
pub fn intelHaloRadius(age_ms: u64, shrink_ms: u64) f32 {
    if (age_ms >= shrink_ms) return INTEL_HALO_RADIUS;
    const share_left = @as(f32, @floatFromInt(shrink_ms - age_ms)) / @as(f32, @floatFromInt(shrink_ms));
    return INTEL_HALO_RADIUS + (INTEL_HALO_PEAK_RADIUS - INTEL_HALO_RADIUS) * share_left;
}

pub fn drawIntelHalo(canvas: pixel_buffer.Canvas, x: i32, y: i32, radius: f32, shade: u32, freshness_percent: u64) void {
    pixel_buffer.fillCircle(canvas, x, y, radius, intelHaloColor(shade, freshness_percent));
    pixel_buffer.drawRing(canvas, x, y, radius, RING_THICKNESS, intelRimColor(shade, freshness_percent));
}

/// A gate between regions takes an exit's colour, as it's the same gate with both ends shown.
pub fn edgeColor(colors: *const MapColors, kind: layout.GateKind) u32 {
    return switch (kind) {
        .within_constellation => colors.local_gate_color,
        .within_region => colors.constellation_gate_color,
        .between_regions => colors.region_gate_color,
    };
}

/// The stub from a system to where its gate to a region not shown points.
pub fn drawExit(canvas: pixel_buffer.Canvas, node: layout.Node, exit: layout.Exit, exit_color: u32) void {
    pixel_buffer.drawLine(canvas, node.x, node.y, exit.x, exit.y, exit_color);
    pixel_buffer.fillCircle(canvas, exit.x, exit.y, EXIT_RADIUS, exit_color);
}

/// A pin's halo fill, fainter as it ages; kept faint so lines and names read through it.
fn intelHaloColor(shade: u32, freshness_percent: u64) u32 {
    const alpha: u8 = @intCast(15 + freshness_percent * 30 / 100);
    return color.withAlpha(shade, alpha);
}

/// The rim that makes a pin's halo stand out, fainter as it ages.
fn intelRimColor(shade: u32, freshness_percent: u64) u32 {
    const alpha: u8 = @intCast(60 + freshness_percent * 195 / 100);
    return color.withAlpha(shade, alpha);
}

const testing = std.testing;

test "an intel halo shrinks from its peak and then rests" {
    try testing.expectEqual(INTEL_HALO_PEAK_RADIUS, intelHaloRadius(0, 60_000));
    const halfway = intelHaloRadius(30_000, 60_000);
    try testing.expectApproxEqAbs((INTEL_HALO_PEAK_RADIUS + INTEL_HALO_RADIUS) / 2, halfway, 0.01);
    try testing.expectEqual(INTEL_HALO_RADIUS, intelHaloRadius(60_000, 60_000));
    try testing.expectEqual(INTEL_HALO_RADIUS, intelHaloRadius(120_000, 60_000));
    try testing.expectEqual(INTEL_HALO_RADIUS, intelHaloRadius(0, 0));
}
