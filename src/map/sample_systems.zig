//! The made-up regions the configuration window previews the map with; universe.zig gives them places after New Eden's, with no gates between the two.
const std = @import("std");

pub const Region = enum {
    /// Null security, with the storm, the sov timer and the Ansiblex gates.
    pale_drift,
    /// Empire space, from 1.0 down to 0.1.
    ember_reach,
    /// Shown only as a neighbor of the other two.
    quiet_basin,
};

pub const Constellation = enum { drift_west, drift_south, drift_east, drift_end, reach_core, reach_edge, basin_west, basin_east };

pub const System = enum {
    o7_pvq,
    kx3_9d,
    e_r04n,
    v2j_qz,
    n8_twy,
    y_6hgk,
    fq9_u1,
    r5_xow,
    t_b7ke,
    j4m_z8,
    ga_2nv,
    xw7_lq,
    p0_h3s,
    u_k9ry,
    c6z_ne,
    marrow,
    tessaly,
    ondvar,
    kelhari,
    brisane,
    ulvane,
    sorrin,
    hathor,
    dunmere,
    ivarra,
    q1_vto,
    m_e5lw,
    z9x_kd,
    h3_rju,
    r9q_al,
    e2k_vd,
    jt7_u0,
    w_s8pc,
    l6f_0y,
    b2_gqm,
};

pub const Record = struct {
    name: []const u8,
    /// On a flattened map like CCP's, in its units, where a gate inside a region is about 65 long.
    x: i16,
    /// Grows down the screen.
    y: i16,
    constellation: Constellation,
    security_tenths: i8,
};

/// Each joins its two systems both ways.
pub const GATES = [_][2]System{
    .{ .o7_pvq, .kx3_9d },
    .{ .o7_pvq, .e_r04n },
    .{ .kx3_9d, .v2j_qz },
    .{ .v2j_qz, .n8_twy },
    .{ .v2j_qz, .r5_xow },
    .{ .y_6hgk, .fq9_u1 },
    .{ .y_6hgk, .r5_xow },
    .{ .fq9_u1, .t_b7ke },
    .{ .r5_xow, .j4m_z8 },
    .{ .t_b7ke, .j4m_z8 },
    .{ .j4m_z8, .ga_2nv },
    .{ .ga_2nv, .xw7_lq },
    .{ .ga_2nv, .p0_h3s },
    .{ .xw7_lq, .u_k9ry },
    .{ .p0_h3s, .u_k9ry },
    .{ .u_k9ry, .c6z_ne },
    .{ .marrow, .tessaly },
    .{ .marrow, .ondvar },
    .{ .tessaly, .kelhari },
    .{ .ondvar, .kelhari },
    .{ .ondvar, .brisane },
    .{ .kelhari, .ulvane },
    .{ .brisane, .sorrin },
    .{ .ulvane, .hathor },
    .{ .sorrin, .hathor },
    .{ .hathor, .dunmere },
    .{ .dunmere, .ivarra },
    .{ .n8_twy, .marrow },
    .{ .xw7_lq, .sorrin },
    .{ .c6z_ne, .q1_vto },
    .{ .ivarra, .m_e5lw },
    .{ .t_b7ke, .w_s8pc },
    .{ .q1_vto, .m_e5lw },
    .{ .q1_vto, .z9x_kd },
    .{ .m_e5lw, .h3_rju },
    .{ .z9x_kd, .h3_rju },
    .{ .h3_rju, .r9q_al },
    .{ .r9q_al, .e2k_vd },
    .{ .e2k_vd, .jt7_u0 },
    .{ .w_s8pc, .l6f_0y },
    .{ .l6f_0y, .b2_gqm },
};

pub const SYSTEM_COUNT = std.enums.values(System).len;
pub const REGION_COUNT = std.enums.values(Region).len;
pub const LINK_COUNT = GATES.len * 2;

