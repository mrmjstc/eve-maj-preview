//! Ready-made sets of map colours, offered above the colours themselves in the configuration window.
const std = @import("std");
const map_colors = @import("map_colors.zig");

const MapColors = map_colors.MapColors;

/// Told apart by blue against yellow and by lightness, which deuteranopia and protanopia leave intact.
const RED_GREEN: MapColors = .{
    .constellation_gate_color = 0xFF787936,
    .region_gate_color = 0xFFF0E3A7,
    .ansiblex_color = 0xFF05B589,
    .wormhole_color = 0xFF6899ED,
    .deepest_null_color = 0xFF85380A,
    .security00_color = 0xFFD55E00,
    .security01_color = 0xFFE8982B,
    .security02_color = 0xFFEDAF48,
    .security03_color = 0xFFF2C665,
    .security04_color = 0xFFF8DE82,
    .security05_color = 0xFF2F6FD0,
    .security06_color = 0xFF3F87DC,
    .security07_color = 0xFF559FE6,
    .security08_color = 0xFF74B6EE,
    .security09_color = 0xFF9BCDF5,
    .security10_color = 0xFFC8E4FB,
    .low_activity_color = 0xFFFBE7A0,
    .high_activity_color = 0xFFE86A00,
    .small_drop_color = 0xFF9CCBEF,
    .large_drop_color = 0xFF2F6FD0,
    .alliance1_color = 0xFFBBFB3B,
    .alliance2_color = 0xFF325FED,
    .alliance3_color = 0xFF746A2A,
    .alliance4_color = 0xFF7ACDFD,
    .alliance5_color = 0xFF6E989C,
    .alliance6_color = 0xFF9A9D13,
    .alliance7_color = 0xFFD1BD92,
    .alliance8_color = 0xFF5B6595,
    .alliance9_color = 0xFF6997FD,
    .alliance10_color = 0xFF90FFF2,
    .low_adm_color = 0xFFE86A00,
    .high_adm_color = 0xFFFBE7A0,
    .electric_storm_color = 0xFF4CBACC,
    .exotic_storm_color = 0xFF8B64F0,
    .gamma_storm_color = 0xFFADFFE2,
    .plasma_storm_color = 0xFFC57430,
    .incursion_color = 0xFFE5C000,
    .sov_timer_color = 0xFF127FFE,
    .kill_color = 0xFFFFAD76,
    .intel_color = 0xFFF2552B,
    .clear_intel_color = 0xFF28979F,
    .route_color = 0xFFFFF911,
    .jump_range_color = 0xFFF6A1FB,
};

/// Told apart by red against teal and by lightness, which tritanopia leaves intact.
const BLUE_YELLOW: MapColors = .{
    .constellation_gate_color = 0xFFAD6E52,
    .region_gate_color = 0xFFE9B688,
    .ansiblex_color = 0xFF3FD8BF,
    .wormhole_color = 0xFFA499C4,
    .deepest_null_color = 0xFF8A1226,
    .security00_color = 0xFFE0203A,
    .security01_color = 0xFFF28C55,
    .security02_color = 0xFFF5A673,
    .security03_color = 0xFFF8C093,
    .security04_color = 0xFFFBD9B4,
    .security05_color = 0xFF0B7F80,
    .security06_color = 0xFF17999A,
    .security07_color = 0xFF33B3B2,
    .security08_color = 0xFF5CCBC9,
    .security09_color = 0xFF8FE2DE,
    .security10_color = 0xFFC6F7F3,
    .low_activity_color = 0xFFFBD9A8,
    .high_activity_color = 0xFFF0203A,
    .small_drop_color = 0xFFA6E8E4,
    .large_drop_color = 0xFF0E9AA0,
    .alliance1_color = 0xFF3C7B0C,
    .alliance2_color = 0xFFDDF4A0,
    .alliance3_color = 0xFFFE7251,
    .alliance4_color = 0xFFFAACC6,
    .alliance5_color = 0xFFB72A4F,
    .alliance6_color = 0xFF16F885,
    .alliance7_color = 0xFF8E3AB7,
    .alliance8_color = 0xFF99903C,
    .alliance9_color = 0xFF9FC298,
    .alliance10_color = 0xFF3E8AF2,
    .low_adm_color = 0xFFF0203A,
    .high_adm_color = 0xFFFBD9A8,
    .electric_storm_color = 0xFF3DF3F7,
    .exotic_storm_color = 0xFF9B5BF3,
    .gamma_storm_color = 0xFF75B580,
    .plasma_storm_color = 0xFFEA6A20,
    .incursion_color = 0xFFF1ED8E,
    .sov_timer_color = 0xFF309FFD,
    .kill_color = 0xFFEB9B5E,
    .intel_color = 0xFFF90C0A,
    .clear_intel_color = 0xFF10F0F7,
    .route_color = 0xFFFFEBAF,
    .jump_range_color = 0xFFA661BB,
};

