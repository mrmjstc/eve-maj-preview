//! How the game shows a system's security status: its colour on EVE's scale, and its text.
const std = @import("std");
const universe = @import("universe.zig");
const map_colors = @import("../config/map_colors.zig");
const color = @import("../util/color.zig");

const MapColors = map_colors.MapColors;

/// Fits securityText's longest result.
pub const SECURITY_TEXT_MAX = 8;
/// Raises -1.0's contrast against a popup's fill from 1.7:1 to 4.3:1.
const SECURITY_TEXT_LIGHTEN_PERCENT = 40;
/// EVE's own security colours, which a profile's start from; for text off the map.
pub const EVE_COLORS: MapColors = .{};

/// As the game shows it, e.g. "0.5" or "-0.4"; `buffer` holds what's returned.
pub fn securityText(buffer: *[SECURITY_TEXT_MAX]u8, security_tenths: i8) []const u8 {
    const magnitude = @abs(security_tenths);
    const sign = if (security_tenths < 0) "-" else "";
    return std.mem.print(buffer, "{s}{d}.{d}", .{ sign, magnitude / 10, magnitude % 10 }) catch unreachable;
}

/// The scale from 0.0 up, carried on through null security so a region's depths show.
pub fn securityColor(colors: *const MapColors, security_tenths: i8) u32 {
    if (security_tenths >= 0) return colors.securityColors()[@intCast(@min(security_tenths, MapColors.security_step_count - 1))];
    const depth: u32 = @min(@abs(@as(i32, security_tenths)), 10);
    return color.mix(colors.deepest_null_color, colors.security00_color, depth * 10);
}

/// For text on the dark panels: `securityColor`, lightened below high security, whose reds and oranges are too dark to read.
pub fn securityTextColor(colors: *const MapColors, security_tenths: i8) u32 {
    const shade = securityColor(colors, security_tenths);
    return if (security_tenths >= universe.HIGH_SECURITY_TENTHS) shade else color.lighten(shade, SECURITY_TEXT_LIGHTEN_PERCENT);
}

const testing = std.testing;

test "securityText reads as the game shows it" {
    var buffer: [SECURITY_TEXT_MAX]u8 = undefined;
    try testing.expectEqualStrings("0.5", securityText(&buffer, 5));
    try testing.expectEqualStrings("1.0", securityText(&buffer, 10));
    try testing.expectEqualStrings("-0.4", securityText(&buffer, -4));
}

test "securityColor keeps EVE's scale from 0.0 up" {
    try testing.expectEqual(EVE_COLORS.security00_color, securityColor(&EVE_COLORS, 0));
    try testing.expectEqual(EVE_COLORS.security05_color, securityColor(&EVE_COLORS, 5));
    try testing.expectEqual(EVE_COLORS.security10_color, securityColor(&EVE_COLORS, 10));
    try testing.expectEqual(EVE_COLORS.security10_color, securityColor(&EVE_COLORS, 14));
}

test "securityColor tells null security's depths apart" {
    try testing.expectEqual(EVE_COLORS.deepest_null_color, securityColor(&EVE_COLORS, -10));
    try testing.expect(securityColor(&EVE_COLORS, -1) != securityColor(&EVE_COLORS, -5));
    try testing.expect(securityColor(&EVE_COLORS, -5) != securityColor(&EVE_COLORS, -10));
    try testing.expectEqual(securityColor(&EVE_COLORS, -10), securityColor(&EVE_COLORS, -12));
}

test "security text lightens only what's below high security" {
    try testing.expectEqual(securityColor(&EVE_COLORS, 5), securityTextColor(&EVE_COLORS, 5));
    try testing.expectEqual(securityColor(&EVE_COLORS, 9), securityTextColor(&EVE_COLORS, 9));
    try testing.expect(securityTextColor(&EVE_COLORS, 4) != securityColor(&EVE_COLORS, 4));
    try testing.expect(securityTextColor(&EVE_COLORS, -10) != securityColor(&EVE_COLORS, -10));
}