const RECORDS: std.EnumArray(System, Record) = .init(.{
    .o7_pvq = .{ .name = "O7-PVQ", .x = 0, .y = 0, .constellation = .drift_west, .security_tenths = -2 },
    .kx3_9d = .{ .name = "KX3-9D", .x = 80, .y = -10, .constellation = .drift_west, .security_tenths = -1 },
    .e_r04n = .{ .name = "E-R04N", .x = 20, .y = 70, .constellation = .drift_west, .security_tenths = -4 },
    .v2j_qz = .{ .name = "V2J-QZ", .x = 105, .y = 60, .constellation = .drift_west, .security_tenths = -3 },
    .n8_twy = .{ .name = "N8-TWY", .x = 160, .y = 0, .constellation = .drift_west, .security_tenths = 0 },
    .y_6hgk = .{ .name = "Y-6HGK", .x = 30, .y = 145, .constellation = .drift_south, .security_tenths = -6 },
    .fq9_u1 = .{ .name = "FQ9-U1", .x = 0, .y = 215, .constellation = .drift_south, .security_tenths = -8 },
    .r5_xow = .{ .name = "R5-XOW", .x = 115, .y = 135, .constellation = .drift_south, .security_tenths = -5 },
    .t_b7ke = .{ .name = "T-B7KE", .x = 85, .y = 220, .constellation = .drift_south, .security_tenths = -10 },
    .j4m_z8 = .{ .name = "J4M-Z8", .x = 175, .y = 190, .constellation = .drift_south, .security_tenths = -7 },
    .ga_2nv = .{ .name = "GA-2NV", .x = 260, .y = 185, .constellation = .drift_east, .security_tenths = -5 },
    .xw7_lq = .{ .name = "XW7-LQ", .x = 335, .y = 150, .constellation = .drift_east, .security_tenths = -3 },
    .p0_h3s = .{ .name = "P0-H3S", .x = 325, .y = 220, .constellation = .drift_east, .security_tenths = -4 },
    .u_k9ry = .{ .name = "U-K9RY", .x = 410, .y = 195, .constellation = .drift_end, .security_tenths = -2 },
    .c6z_ne = .{ .name = "C6Z-NE", .x = 490, .y = 215, .constellation = .drift_end, .security_tenths = -1 },
    .marrow = .{ .name = "Marrow", .x = 320, .y = -30, .constellation = .reach_core, .security_tenths = 3 },
    .tessaly = .{ .name = "Tessaly", .x = 390, .y = -65, .constellation = .reach_core, .security_tenths = 6 },
    .ondvar = .{ .name = "Ondvar", .x = 385, .y = 10, .constellation = .reach_core, .security_tenths = 5 },
    .kelhari = .{ .name = "Kelhari", .x = 460, .y = -30, .constellation = .reach_core, .security_tenths = 8 },
    .brisane = .{ .name = "Brisane", .x = 445, .y = 55, .constellation = .reach_core, .security_tenths = 4 },
    .ulvane = .{ .name = "Ulvane", .x = 535, .y = -55, .constellation = .reach_edge, .security_tenths = 10 },
    .sorrin = .{ .name = "Sorrin", .x = 520, .y = 75, .constellation = .reach_edge, .security_tenths = 2 },
    .hathor = .{ .name = "Hathor", .x = 575, .y = 15, .constellation = .reach_edge, .security_tenths = 9 },
    .dunmere = .{ .name = "Dunmere", .x = 645, .y = -20, .constellation = .reach_edge, .security_tenths = 7 },
    .ivarra = .{ .name = "Ivarra", .x = 660, .y = 60, .constellation = .reach_edge, .security_tenths = 1 },
    .q1_vto = .{ .name = "Q1-VTO", .x = 690, .y = 230, .constellation = .basin_west, .security_tenths = -3 },
    .m_e5lw = .{ .name = "M-E5LW", .x = 760, .y = 180, .constellation = .basin_west, .security_tenths = -2 },
    .z9x_kd = .{ .name = "Z9X-KD", .x = 770, .y = 270, .constellation = .basin_west, .security_tenths = -5 },
    .h3_rju = .{ .name = "H3-RJU", .x = 840, .y = 225, .constellation = .basin_west, .security_tenths = -4 },
    .r9q_al = .{ .name = "R9Q-AL", .x = 900, .y = 185, .constellation = .basin_west, .security_tenths = -6 },
    .e2k_vd = .{ .name = "E2K-VD", .x = 965, .y = 225, .constellation = .basin_west, .security_tenths = -7 },
    .jt7_u0 = .{ .name = "JT7-U0", .x = 1030, .y = 190, .constellation = .basin_west, .security_tenths = -8 },
    .w_s8pc = .{ .name = "W-S8PC", .x = 400, .y = 330, .constellation = .basin_east, .security_tenths = -6 },
    .l6f_0y = .{ .name = "L6F-0Y", .x = 470, .y = 350, .constellation = .basin_east, .security_tenths = -7 },
    .b2_gqm = .{ .name = "B2-GQM", .x = 540, .y = 330, .constellation = .basin_east, .security_tenths = -8 },
});

/// By System's place, where its links start; the next number is where they end.
pub const LINK_OFFSETS = linkOffsets();
/// The places in System each system's gates lead to, the first system's first.
pub const LINKS = links();

pub fn record(system: System) *const Record {
    return RECORDS.getPtrConst(system);
}

pub fn regionName(region: Region) []const u8 {
    return switch (region) {
        .pale_drift => "Pale Drift",
        .ember_reach => "Ember Reach",
        .quiet_basin => "Quiet Basin",
    };
}

pub fn constellationName(constellation: Constellation) []const u8 {
    return switch (constellation) {
        .drift_west => "Drift West",
        .drift_south => "Drift South",
        .drift_east => "Drift East",
        .drift_end => "Drift End",
        .reach_core => "Reach Core",
        .reach_edge => "Reach Edge",
        .basin_west => "Basin West",
        .basin_east => "Basin East",
    };
}

pub fn regionOf(constellation: Constellation) Region {
    return switch (constellation) {
        .drift_west, .drift_south, .drift_east, .drift_end => .pale_drift,
        .reach_core, .reach_edge => .ember_reach,
        .basin_west, .basin_east => .quiet_basin,
    };
}

fn linkOffsets() [SYSTEM_COUNT + 1]u16 {
    @setEvalBranchQuota(10_000);
    var offsets: [SYSTEM_COUNT + 1]u16 = undefined;
    var count: u16 = 0;
    for (std.enums.values(System), offsets[0..SYSTEM_COUNT]) |system, *offset| {
        offset.* = count;
        for (GATES) |gate| count += @intFromBool(gate[0] == system or gate[1] == system);
    }
    offsets[SYSTEM_COUNT] = count;
    return offsets;
}

fn links() [LINK_COUNT]u16 {
    @setEvalBranchQuota(10_000);
    var all: [LINK_COUNT]u16 = undefined;
    var count: usize = 0;
    for (std.enums.values(System)) |system| {
        for (GATES) |gate| {
            const other = if (gate[0] == system) gate[1] else if (gate[1] == system) gate[0] else continue;
            all[count] = @backingInt(other);
            count += 1;
        }
    }
    return all;
}
