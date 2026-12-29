//! The colours the Map Panel draws the map in.
const std = @import("std");
const palette = @import("../palette.zig");
const wire = @import("wire.zig");
const color = @import("../util/color.zig");

pub const MapColors = struct {
    /// Also the dark edge round names, markers and lines.
    background_color: u32 = palette.BACKGROUND,
    grid_dot_color: u32 = palette.PANEL,
    /// A name with nothing happening at it, and a region's on the New Eden map.
    system_name_color: u32 = palette.HINT_TEXT,
    /// A name with something at it: the mouse, a client, intel or a jump range.
    highlighted_name_color: u32 = palette.TEXT,
    selected_name_color: u32 = palette.WHITE,
    /// Muted, so it reads as a heading rather than a system.
    region_name_color: u32 = palette.BORDER_STRONG,
    /// For a client whose character has no colour of its own; the active one takes Config.mapActiveColor.
    client_color: u32 = palette.TEXT,

    /// The disc behind the selected system.
    selected_system_color: u32 = color.mix(palette.BORDER, palette.CARD_BORDER, 50),
    /// Round the selected or hovered system or region.
    selection_ring_color: u32 = palette.WHITE,
    /// The gates of the hovered and selected systems.
    highlighted_gate_color: u32 = color.mix(palette.TEXT, palette.TEXT_SECONDARY, 50),
    ping_color: u32 = palette.WHITE,

    /// Within a constellation, and between regions on the New Eden map.
    local_gate_color: u32 = color.mix(palette.BORDER_STRONG, palette.BORDER, 60),
    constellation_gate_color: u32 = 0xFF6E5A7A,
    /// Pale sand, kept off the default accent's amber.
    region_gate_color: u32 = 0xFFD3C49C,
    /// Barely off the background, so it reads as a seam rather than another gate.
    region_divider_color: u32 = 0xFF2A2B2F,
    /// Mint; arched, so it reads apart from the storms' green areas.
    ansiblex_color: u32 = 0xFF4ED8A8,
    /// Periwinkle, for Thera's and Turnur's stubs; dashed, so it reads apart from an exit's sand.
    wormhole_color: u32 = 0xFF9AA4FF,

    /// -1.0, a darker red than 0.0's: EVE paints null security all one red, which says nothing across a null region.
    deepest_null_color: u32 = 0xFF8E0A12,
    security00_color: u32 = 0xFFF00000,
    security01_color: u32 = 0xFFD73000,
    security02_color: u32 = 0xFFF04800,
    security03_color: u32 = 0xFFF06000,
    security04_color: u32 = 0xFFD77700,
    security05_color: u32 = 0xFFEFEF00,
    security06_color: u32 = 0xFF8FEF2F,
    security07_color: u32 = 0xFF00F000,
    security08_color: u32 = 0xFF00EF47,
    security09_color: u32 = 0xFF48F0C0,
    security10_color: u32 = 0xFF2FEFEF,

    /// A system with no traffic, no holder or no figures yet; brighter than the gates so its dot shows, but below system_name_color.
    quiet_color: u32 = color.mix(palette.MUTED, palette.BORDER_STRONG, 50),
    low_activity_color: u32 = palette.CAUTION,
    high_activity_color: u32 = 0xFFFF3B30,
    /// Where NPC kills fell a little on the hour.
    small_drop_color: u32 = 0xFF6FA8DC,
    /// Where NPC kills fell the most on the hour.
    large_drop_color: u32 = 0xFF3D6FF2,

    /// alliance1 to 10 are for holders with neither a faction's nor a logo's colour, by their rank on the map.
    alliance1_color: u32 = 0xFF4F9DFF,
    alliance2_color: u32 = 0xFFFF7A59,
    alliance3_color: u32 = 0xFF54D18C,
    alliance4_color: u32 = 0xFFE8C547,
    alliance5_color: u32 = 0xFFC77DFF,
    alliance6_color: u32 = 0xFF3FD0D8,
    alliance7_color: u32 = 0xFFFF6FAE,
    alliance8_color: u32 = 0xFF9CCB3B,
    alliance9_color: u32 = 0xFFB08D6E,
    alliance10_color: u32 = 0xFF8E9BFF,
    /// For holders ranked past those ten.
    other_holder_color: u32 = palette.MUTED,
    /// The weakest sov hubs, at ADM 1.0; orange, so its blend into high_adm_color never passes through quiet_color's grey.
    low_adm_color: u32 = 0xFFFF7A2E,
    /// The strongest sov hubs, at ADM 6.0.
    high_adm_color: u32 = 0xFF3FCF7F,

    electric_storm_color: u32 = 0xFF3FE0E0,
    exotic_storm_color: u32 = 0xFFB58CFF,
    gamma_storm_color: u32 = 0xFF66E07F,
    plasma_storm_color: u32 = 0xFFFF9D45,
    /// Chartreuse, the widest gap left between the storms' and intel's colours.
    incursion_color: u32 = 0xFFB5F23A,
    /// Sky blue, clear of the storms' cyan and intel's red and yellow; its square shape does the rest.
    sov_timer_color: u32 = 0xFF5CB8FF,
    /// Deep orange, between intel's red and the plasma storm's orange; its triangle sets it apart from both.
    kill_color: u32 = 0xFFFF6E40,
    intel_color: u32 = 0xFFFF4B3E,
    /// Intel that calls its system clear.
    clear_intel_color: u32 = 0xFFFFD23F,
    /// Amber, laid faintly under the gates like a highlighter's stroke.
    route_color: u32 = 0xFFFFC857,
    /// Reads through every marker colour, and is apart from intel's red and yellow.
    avoided_color: u32 = palette.WHITE,
    /// Magenta, which no security, activity or intel colour comes near.
    jump_range_color: u32 = 0xFFFF4FD8,
    /// Dims what a jump range doesn't reach, a step below quiet_color.
    out_of_range_color: u32 = palette.ROW_HOVER,

    pub const alliance_color_count = 10;
    /// 0.0 to 1.0, in tenths.
    pub const security_step_count = 11;

    /// The map draws every colour solid, so a hand-edited alpha would only blend wrongly.
    pub fn validate(self: *MapColors) void {
        inline for (@typeInfo(MapColors).@"struct".field_names) |name| @field(self, name) |= 0xFF00_0000;
    }

    /// From 0.0 up to 1.0.
    pub fn securityColors(self: *const MapColors) [security_step_count]u32 {
        return .{
            self.security00_color,
            self.security01_color,
            self.security02_color,
            self.security03_color,
            self.security04_color,
            self.security05_color,
            self.security06_color,
            self.security07_color,
            self.security08_color,
            self.security09_color,
            self.security10_color,
        };
    }

    /// By rank, the largest holder without a colour of its own first.
    pub fn allianceColors(self: *const MapColors) [alliance_color_count]u32 {
        return .{
            self.alliance1_color,
            self.alliance2_color,
            self.alliance3_color,
            self.alliance4_color,
            self.alliance5_color,
            self.alliance6_color,
            self.alliance7_color,
            self.alliance8_color,
            self.alliance9_color,
            self.alliance10_color,
        };
    }

    pub const Wire = wire.Wire(MapColors);
};