const HIGH_CONTRAST: MapColors = .{
    .background_color = 0xFF000000,
    .grid_dot_color = 0xFF2A2A2A,
    .system_name_color = 0xFFFFFFFF,
    .highlighted_name_color = 0xFFFFE600,
    .selected_name_color = 0xFF00F0FF,
    .region_name_color = 0xFFB8B8B8,
    .client_color = 0xFFFFFFFF,
    .selected_system_color = 0xFF5A5A5A,
    .selection_ring_color = 0xFFFFFFFF,
    .highlighted_gate_color = 0xFFFFFFFF,
    .local_gate_color = 0xFFA6A6A6,
    .constellation_gate_color = 0xFFC58CFF,
    .region_gate_color = 0xFFFFD966,
    .region_divider_color = 0xFF404040,
    .ansiblex_color = 0xFF00FF9C,
    .wormhole_color = 0xFF8FA8FF,
    .deepest_null_color = 0xFFD1203A,
    .security00_color = 0xFFFF3B3B,
    .security01_color = 0xFFFF7A2E,
    .security02_color = 0xFFFF902B,
    .security03_color = 0xFFFFA41F,
    .security04_color = 0xFFFFBE1A,
    .security05_color = 0xFFFFF200,
    .security06_color = 0xFFB6FF3C,
    .security07_color = 0xFF4DFF4D,
    .security08_color = 0xFF2BFF8C,
    .security09_color = 0xFF4DFFD2,
    .security10_color = 0xFF5CF5FF,
    .quiet_color = 0xFFA0A0A0,
    .low_activity_color = 0xFFFFF200,
    .small_drop_color = 0xFF9AD4FF,
    .large_drop_color = 0xFF4D8DFF,
    .alliance1_color = 0xFF5CA8FF,
    .alliance2_color = 0xFFFF8566,
    .alliance3_color = 0xFF3DFF9E,
    .alliance4_color = 0xFFFFE24D,
    .alliance5_color = 0xFFD08CFF,
    .alliance6_color = 0xFF2EF2FF,
    .alliance7_color = 0xFFFF75C3,
    .alliance8_color = 0xFFB8F53D,
    .alliance9_color = 0xFFD9B08C,
    .alliance10_color = 0xFFB3BCFF,
    .other_holder_color = 0xFFC0C0C0,
    .low_adm_color = 0xFFFF8A2E,
    .high_adm_color = 0xFF4DFF8C,
    .electric_storm_color = 0xFF00FFFF,
    .exotic_storm_color = 0xFFC79BFF,
    .gamma_storm_color = 0xFF5CFF7A,
    .plasma_storm_color = 0xFFFFA03A,
    .incursion_color = 0xFFD4FF2A,
    .sov_timer_color = 0xFF5CC8FF,
    .kill_color = 0xFFFF8A4D,
    .intel_color = 0xFFFF3B3B,
    .clear_intel_color = 0xFFFFE600,
    .route_color = 0xFFFFF3B0,
    .jump_range_color = 0xFFFF5CE6,
    .out_of_range_color = 0xFF4A4A4A,
};

