//! What's happening in the made-up regions the configuration window previews the map with, staged to show whatever one setting changes; no I/O.
const std = @import("std");
const config_mod = @import("../../config.zig");
const types = @import("../../config/types.zig");
const destinations_mod = @import("../destinations.zig");
const highlight = @import("highlight.zig");
const look = @import("look.zig");
const marks_mod = @import("marks.zig");
const scene_mod = @import("scene.zig");
const state_mod = @import("state.zig");
const traffic_mod = @import("traffic.zig");
const evestars = @import("../../map/evestars.zig");
const intel_pins = @import("../../map/intel_pins.zig");
const layout = @import("../../map/layout.zig");
const sample_systems = @import("../../map/sample_systems.zig");
const stats_mod = @import("../../map/stats.zig");
const storms = @import("../../map/storms.zig");
const universe = @import("../../map/universe.zig");
const zkill = @import("../../map/zkill.zig");

const Color = highlight.Color;
const Config = config_mod.Config;
const Destinations = destinations_mod.Destinations;
const Focus = highlight.Focus;
const IntelPins = intel_pins.IntelPins;
const Kills = zkill.Kills;
const MapMetric = types.MapMetric;
const MapState = state_mod.MapState;
const Marks = marks_mod.Marks;
const Regions = layout.Regions;
const Scene = scene_mod.Scene;
const Snapshot = stats_mod.Snapshot;
const System = sample_systems.System;
const SystemSet = universe.SystemSet;
const Traffic = traffic_mod.Traffic;

/// The moment the preview is frozen at, late enough that every age below fits before it.
pub const NOW_MS: u64 = 24 * std.time.ms_per_hour;
const NOW_SECONDS: i64 = 1_798_600_000;

/// Early in a ripple, while it's bright.
const PING_AGE_MS = 220;
/// At the end of a chain, so the storm's three jumps take in few systems.
const STORM_CENTER: System = .e_r04n;
const SELECTED: System = .kelhari;
const TIMER_SYSTEM: System = .u_k9ry;
const TIMER_DELAY_SECONDS = 47 * std.time.s_per_min;
const INCURSION_STAGING: System = .dunmere;
const INFESTED = [_]System{ .dunmere, .ivarra };
const THERA_SYSTEM: System = .tessaly;
/// One across the map, and one leading off it, as those to regions not shown do.
const BRIDGES = [_][2]System{ .{ .y_6hgk, .p0_h3s }, .{ .c6z_ne, .z9x_kd } };
const ROUTES = [_][]const System{
    &.{ .v2j_qz, .r5_xow, .j4m_z8, .ga_2nv, .xw7_lq, .sorrin, .brisane, .ondvar, .kelhari },
    &.{ .v2j_qz, .n8_twy, .marrow, .tessaly, .kelhari },
};
const AVOIDED = [_]System{ .t_b7ke, .ga_2nv, .hathor };
const RANGE_ORIGIN: System = .r5_xow;
const IN_RANGE = [_]System{ .v2j_qz, .e_r04n, .y_6hgk, .fq9_u1, .t_b7ke, .j4m_z8, .ga_2nv, .p0_h3s, .n8_twy, .marrow };
/// Oldest first, as the feed adds them; only the newest shows until kills are pointed out.
const KILLS = [_]Kill{ .{ .system = .sorrin, .age_minutes = 24 }, .{ .system = .xw7_lq, .age_minutes = 11 }, .{ .system = .fq9_u1, .age_minutes = 1 } };
/// Newest first; only the first shows on the map until intel is pointed out.
pub const REPORTS = [_]Report{
    .{ .system = .j4m_z8, .jumps = 2, .age_seconds = 20, .message = "Sable Orr, Kestrel Vane +1 Loki" },
    .{ .system = .p0_h3s, .jumps = 4, .age_seconds = 70, .message = "spike 14", .merged_count = 3 },
    .{ .system = .y_6hgk, .jumps = 2, .age_seconds = 130, .message = "clear", .is_clear = true },
    .{ .system = .fq9_u1, .jumps = 3, .age_seconds = 200, .message = "Kestrel Vane Ishtar" },
    .{ .system = .ga_2nv, .jumps = 3, .age_seconds = 12 * std.time.s_per_min, .message = "gate camp, bubble up" },
};
const PILOTS = [_]Pilot{
    .{ .name = "Pilot Alpha", .system = .v2j_qz, .is_active = true },
    .{ .name = "Pilot Bravo", .system = .ondvar },
};

