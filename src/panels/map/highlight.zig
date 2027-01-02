//! What one setting changes on the map, and pointing it out on a preview by dimming the rest; no I/O.
const std = @import("std");
const config_mod = @import("../../config.zig");
const look = @import("look.zig");

const Config = config_mod.Config;
const MapColors = config_mod.MapColors;

/// How far the rest fades into the background.
const DIM_PERCENT = 68;
/// The difference between two renders, out of 255, below which a pixel counts as unchanged.
const UNCHANGED_DIFFERENCE = 3;
/// The difference from which a pixel is lit in full, low enough for the faint fill of a storm's area.
const LIT_DIFFERENCE = 20;

pub const Color = std.meta.FieldEnum(MapColors);

/// What a preview points out.
pub const Focus = union(enum) {
    color: Color,
    /// The ten colours alliances take when their logo gives none.
    alliance_colors,
    /// The active client's colour, which MapColors doesn't hold.
    active_client_color,
    system_names,
    /// What marks the system or region clicked.
    selection,
    gates,
    /// Every security level's colour.
    security,
    /// The colours of kills and jumps.
    activity,
    layer: look.Layer,
    /// Every layer the map fetches from CCP and EVE-Scout.
    live_data,
    neighboring_systems,
};

/// Swaps the colours `focus` stands for with their opposites, so a second render differs only where they show; false when it has none.
pub fn swapColors(config: *Config, colors: *MapColors, focus: Focus) bool {
    switch (focus) {
        // Everything is drawn on it, so there's nothing to set apart.
        .color => |color| if (color == .background_color) return false else swapColor(colors, color),
        .alliance_colors => swapEach(colors, &.{ .alliance1_color, .alliance2_color, .alliance3_color, .alliance4_color, .alliance5_color, .alliance6_color, .alliance7_color, .alliance8_color, .alliance9_color, .alliance10_color }),
        .active_client_color => config.map_panel.active_client_color = opposite(config.mapActiveColor()),
        .system_names => swapEach(colors, &.{ .system_name_color, .highlighted_name_color, .selected_name_color }),
        .selection => swapEach(colors, &.{ .selection_ring_color, .selected_system_color, .highlighted_gate_color }),
        .gates => swapEach(colors, &.{ .local_gate_color, .constellation_gate_color, .region_gate_color }),
        .security => swapEach(colors, &.{ .deepest_null_color, .security00_color, .security01_color, .security02_color, .security03_color, .security04_color, .security05_color, .security06_color, .security07_color, .security08_color, .security09_color, .security10_color }),
        .activity => swapEach(colors, &.{ .quiet_color, .low_activity_color, .high_activity_color, .small_drop_color, .large_drop_color }),
        .layer => |layer| swapLayer(colors, layer),
        .live_data => for ([_]look.Layer{ .storms, .incursions, .sov_timers, .wormholes }) |layer| swapLayer(colors, layer),
        .neighboring_systems => return false,
    }
    return true;
}

/// How much each pixel is lit, from 0 to 255, by how far `swapped` differs from `normal`; all three are the same length.
pub fn weighDifference(weights: []u8, normal: []const u32, swapped: []const u32) void {
    for (weights, normal, swapped) |*weight, first, second| {
        var difference: u32 = 0;
        for ([_]u5{ 24, 16, 8, 0 }) |shift| {
            const first_channel: u8 = @truncate(first >> shift);
            const second_channel: u8 = @truncate(second >> shift);
            difference = @max(difference, @abs(@as(i32, first_channel) - second_channel));
        }
        const above: u32 = @min(difference, LIT_DIFFERENCE) -| UNCHANGED_DIFFERENCE;
        weight.* = @intCast(above * 255 / (LIT_DIFFERENCE - UNCHANGED_DIFFERENCE));
    }
}

/// Dims `pixels` where `weights` is 0, and shows `lit` where it's 255.
/// `lit`: `pixels` too, unless what's lit isn't on the map itself; both premultiplied.
/// `background`: null on a clear map, whose pixels fade out instead.
/// `strength_percent`: how much of what's lit shows.
pub fn apply(pixels: []u32, lit: []const u32, weights: []const u8, background: ?u32, strength_percent: u32) void {
    for (pixels, lit, weights) |*pixel, lit_pixel, weight| {
        const dimmed = mixPremultiplied(background orelse 0, pixel.*, DIM_PERCENT * 255 / 100);
        pixel.* = mixPremultiplied(lit_pixel, dimmed, @as(u32, weight) * strength_percent / 100);
    }
}

fn swapLayer(colors: *MapColors, layer: look.Layer) void {
    swapEach(colors, switch (layer) {
        .storms => &.{ .electric_storm_color, .exotic_storm_color, .gamma_storm_color, .plasma_storm_color },
        .incursions => &.{.incursion_color},
        .sov_timers => &.{.sov_timer_color},
        .wormholes => &.{.wormhole_color},
        .ansiblex => &.{.ansiblex_color},
        .kills => &.{.kill_color},
        .intel => &.{ .intel_color, .clear_intel_color },
        .region_dividers => &.{.region_divider_color},
    });
}