/// The defaults' hues at about half their strength, spread apart where softening ran two together.
const MUTED: MapColors = .{
    .constellation_gate_color = 0xFFAC844A,
    .region_gate_color = 0xFFECCE84,
    .ansiblex_color = 0xFF82B694,
    .wormhole_color = 0xFF757993,
    .deepest_null_color = 0xFF662F2A,
    .security00_color = 0xFFAE5246,
    .security01_color = 0xFFB66946,
    .security02_color = 0xFFB2644D,
    .security03_color = 0xFFB57052,
    .security04_color = 0xFFA67852,
    .security05_color = 0xFFD1D385,
    .security06_color = 0xFF9DCB7E,
    .security07_color = 0xFF79C873,
    .security08_color = 0xFF7AC77E,
    .security09_color = 0xFF88CBB2,
    .security10_color = 0xFF85CBCA,
    .low_activity_color = 0xFFCDBE7E,
    .high_activity_color = 0xFFD26A5F,
    .small_drop_color = 0xFF7994AE,
    .large_drop_color = 0xFF506BA9,
    .alliance1_color = 0xFF507CB4,
    .alliance2_color = 0xFFE6948D,
    .alliance3_color = 0xFF88E4C8,
    .alliance4_color = 0xFFF3CA85,
    .alliance5_color = 0xFFA890D4,
    .alliance6_color = 0xFF42AFC0,
    .alliance7_color = 0xFFA56187,
    .alliance8_color = 0xFFA3B169,
    .alliance9_color = 0xFFA27A3A,
    .alliance10_color = 0xFFC9C7FA,
    .low_adm_color = 0xFFCC7F5C,
    .high_adm_color = 0xFF7FC796,
    .electric_storm_color = 0xFF52B9C9,
    .exotic_storm_color = 0xFF9D83BC,
    .gamma_storm_color = 0xFF5FA070,
    .plasma_storm_color = 0xFFCB9261,
    .incursion_color = 0xFFB9D67A,
    .sov_timer_color = 0xFF7DC4F3,
    .kill_color = 0xFFFCBFBB,
    .intel_color = 0xFFD7868C,
    .clear_intel_color = 0xFFBAB466,
    .route_color = 0xFF917C41,
    .jump_range_color = 0xFF97669B,
};