const testing = std.testing;

test "every default colour is already solid" {
    const defaults: MapColors = .{};
    var validated = defaults;
    validated.validate();
    try testing.expectEqual(defaults, validated);
}

test "validate makes a see-through colour solid, keeping its RGB" {
    var colors: MapColors = .{ .intel_color = 0x40123456, .alliance10_color = 0x00ABCDEF };
    colors.validate();
    try testing.expectEqual(0xFF123456, colors.intel_color);
    try testing.expectEqual(0xFFABCDEF, colors.alliance10_color);
}

test "the security and alliance colours come out in their numbers' order" {
    const colors: MapColors = .{ .security00_color = 0xFF000001, .security10_color = 0xFF000002, .alliance1_color = 0xFF000003, .alliance10_color = 0xFF000004 };
    const levels = colors.securityColors();
    try testing.expectEqual(0xFF000001, levels[0]);
    try testing.expectEqual(0xFF000002, levels[levels.len - 1]);
    const alliances = colors.allianceColors();
    try testing.expectEqual(0xFF000003, alliances[0]);
    try testing.expectEqual(0xFF000004, alliances[alliances.len - 1]);
}

test "colours save as hex by their camelCase names, and load back" {
    const saved: MapColors = .{ .security05_color = 0xFF010203, .alliance3_color = 0xFF040506, .jump_range_color = 0xFF070809 };
    const json = try std.json.Stringify.valueAlloc(testing.allocator, wire.toWire(MapColors, saved), .{});
    defer testing.allocator.free(json);
    try testing.expect(std.mem.containsAtLeast(u8, json, 1, "\"security05Color\":\"0xFF010203\""));
    const parsed = try wire.parse(MapColors.Wire, testing.allocator, json);
    defer parsed.deinit();
    try testing.expectEqual(saved, try wire.fromWire(MapColors, parsed.value, testing.allocator));
}