/// By place in the snapshot's holders; systems not listed are held by nobody.
const COALITIONS = [_][]const System{
    &.{ .o7_pvq, .kx3_9d, .e_r04n, .v2j_qz, .n8_twy },
    &.{ .ga_2nv, .xw7_lq, .p0_h3s, .u_k9ry },
    &.{ .y_6hgk, .fq9_u1, .t_b7ke },
    &.{ .q1_vto, .m_e5lw, .z9x_kd, .h3_rju },
};
/// One more than the map ranks, for Other Holders.
const CROWDED_HOLDERS = [_][]const System{
    &.{ .o7_pvq, .kx3_9d, .e_r04n },
    &.{ .ga_2nv, .p0_h3s, .u_k9ry },
    &.{.v2j_qz},
    &.{.n8_twy},
    &.{.y_6hgk},
    &.{.fq9_u1},
    &.{.r5_xow},
    &.{.t_b7ke},
    &.{.j4m_z8},
    &.{.xw7_lq},
    &.{.c6z_ne},
};
/// ESI's alliance IDs run past this, so none of these is real.
const FIRST_HOLDER_ID = 1_000;
const CALDARI = [_]System{ .marrow, .ondvar, .brisane };
const GALLENTE = [_]System{ .sorrin, .ivarra };

const Kill = struct { system: System, age_minutes: i64 };
const Pilot = struct { name: []const u8, system: System, is_active: bool = false };

pub const Report = struct {
    system: System,
    /// From the nearest of the sample's pilots.
    jumps: u8,
    age_seconds: u64,
    /// What follows the system's name.
    message: []const u8,
    is_clear: bool = false,
    /// Shown as one row with a count while the Intel Panel merges repeats.
    merged_count: usize = 1,
};

/// What the sample shows besides its usual scene while something is pointed out.
const Staging = union(enum) {
    nothing,
    metric: MapMetric,
    layer: look.Layer,
    storm: storms.Kind,
    ping,
    routes,
    avoided,
    range,
};