const GRAYSCALE: MapColors = .{
    .background_color = 0xFF121212,
    .grid_dot_color = 0xFF242424,
    .system_name_color = 0xFFB8B8B8,
    .highlighted_name_color = 0xFFE6E6E6,
    .region_name_color = 0xFF6E6E6E,
    .client_color = 0xFFE6E6E6,
    .selected_system_color = 0xFF414141,
    .selection_ring_color = 0xFFE6E6E6,
    .highlighted_gate_color = 0xFFD4D4D4,
    .local_gate_color = 0xFF565656,
    .constellation_gate_color = 0xFF7C7C7C,
    .region_gate_color = 0xFFC4C4C4,
    .region_divider_color = 0xFF2A2A2A,
    .ansiblex_color = 0xFFE6E6E6,
    .wormhole_color = 0xFFA0A0A0,
    .deepest_null_color = 0xFF505050,
    .security00_color = 0xFF6E6E6E,
    .security01_color = 0xFF8C8C8C,
    .security02_color = 0xFF949494,
    .security03_color = 0xFF9C9C9C,
    .security04_color = 0xFFA4A4A4,
    .security05_color = 0xFFCDCDCD,
    .security06_color = 0xFFD7D7D7,
    .security07_color = 0xFFE1E1E1,
    .security08_color = 0xFFEBEBEB,
    .security09_color = 0xFFF5F5F5,
    .security10_color = 0xFFFFFFFF,
    .quiet_color = 0xFF848484,
    .low_activity_color = 0xFFACACAC,
    .high_activity_color = 0xFFFFFFFF,
    .small_drop_color = 0xFF707070,
    .large_drop_color = 0xFF626262,
    .alliance1_color = 0xFFF5F5F5,
    .alliance2_color = 0xFFA9A9A9,
    .alliance3_color = 0xFFD7D7D7,
    .alliance4_color = 0xFF7B7B7B,
    .alliance5_color = 0xFFB8B8B8,
    .alliance6_color = 0xFFE6E6E6,
    .alliance7_color = 0xFF8A8A8A,
    .alliance8_color = 0xFFC7C7C7,
    .alliance9_color = 0xFF6C6C6C,
    .alliance10_color = 0xFF9A9A9A,
    .other_holder_color = 0xFF626262,
    .low_adm_color = 0xFFFFFFFF,
    .high_adm_color = 0xFFACACAC,
    .electric_storm_color = 0xFFD8D8D8,
    .exotic_storm_color = 0xFF949494,
    .gamma_storm_color = 0xFF757575,
    .plasma_storm_color = 0xFFF5F5F5,
    .incursion_color = 0xFFB6B6B6,
    .sov_timer_color = 0xFFCFCFCF,
    .kill_color = 0xFFB2B2B2,
    .intel_color = 0xFFFFFFFF,
    .clear_intel_color = 0xFF7A7A7A,
    .route_color = 0xFF969696,
    .jump_range_color = 0xFFE8E8E8,
    .out_of_range_color = 0xFF2B2B2B,
};

pub const Palette = enum {
    default,
    /// For deuteranopia and protanopia.
    red_green,
    /// For tritanopia.
    blue_yellow,
    high_contrast,
    muted,
    grayscale,

    pub fn colors(self: Palette) MapColors {
        return switch (self) {
            .default => .{},
            .red_green => RED_GREEN,
            .blue_yellow => BLUE_YELLOW,
            .high_contrast => HIGH_CONTRAST,
            .muted => MUTED,
            .grayscale => GRAYSCALE,
        };
    }

    /// The palette `shown` still is, or null once a colour was changed.
    pub fn matching(shown: MapColors) ?Palette {
        for (std.enums.values(Palette)) |palette| {
            if (std.meta.eql(palette.colors(), shown)) return palette;
        }
        return null;
    }
};

const testing = std.testing;
const color = @import("../util/color.zig");
const Matrix = [3][3]f32;
/// Machado, Oliveira and Fernandes (2009), full strength, on linear RGB.
const DEUTERANOPIA: Matrix = .{ .{ 0.367322, 0.860646, -0.227968 }, .{ 0.280085, 0.672501, 0.047413 }, .{ -0.011820, 0.042940, 0.968881 } };
const PROTANOPIA: Matrix = .{ .{ 0.152286, 1.052583, -0.204868 }, .{ 0.114503, 0.786281, 0.099216 }, .{ -0.003882, -0.048116, 1.051998 } };
const TRITANOPIA: Matrix = .{ .{ 1.255528, -0.076749, -0.178779 }, .{ -0.078411, 0.930809, 0.147602 }, .{ 0.004733, 0.691367, 0.303900 } };

const SightCase = struct { palette: Palette, sight: Matrix };
const SIGHT_CASES = [_]SightCase{
    .{ .palette = .red_green, .sight = DEUTERANOPIA },
    .{ .palette = .red_green, .sight = PROTANOPIA },
    .{ .palette = .blue_yellow, .sight = TRITANOPIA },
};