fn swapEach(colors: *MapColors, swapped: []const Color) void {
    for (swapped) |color| swapColor(colors, color);
}

fn swapColor(colors: *MapColors, color: Color) void {
    switch (color) {
        inline else => |field| @field(colors, @tagName(field)) = opposite(@field(colors, @tagName(field))),
    }
}

/// Black or white in each channel, whichever is further.
fn opposite(argb: u32) u32 {
    var result: u32 = argb & 0xFF00_0000;
    for ([_]u5{ 16, 8, 0 }) |shift| {
        const channel: u8 = @truncate(argb >> shift);
        if (channel < 128) result |= @as(u32, 0xFF) << shift;
    }
    return result;
}

/// `weight`: of `first`, from 0 to 255.
fn mixPremultiplied(first: u32, second: u32, weight: u32) u32 {
    var result: u32 = 0;
    for ([_]u5{ 24, 16, 8, 0 }) |shift| {
        const first_channel: u32 = first >> shift & 0xFF;
        const second_channel: u32 = second >> shift & 0xFF;
        result |= (first_channel * weight + second_channel * (255 - weight) + 127) / 255 << shift;
    }
    return result;
}

const testing = std.testing;

fn testConfig() Config {
    return .{ .allocator = testing.allocator, .profile_name = "" };
}

test "each focus swaps only the colours it stands for" {
    const cases = [_]struct { focus: Focus, swapped: []const Color }{
        .{ .focus = .{ .color = .kill_color }, .swapped = &.{.kill_color} },
        .{ .focus = .{ .layer = .intel }, .swapped = &.{ .intel_color, .clear_intel_color } },
        .{ .focus = .system_names, .swapped = &.{ .system_name_color, .highlighted_name_color, .selected_name_color } },
        .{ .focus = .gates, .swapped = &.{ .local_gate_color, .constellation_gate_color, .region_gate_color } },
        .{ .focus = .{ .color = .background_color }, .swapped = &.{} },
        .{ .focus = .neighboring_systems, .swapped = &.{} },
    };
    for (cases) |case| {
        var config = testConfig();
        const before: MapColors = .{};
        var after = before;
        try testing.expectEqual(case.swapped.len > 0, swapColors(&config, &after, case.focus));
        inline for (comptime std.enums.values(Color)) |color| {
            const is_swapped = std.mem.findScalar(Color, case.swapped, color) != null;
            try testing.expectEqual(is_swapped, @field(before, @tagName(color)) != @field(after, @tagName(color)));
        }
    }
}

test "the active client's colour is swapped in the settings, as it isn't one of the map's" {
    var config = testConfig();
    var colors: MapColors = .{};
    const before = config.mapActiveColor();
    try testing.expect(swapColors(&config, &colors, .active_client_color));
    try testing.expect(config.mapActiveColor() != before);
    try testing.expectEqual(MapColors{}, colors);
}

test "a swapped colour differs by at least half in every channel, so even a faint fill shows it" {
    for ([_]u32{ 0xFF000000, 0xFFFFFFFF, 0xFF808080, 0xFF7F7F7F, 0xFF12C8E0 }) |argb| {
        const swapped = opposite(argb);
        for ([_]u5{ 16, 8, 0 }) |shift| {
            const before: u8 = @truncate(argb >> shift);
            const after: u8 = @truncate(swapped >> shift);
            try testing.expect(@abs(@as(i32, before) - after) >= 127);
        }
        try testing.expectEqual(0xFF, swapped >> 24);
    }
}

test "what differs keeps its colour and the rest dims toward the background" {
    const background: u32 = 0xFF101010;
    const normal = [_]u32{ 0xFFF0F0F0, 0xFFF0F0F0, background };
    const swapped = [_]u32{ 0xFF000000, 0xFFF0F0F0, background };
    var weights: [normal.len]u8 = undefined;
    weighDifference(&weights, &normal, &swapped);
    try testing.expectEqual([_]u8{ 255, 0, 0 }, weights);
    var pixels = normal;
    apply(&pixels, &normal, &weights, background, 100);
    try testing.expectEqual(normal[0], pixels[0]);
    try testing.expect(pixels[1] & 0xFF > 0x10 and pixels[1] & 0xFF < 0x80);
    try testing.expectEqual(background, pixels[2]);
}

test "a clear map's dimmed pixels fade out, and stay premultiplied" {
    const normal = [_]u32{ 0xFFF0F0F0, 0 };
    var pixels = normal;
    apply(&pixels, &normal, &.{ 0, 0 }, null, 100);
    const alpha = pixels[0] >> 24;
    try testing.expect(alpha > 0 and alpha < 0xFF);
    try testing.expect(pixels[0] & 0xFF <= alpha);
    try testing.expectEqual(0, pixels[1]);
}