pub const Sample = struct {
    stats: Snapshot,
    pins: IntelPins = .{},
    kills: Kills = .{},
    destinations: Destinations = .{},
    traffic: Traffic = .{},

    pub fn init(allocator: std.mem.Allocator) !Sample {
        var stats: Snapshot = try .initFor(allocator, universe.SYSTEM_INDEX_COUNT);
        errdefer stats.deinit();
        for (0..CROWDED_HOLDERS.len) |index| {
            try stats.holder_ids.append(allocator, @intCast(FIRST_HOLDER_ID + index));
            try stats.holder_names.append(allocator, "");
        }
        fillFigures(&stats);
        fillEvents(&stats);
        var sample: Sample = .{ .stats = stats };
        for (BRIDGES) |ends| {
            const from = universe.sampleSystem(ends[0]);
            const to = universe.sampleSystem(ends[1]);
            for ([_]evestars.Bridge{ .{ .from = from, .to = to }, .{ .from = to, .to = from } }) |bridge| {
                sample.destinations.bridges.bridges[sample.destinations.bridges.count] = bridge;
                sample.destinations.bridges.count += 1;
            }
        }
        sample.destinations.bridges.is_ready = true;
        return sample;
    }

    /// `allocator` is the one init was given.
    pub fn deinit(self: *Sample, allocator: std.mem.Allocator) void {
        self.kills.deinit(allocator);
        self.destinations.deinit();
        self.traffic.deinit();
        self.stats.deinit();
    }

    /// Sets `config`, a copy of the settings to preview, and `state` to show `focus` on the usual scene.
    pub fn stage(self: *Sample, allocator: std.mem.Allocator, state: *MapState, config: *Config, focus: ?Focus) !void {
        const map_settings = &config.map_panel;
        // Only Eve Stars has the longer spans.
        map_settings.traffic_span = .hour;
        const staging: Staging = if (focus) |shown| stagingOf(shown) else .nothing;
        switch (staging) {
            .nothing, .ping, .routes, .avoided, .range => {},
            .metric => |metric| {
                map_settings.metric = metric;
                map_settings.live_stats = true;
            },
            .layer => |layer| showLayer(map_settings, layer),
            .storm => showLayer(map_settings, .storms),
        }
        if (focus) |shown| {
            if (shown == .live_data) map_settings.live_stats = true;
            if (shown == .color and shown.color == .clear_intel_color) config.intel.show_clear = true;
        }

        self.stats.storms.storms[0] = .init(universe.sampleSystem(STORM_CENTER), if (staging == .storm) staging.storm else .electric, 0);
        self.fillHolders(if (staging == .metric and staging.metric == .sovereignty) &CROWDED_HOLDERS else &COALITIONS);
        self.destinations.routes = if (staging == .routes) sampleRoutes() else null;
        self.destinations.avoid = .{};
        if (staging == .avoided) self.destinations.avoid.listed = setOf(&AVOIDED);
        self.fillIntel(config, if (isStaged(staging, .intel)) &REPORTS else REPORTS[0..1]);
        try self.fillKills(allocator, map_settings.killLifetimeSeconds(), if (isStaged(staging, .kills)) &KILLS else KILLS[KILLS.len - 1 ..]);

        state.regions = shownRegions();
        state.focus_system = universe.sampleSystem(SELECTED);
        state.ping = if (staging == .ping) .{ .system = universe.sampleSystem(.p0_h3s), .started_ms = NOW_MS - PING_AGE_MS } else null;
        state.reach = if (staging == .range) .{ .origin = universe.sampleSystem(RANGE_ORIGIN), .ship = .black_ops, .systems = setOf(&IN_RANGE), .count = IN_RANGE.len } else null;
    }

    /// Borrows from the sample; `config` is the one stage set.
    pub fn scene(self: *const Sample, config: *const Config) Scene {
        return .{
            .stats = if (config.map_panel.live_stats) &self.stats else null,
            .pins = &self.pins,
            .destinations = &self.destinations,
            .traffic = &self.traffic,
            .now_seconds = NOW_SECONDS,
            .kills = if (config.map_panel.show_kills) &self.kills else null,
        };
    }

    fn fillHolders(self: *Sample, holders: []const []const System) void {
        for (std.enums.values(System)) |system| self.statsOf(system).holder = null;
        for (holders, 0..) |systems, index| {
            for (systems) |system| self.statsOf(system).holder = .fromInt(index);
        }
    }

    fn statsOf(self: *Sample, system: System) *stats_mod.SystemStats {
        return &self.stats.systems[universe.sampleSystem(system).toInt()];
    }

    fn fillIntel(self: *Sample, config: *const Config, reports: []const Report) void {
        self.pins = .{};
        if (!config.map_panel.show_intel) return;
        for (reports) |report| {
            const seen_ms = NOW_MS - report.age_seconds * std.time.ms_per_s;
            self.pins.add(universe.sampleSystem(report.system), "", seen_ms);
            if (report.is_clear and config.intel.show_clear) self.pins.markClear(universe.sampleSystem(report.system), "", 1, seen_ms);
        }
    }

    fn fillKills(self: *Sample, allocator: std.mem.Allocator, lifetime_seconds: i64, kills: []const Kill) !void {
        self.kills.deinit(allocator);
        self.kills = .{};
        for (kills, 1..) |kill, id| {
            const age_seconds = kill.age_minutes * std.time.s_per_min;
            if (age_seconds > lifetime_seconds) continue;
            try self.kills.add(allocator, .{
                .id = id,
                .system = universe.sampleSystem(kill.system),
                .time_seconds = NOW_SECONDS - age_seconds,
                .seen_ms = NOW_MS - @as(u64, @intCast(age_seconds)) * std.time.ms_per_s,
                .ship_type_id = 0,
                .victim_id = 0,
                .value_isk = 0,
            });
        }
    }
};