/// `argb` as someone whose sight `matrix` simulates sees it.
fn simulated(argb: u32, matrix: Matrix) u32 {
    const r = color.srgbByteToLinear(argb >> 16);
    const g = color.srgbByteToLinear(argb >> 8);
    const b = color.srgbByteToLinear(argb);
    var rgb: u32 = 0;
    for (matrix) |row| rgb = rgb << 8 | color.linearToSrgbByte(row[0] * r + row[1] * g + row[2] * b);
    return rgb;
}

/// The closest two of `shades` as `matrix` shows them, in hundredths of OKLab's lightness range.
fn closestPair(shades: []const u32, matrix: Matrix) f32 {
    var closest: f32 = std.math.floatMax(f32);
    for (shades, 0..) |shade, index| {
        const first = color.rgbToOklab(simulated(shade, matrix));
        for (shades[index + 1 ..]) |other| {
            closest = @min(closest, 100 * color.oklabDistance(first, color.rgbToOklab(simulated(other, matrix))));
        }
    }
    return closest;
}

/// WCAG's relative luminance.
fn luminance(rgb: u32) f32 {
    return 0.2126 * color.srgbByteToLinear(rgb >> 16) + 0.7152 * color.srgbByteToLinear(rgb >> 8) + 0.0722 * color.srgbByteToLinear(rgb);
}

/// WCAG's contrast ratio of `shade` on the darker `background`, as `matrix` shows them.
fn contrast(shade: u32, background: u32, matrix: Matrix) f32 {
    const flare = 0.05;
    return (luminance(simulated(shade, matrix)) + flare) / (luminance(simulated(background, matrix)) + flare);
}

test "a palette is recognised until one of its colours changes" {
    for (std.enums.values(Palette)) |palette| {
        var shown = palette.colors();
        try testing.expectEqual(palette, Palette.matching(shown).?);
        shown.kill_color ^= 1;
        try testing.expect(Palette.matching(shown) == null);
    }
}

test "every palette's colours are solid" {
    for (std.enums.values(Palette)) |palette| {
        var validated = palette.colors();
        validated.validate();
        try testing.expectEqual(palette.colors(), validated);
    }
}

test "the colourblind palettes keep each group's colours apart for those they're for" {
    for (SIGHT_CASES) |case| {
        const shown = case.palette.colors();
        const alliances = shown.allianceColors();
        const groups = [_][]const u32{
            &alliances,
            &.{ shown.electric_storm_color, shown.exotic_storm_color, shown.gamma_storm_color, shown.plasma_storm_color, shown.incursion_color },
            &.{ shown.local_gate_color, shown.constellation_gate_color, shown.region_gate_color, shown.ansiblex_color, shown.wormhole_color },
            &.{ shown.sov_timer_color, shown.kill_color, shown.intel_color, shown.clear_intel_color, shown.route_color, shown.jump_range_color },
            &.{ shown.quiet_color, shown.low_activity_color, shown.high_activity_color, shown.small_drop_color, shown.large_drop_color },
            &.{ shown.quiet_color, shown.low_adm_color, color.mix(shown.high_adm_color, shown.low_adm_color, 50), shown.high_adm_color },
            // Where null, low and high security meet.
            &.{ shown.security00_color, shown.security01_color, shown.security05_color },
            &.{ shown.security04_color, shown.security05_color },
        };
        for (groups) |group| try testing.expect(closestPair(group, case.sight) >= 10);
    }
}

test "the colourblind palettes' marks and storms stand out from the map for those they're for" {
    for (SIGHT_CASES) |case| {
        const shown = case.palette.colors();
        const marks = [_]u32{
            shown.sov_timer_color,    shown.kill_color,        shown.intel_color,        shown.clear_intel_color,
            shown.route_color,        shown.jump_range_color,  shown.incursion_color,    shown.electric_storm_color,
            shown.exotic_storm_color, shown.gamma_storm_color, shown.plasma_storm_color,
        };
        // Protanopia darkens every red, so intel's can't go far above this.
        for (marks) |mark| try testing.expect(contrast(mark, shown.background_color, case.sight) >= 3.9);
    }
}