/// The one every report is in.
pub fn intelRegion() Regions {
    return .one(universe.sampleRegion(.pale_drift));
}

/// The two shown together; the third is past their borders.
pub fn shownRegions() Regions {
    var regions: Regions = .one(universe.sampleRegion(.pale_drift));
    _ = regions.add(universe.sampleRegion(.ember_reach));
    return regions;
}

/// `plain_color`: for pilots without a colour of their own, which all but the active one are.
pub fn addPilots(marks: *Marks, plain_color: u32) void {
    marks.clear();
    for (PILOTS, 1..) |pilot, index| {
        // Few enough to always fit.
        _ = marks.add(.{ .system = universe.sampleSystem(pilot.system), .source_window = .fromInt(index), .character_name = pilot.name, .label = pilot.name, .color = plain_color, .is_active = pilot.is_active });
    }
}

/// Whether the settings show what `focus` points out, rather than stage showing it anyway.
pub fn isFocusShown(map_settings: *const config_mod.MapPanel, focus: Focus) bool {
    return switch (focus) {
        .layer => |layer| look.isLayerShown(map_settings, layer),
        .live_data => map_settings.live_stats,
        .color, .alliance_colors, .active_client_color, .system_names, .selection, .gates, .security, .activity, .neighboring_systems => true,
    };
}

fn stagingOf(focus: Focus) Staging {
    return switch (focus) {
        .color => |color| colorStaging(color),
        .alliance_colors => .{ .metric = .sovereignty },
        .layer => |layer| .{ .layer = layer },
        // Security leaves gates their own colours, where Sovereignty paints them for their holder.
        .gates, .security => .{ .metric = .security },
        .activity => .{ .metric = .npc_kills },
        .active_client_color, .system_names, .selection, .live_data, .neighboring_systems => .nothing,
    };
}

fn isStaged(staging: Staging, layer: look.Layer) bool {
    return staging == .layer and staging.layer == layer;
}

fn colorStaging(color: Color) Staging {
    return switch (color) {
        .background_color,
        .grid_dot_color,
        .system_name_color,
        .highlighted_name_color,
        .selected_name_color,
        .region_name_color,
        .client_color,
        .selected_system_color,
        .selection_ring_color,
        .highlighted_gate_color,
        => .nothing,
        .ping_color => .ping,
        // Security leaves gates their own colours, where Sovereignty paints them for their holder.
        .local_gate_color,
        .constellation_gate_color,
        .region_gate_color,
        .deepest_null_color,
        .security00_color,
        .security01_color,
        .security02_color,
        .security03_color,
        .security04_color,
        .security05_color,
        .security06_color,
        .security07_color,
        .security08_color,
        .security09_color,
        .security10_color,
        => .{ .metric = .security },
        .quiet_color, .low_activity_color, .high_activity_color => .{ .metric = .npc_kills },
        .small_drop_color, .large_drop_color => .{ .metric = .npc_delta },
        .alliance1_color,
        .alliance2_color,
        .alliance3_color,
        .alliance4_color,
        .alliance5_color,
        .alliance6_color,
        .alliance7_color,
        .alliance8_color,
        .alliance9_color,
        .alliance10_color,
        .other_holder_color,
        => .{ .metric = .sovereignty },
        .low_adm_color, .high_adm_color => .{ .metric = .adm },
        .region_divider_color => .{ .layer = .region_dividers },
        .ansiblex_color => .{ .layer = .ansiblex },
        .wormhole_color => .{ .layer = .wormholes },
        .electric_storm_color => .{ .storm = .electric },
        .exotic_storm_color => .{ .storm = .exotic },
        .gamma_storm_color => .{ .storm = .gamma },
        .plasma_storm_color => .{ .storm = .plasma },
        .incursion_color => .{ .layer = .incursions },
        .sov_timer_color => .{ .layer = .sov_timers },
        .kill_color => .{ .layer = .kills },
        .intel_color, .clear_intel_color => .{ .layer = .intel },
        .route_color => .routes,
        .avoided_color => .avoided,
        .jump_range_color, .out_of_range_color => .range,
    };
}

fn showLayer(map_settings: *config_mod.MapPanel, layer: look.Layer) void {
    switch (layer) {
        .storms => map_settings.show_storms = true,
        .incursions => map_settings.show_incursions = true,
        .sov_timers => map_settings.show_sov_timers = true,
        .wormholes => map_settings.show_wormholes = true,
        .ansiblex => map_settings.show_ansiblex = true,
        .kills => map_settings.show_kills = true,
        .intel => map_settings.show_intel = true,
        .region_dividers => map_settings.show_region_dividers = true,
    }
    // Comes with CCP's and EVE-Scout's figures.
    if (layer == .storms or layer == .incursions or layer == .sov_timers or layer == .wormholes) map_settings.live_stats = true;
}

/// Made up, but the same each time, with the busiest systems by the regions' border.
fn fillFigures(stats: *Snapshot) void {
    for (std.enums.values(System), 0..) |system, index| {
        const record = sample_systems.record(system);
        const position = universe.sampleSystem(system).toInt();
        const is_quiet = index % 5 == 3;
        const spread: u32 = @intCast(index * 7 % 11);
        const npc_kills: u32 = if (is_quiet) 0 else 40 + spread * 45;
        stats.systems[position] = .{
            .ship_kills = if (is_quiet) 0 else spread / 2,
            .pod_kills = if (is_quiet) 0 else spread / 3,
            .npc_kills = npc_kills,
            .npc_delta = if (is_quiet) 0 else -@as(i32, @intCast(spread * 40)),
            .jumps = if (is_quiet) 0 else 6 + spread * 9,
        };
        if (record.security_tenths <= 0) stats.hubs[position] = .{ .adm_tenths = @intCast(10 + spread * 5) };
    }
    for (CALDARI) |system| stats.warfare[universe.sampleSystem(system).toInt()] = .{ .occupier = .caldari_state, .owner = .caldari_state };
    for (GALLENTE) |system| stats.warfare[universe.sampleSystem(system).toInt()] = .{ .occupier = .gallente_federation, .owner = .gallente_federation };
    stats.has_kills = true;
    stats.has_jumps = true;
    stats.has_npc_delta = true;
    stats.has_sovereignty = true;
    stats.has_warfare = true;
    stats.has_hubs = true;
}

/// All but the storm, whose kind stage picks.
fn fillEvents(stats: *Snapshot) void {
    stats.storms.count = 1;
    stats.has_storms = true;
    stats.incursions.incursions[0] = .{ .staging = universe.sampleSystem(INCURSION_STAGING), .state = .established, .influence_percent = 40, .infested = setOf(&INFESTED) };
    stats.incursions.count = 1;
    stats.has_incursions = true;
    stats.campaigns.campaigns[0] = .{ .system = universe.sampleSystem(TIMER_SYSTEM), .kind = .ihub_defense, .defender_id = 0, .defender_percent = 60, .attackers_percent = 40, .start_seconds = NOW_SECONDS + TIMER_DELAY_SECONDS };
    stats.campaigns.count = 1;
    stats.has_campaigns = true;
    stats.wormholes.connections[0] = .{ .hub = .thera, .system = universe.sampleSystem(THERA_SYSTEM), .signature = .{}, .hub_signature = .{}, .ship_size = .large, .remaining_hours = 12 };
    stats.wormholes.count = 1;
    stats.has_wormholes = true;
}

/// The fastest first.
fn sampleRoutes() evestars.Routes {
    var routes: evestars.Routes = .{ .from = universe.sampleSystem(ROUTES[0][0]), .to = universe.sampleSystem(SELECTED), .count = ROUTES.len };
    for (ROUTES, routes.routes[0..ROUTES.len]) |systems, *route| {
        route.* = .{ .system_count = systems.len, .jumps = @intCast(systems.len - 1) };
        for (systems, route.systems[0..systems.len]) |system, *place| place.* = universe.sampleSystem(system);
    }
    return routes;
}

fn setOf(systems: []const System) SystemSet {
    var set: SystemSet = .empty;
    for (systems) |system| set.set(universe.sampleSystem(system).toInt());
    return set;
}

const testing = std.testing;

fn isGate(from: System, to: System) bool {
    for (sample_systems.GATES) |gate| {
        if ((gate[0] == from and gate[1] == to) or (gate[0] == to and gate[1] == from)) return true;
    }
    return false;
}

test "each route follows gates to the same system" {
    for (ROUTES) |systems| {
        try testing.expectEqual(ROUTES[0][0], systems[0]);
        try testing.expectEqual(SELECTED, systems[systems.len - 1]);
        for (systems[0 .. systems.len - 1], systems[1..]) |from, to| try testing.expect(isGate(from, to));
    }
}

test "pointing out a layer that's off shows it, without changing any other" {
    var sample: Sample = try .init(testing.allocator);
    defer sample.deinit(testing.allocator);
    const state = try testing.allocator.create(MapState);
    defer testing.allocator.destroy(state);
    for (look.LAYER_ORDER) |layer| {
        state.* = .{ .regions = shownRegions() };
        var config: Config = .{ .allocator = testing.allocator, .profile_name = "" };
        inline for (.{ "live_stats", "show_storms", "show_incursions", "show_sov_timers", "show_wormholes", "show_ansiblex", "show_kills", "show_intel", "show_region_dividers" }) |field| @field(config.map_panel, field) = false;
        const focus: Focus = .{ .layer = layer };
        try testing.expect(!isFocusShown(&config.map_panel, focus));
        try sample.stage(testing.allocator, state, &config, focus);
        for (look.LAYER_ORDER) |other| try testing.expectEqual(other == layer, look.isLayerShown(&config.map_panel, other));
    }
}

test "one kill and one report show until theirs are pointed out, and none older than its setting keeps" {
    var sample: Sample = try .init(testing.allocator);
    defer sample.deinit(testing.allocator);
    const state = try testing.allocator.create(MapState);
    defer testing.allocator.destroy(state);
    state.* = .{ .regions = shownRegions() };
    var config: Config = .{ .allocator = testing.allocator, .profile_name = "" };
    const cleared = universe.sampleSystem(.y_6hgk);
    try sample.stage(testing.allocator, state, &config, null);
    try testing.expectEqual(1, sample.kills.count());
    try testing.expect(sample.pins.find(cleared, config.intel.shrinkMs(), NOW_MS) == null);
    try sample.stage(testing.allocator, state, &config, .{ .layer = .kills });
    try testing.expectEqual(KILLS.len, sample.kills.count());
    try sample.stage(testing.allocator, state, &config, .{ .layer = .intel });
    try testing.expect(sample.pins.find(cleared, config.intel.shrinkMs(), NOW_MS) != null);

    config.map_panel.kill_lifetime_min = 5;
    config.intel.shrink_sec = 30;
    try sample.stage(testing.allocator, state, &config, .{ .layer = .kills });
    try testing.expectEqual(1, sample.kills.count());
    try sample.stage(testing.allocator, state, &config, .{ .layer = .intel });
    try testing.expect(sample.pins.find(cleared, config.intel.shrinkMs(), NOW_MS) == null);
}
