//! The Map Panel's words: its tooltips, legends, titles and labels; no I/O.
const std = @import("std");
const types = @import("../../config/types.zig");
const map_colors = @import("../../config/map_colors.zig");
const palette = @import("../../palette.zig");
const theme = @import("../theme.zig");
const look = @import("look.zig");
const marks = @import("marks.zig");
const ownership = @import("ownership.zig");
const panel_look = @import("../panel_look.zig");
const popup_look = @import("../popup_look.zig");
const universe = @import("../../map/universe.zig");
const jump_range = @import("../../map/jump_range.zig");
const storms_mod = @import("../../map/storms.zig");
const campaigns_mod = @import("../../map/campaigns.zig");
const wormholes_mod = @import("../../map/wormholes.zig");
const faction_warfare = @import("../../map/faction_warfare.zig");
const sov_hubs = @import("../../map/sov_hubs.zig");
const zkill = @import("../../map/zkill.zig");
const incursions_mod = @import("../../map/incursions.zig");
const layout = @import("../../map/layout.zig");
const system_map = @import("../../map/system_map.zig");
const stats_mod = @import("../../map/stats.zig");
const activity_mod = @import("../../map/activity.zig");
const evestars = @import("../../map/evestars.zig");
const security = @import("../../map/security.zig");
const markers = @import("../../map/markers.zig");
const fixed_text = @import("../../util/fixed_text.zig");
const utf8 = @import("../../util/utf8.zig");

const Activity = activity_mod.Activity;
const Campaign = campaigns_mod.Campaign;
const Campaigns = campaigns_mod.Campaigns;
const Bridges = evestars.Bridges;
const Kill = zkill.Kill;
const KillNames = zkill.Names;
const Connections = wormholes_mod.Connections;
const Faction = faction_warfare.Faction;
const FixedText = fixed_text.FixedText;
const Incursions = incursions_mod.Incursions;
const Ink = theme.Ink;
const MapColors = map_colors.MapColors;
const MapMetric = types.MapMetric;
const RegionIndex = universe.RegionIndex;
const Snapshot = stats_mod.Snapshot;
const Storms = storms_mod.Storms;
const SystemIndex = universe.SystemIndex;
const SystemMap = system_map.SystemMap;
const TrafficSpan = types.TrafficSpan;

/// Room for the 20 lines of a system with everything to report, and a few more storms, wormholes or Ansiblex gates.
pub const TOOLTIP_MAX_LINES = 24;
/// Fits a line's longest text, cut to size past that.
pub const TOOLTIP_LINE_MAX = 128;
/// Below a legend's title and scale.
const LEGEND_MAX_ROWS = 6;
/// The rows a legend has left for naming regions or holders, beside its total and the line summing the rest.
const LEGEND_NAMED_ROWS = LEGEND_MAX_ROWS - 2;
/// Past this, a line of who's in a system stops naming them.
const MAX_CHARACTERS_NAMED = 4;
/// The most rows naming who's at a pin; past it, the last counts the rest.
const MAX_CLIENT_ROWS = 12;
/// A count of systems, in a legend or a tooltip.
const SYSTEMS_FORMAT = "{d} systems";
/// The widest a sov timer's text under a name gets, for the room names keep for it.
pub const TIMER_TEXT_SAMPLES = [_][]const u8{ "23h 59m", "99d 23h", "def 100%" };
/// While the Spread Out layout works out the map.
pub const SPREADING_NOTICE = "Spreading out systems";
/// What a legend sums up past the ones it names.
const OTHERS_TEXT = "Others";
/// Takes layout.MAX_BORDER_JUMPS; on an exit and on a system just past the regions.
const PEER_HINT = "Shift+click to show {d} jumps past this border";

/// What the map's colours mean, drawn in its bottom left.
pub const Legend = struct {
    title: FixedText,
    ramp: [look.MAX_RAMP_STEPS]u32 = undefined,
    /// 0 for no scale.
    ramp_count: usize = 0,
    ramp_low: FixedText = .{},
    ramp_high: FixedText = .{},
    rows: [LEGEND_MAX_ROWS]Row = undefined,
    row_count: usize = 0,

    pub const Row = struct {
        swatch: u32,
        text: FixedText,
        /// Right-aligned beside `text`; empty for none.
        value: FixedText = .{},
        /// Swatched like the tinted area it marks on the map, rather than solid like a marker.
        is_area: bool = false,
    };

    pub fn rampSlice(self: *const Legend) []const u32 {
        return self.ramp[0..self.ramp_count];
    }

    /// `shades` is at most look.MAX_RAMP_STEPS long.
    fn setRamp(self: *Legend, shades: []const u32) void {
        @memcpy(self.ramp[0..shades.len], shades);
        self.ramp_count = shades.len;
    }

    fn add(self: *Legend, row: Row) void {
        if (self.row_count == LEGEND_MAX_ROWS) return;
        self.rows[self.row_count] = row;
        self.row_count += 1;
    }
};

/// Whether Shift+clicking a system peers past it.
pub const Peering = enum { unavailable, available, peered };

/// What a system's tooltip reports.
pub const SystemFacts = struct {
    system: SystemIndex,
    /// Null until the first fetch.
    stats: ?*const Snapshot = null,
    /// Borrowed for the call.
    characters: []const []const u8 = &.{},
    /// Null without a live intel pin; borrowed for the call.
    intel_message: ?[]const u8 = null,
    intel_age_ms: u64 = 0,
    is_intel_clear: bool = false,
    /// Eve Stars' sums for a span past the hour, shown in place of ESI's; borrowed.
    activity: ?*const Activity = null,
    /// "" when the system itself is listed, else the constellation or region avoided; borrowed for the call.
    avoided_area: ?[]const u8 = null,
    /// Null with no jump range showing.
    reach: ?*const jump_range.Reach = null,
    /// Null while they're hidden or unknown.
    storms: ?*const Storms = null,
    /// Null while they're hidden or unknown.
    incursions: ?*const Incursions = null,
    /// Null while they're hidden or unknown.
    campaigns: ?*const Campaigns = null,
    /// Null while they're hidden or unknown.
    wormholes: ?*const Connections = null,
    /// Null while they're hidden or unknown.
    bridges: ?*const Bridges = null,
    /// Seconds since 1970, UTC, for a sov timer's countdown and a sov hub's window.
    now_seconds: i64 = 0,
    peering: Peering = .unavailable,
};

/// What a region's tooltip shows.
pub const RegionFacts = struct {
    region: RegionIndex,
    system_count: usize,
    client_count: usize = 0,
    /// Null with no jump range showing.
    reach: ?*const jump_range.Reach = null,
    /// Null while they're hidden or unknown.
    storms: ?*const Storms = null,
    /// Null while they're hidden or unknown.
    incursions: ?*const Incursions = null,
    /// Null while they're hidden or unknown.
    campaigns: ?*const Campaigns = null,
};

/// Where the clients a pin stands for are: in one system, or in New Eden anywhere in a region.
pub const ClientPlace = union(enum) { system: SystemIndex, region: RegionIndex };

/// Formats as the regions' names joined by " + "; borrows `regions`.
const RegionNames = struct {
    regions: []const RegionIndex,

    pub fn format(self: RegionNames, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        for (self.regions, 0..) |region, index| {
            if (index > 0) try writer.writeAll(" + ");
            try writer.writeAll(universe.regionName(region));
        }
    }
};

/// A title over lines of text; owns them, so it can be measured and then drawn.
pub const Tooltip = struct {
    lines: [TOOLTIP_MAX_LINES][TOOLTIP_LINE_MAX]u8 = undefined,
    lengths: [TOOLTIP_MAX_LINES]usize = undefined,
    /// Each line's label, in a column before its text, or empty; static.
    labels: [TOOLTIP_MAX_LINES][]const u8 = undefined,
    colors: [TOOLTIP_MAX_LINES]Ink = undefined,
    line_count: usize = 0,
    /// Draws it as a card without any labels too; see isDetailed.
    is_card: bool = false,
    /// The first line's colour.
    title_color: Ink = .text,
    /// After the title in `accent_color`, like a system's security; empty for none.
    accent: FixedText = .{},
    accent_color: Ink = .text,
    /// Muted, flush right of the title, like a system's region; empty for none.
    aside: FixedText = .{},

    pub fn line(self: *const Tooltip, index: usize) []const u8 {
        return self.lines[index][0..self.lengths[index]];
    }

    pub fn label(self: *const Tooltip, index: usize) []const u8 {
        return self.labels[index];
    }

    pub fn lineColor(self: *const Tooltip, index: usize) Ink {
        return if (index == 0) self.title_color else self.colors[index];
    }

    /// Whether it's drawn as a card, with a heavier title over a rule and any labels in a column.
    pub fn isDetailed(self: *const Tooltip) bool {
        if (self.is_card) return true;
        for (self.labels[0..self.line_count]) |line_label| {
            if (line_label.len > 0) return true;
        }
        return false;
    }

    /// The first is the title.
    fn add(self: *Tooltip, comptime format: []const u8, args: anytype) void {
        self.addInkRow("", .text, format, args);
    }

    fn addRow(self: *Tooltip, comptime row_label: []const u8, comptime format: []const u8, args: anytype) void {
        self.addInkRow(row_label, .text, format, args);
    }

    fn addColoredRow(self: *Tooltip, comptime row_label: []const u8, row_color: u32, comptime format: []const u8, args: anytype) void {
        self.addInkRow(row_label, .{ .shade = row_color }, format, args);
    }

    /// Per hover, and bounded: a long line is cut, which the reader can see.
    fn addInkRow(self: *Tooltip, row_label: []const u8, row_ink: Ink, comptime format: []const u8, args: anytype) void {
        if (self.line_count == TOOLTIP_MAX_LINES) return;
        var writer: std.Io.Writer = .fixed(&self.lines[self.line_count]);
        writer.print(format, args) catch {};
        const written = writer.buffered();
        self.lengths[self.line_count] = utf8.prefixLength(written, if (written.len == TOOLTIP_LINE_MAX) TOOLTIP_LINE_MAX - 1 else written.len);
        self.labels[self.line_count] = row_label;
        self.colors[self.line_count] = row_ink;
        self.line_count += 1;
    }
};

pub fn metricLabel(metric: MapMetric) []const u8 {
    return switch (metric) {
        .security => "Security",
        .ship_kills => "Kills",
        .pod_kills => "Pods",
        .npc_kills => "NPC",
        .npc_delta => "NPC delta",
        .jumps => "Jumps",
        .sovereignty => "Sov",
        .adm => "ADM",
        .faction_warfare => "FW",
    };
}

pub fn toggleLabel(toggle: look.Toggle) []const u8 {
    return switch (toggle) {
        .layers => "Layers",
        .follow => "Follow",
    };
}

pub fn spanLabel(span: TrafficSpan) []const u8 {
    return switch (span) {
        .hour => "1h",
        .day => "24h",
        .week => "7d",
    };
}

pub fn layerLabel(layer: look.Layer) []const u8 {
    return switch (layer) {
        .storms => "Storms",
        .incursions => "Incursions",
        .sov_timers => "Sov Timers",
        .wormholes => "Thera & Turnur",
        .ansiblex => "Ansiblex Gates",
        .kills => "zKillboard Kills",
        .intel => "Intel",
        .region_dividers => "Region Dividers",
    };
}

pub fn systemTooltip(colors: *const MapColors, facts: SystemFacts) Tooltip {
    var tooltip: Tooltip = .{};
    const info = universe.systemInfo(facts.system);
    addSystemTitle(&tooltip, colors, facts.system);
    tooltip.addRow("Constellation", "{s}", .{universe.constellationName(info.constellation)});

    if (facts.activity) |activity| {
        addSpanTraffic(&tooltip, activity, facts.system);
    } else if (facts.stats) |snapshot| {
        addHourTraffic(&tooltip, snapshot, facts.system);
    }
    if (facts.stats) |snapshot| {
        if (snapshot.holderName(facts.system)) |holder| tooltip.addRow("Sovereignty", "{s}", .{holder});
        if (snapshot.hubs[facts.system.toInt()]) |hub| addHub(&tooltip, colors, hub, facts.now_seconds);
        if (snapshot.has_warfare) addWarfare(&tooltip, snapshot.warfare[facts.system.toInt()]);
    }
    tooltip.addRow("Planets", "{d} planets, {d} stations", .{ info.planet_count, info.station_count });
    if (facts.avoided_area) |area| {
        if (area.len > 0) tooltip.addRow("Routes", "Avoided with {s}", .{area}) else tooltip.addRow("Routes", "Avoided", .{});
    }
    if (facts.reach) |reach| addRange(&tooltip, reach, facts.system);
    if (facts.storms) |storms| addStorms(&tooltip, colors, storms, facts.system);
    if (facts.incursions) |incursions| addIncursion(&tooltip, colors, incursions, facts.system);
    if (facts.campaigns) |campaigns| addCampaign(&tooltip, colors, campaigns, facts.stats, facts.system, facts.now_seconds);
    if (facts.wormholes) |connections| addWormholes(&tooltip, colors, connections, facts.system);
    if (facts.bridges) |bridges| addBridges(&tooltip, colors, bridges, facts.system);

    addCharacters(&tooltip, facts.characters);
    if (facts.intel_message) |message| {
        var age_buffer: [panel_look.TIME_TEXT_MAX]u8 = undefined;
        tooltip.addColoredRow("Intel", markers.intelColor(colors, facts.is_intel_clear), "{s}: {s}", .{ panel_look.relativeTime(&age_buffer, facts.intel_age_ms), message });
    }
    switch (facts.peering) {
        .unavailable => {},
        .available => tooltip.addInkRow("", .muted, PEER_HINT, .{layout.MAX_BORDER_JUMPS}),
        .peered => tooltip.addInkRow("", .muted, "Shift+click to hide the systems past this border", .{}),
    }
    return tooltip;
}

pub fn regionTooltip(colors: *const MapColors, facts: RegionFacts) Tooltip {
    const region = facts.region;
    var tooltip: Tooltip = .{};
    tooltip.add("{s}", .{universe.regionName(region)});
    tooltip.addRow("Systems", "{d}", .{facts.system_count});
    if (facts.client_count > 0) tooltip.addRow("Characters", "{d}", .{facts.client_count});
    if (facts.reach) |shown| tooltip.addRow("Jump range", SYSTEMS_FORMAT, .{shown.region_counts[region.toInt()]});
    if (facts.storms) |reported| {
        for (reported.slice()) |*storm| {
            if (universe.systemInfo(storm.center).region == region) tooltip.addColoredRow("Storm", look.stormColor(colors, storm.kind), "{s} at {s}", .{ stormName(storm.kind), universe.systemName(storm.center) });
        }
    }
    if (facts.incursions) |reported| {
        for (reported.slice()) |*incursion| {
            if (universe.systemInfo(incursion.staging).region == region) tooltip.addColoredRow("Incursion", colors.incursion_color, "Staging at {s}", .{universe.systemName(incursion.staging)});
        }
    }
    if (facts.campaigns) |reported| {
        var count: usize = 0;
        for (reported.slice()) |*campaign| count += @intFromBool(universe.systemInfo(campaign.system).region == region);
        if (count > 0) tooltip.addColoredRow("Sov timers", colors.sov_timer_color, "{d}", .{count});
    }
    return tooltip;
}

/// Names `clients` in their order, each beside its system in a region.
pub fn clientsTooltip(colors: *const MapColors, place: ClientPlace, clients: []const marks.Mark) Tooltip {
    var tooltip: Tooltip = .{ .is_card = true };
    switch (place) {
        .system => |system| addSystemTitle(&tooltip, colors, system),
        .region => |region| tooltip.add("{s}", .{universe.regionName(region)}),
    }
    const named = clients[0..if (clients.len > MAX_CLIENT_ROWS) MAX_CLIENT_ROWS - 1 else clients.len];
    for (named) |client| {
        const row_label = switch (place) {
            .system => "",
            .region => universe.systemName(client.system),
        };
        tooltip.addInkRow(row_label, .text, "{s}", .{client.label});
    }
    if (named.len < clients.len) tooltip.addInkRow("", .muted, "+{d} more", .{clients.len - named.len});
    return tooltip;
}

/// A sov timer's text: the time to its start, then the defender's score once it runs.
pub fn timerText(campaign: *const Campaign, now_seconds: i64) FixedText {
    if (campaign.hasStarted(now_seconds)) return .print("def {d}%", .{campaign.defender_percent});
    return countdownText(campaign.start_seconds - now_seconds);
}

pub fn securityLegend(colors: *const MapColors) Legend {
    var legend: Legend = .{ .title = .print("Security", .{}), .ramp_low = .print("-1.0", .{}), .ramp_high = .print("1.0", .{}) };
    legend.setRamp(&look.securityRamp(colors));
    return legend;
}

/// `span` is what Eve Stars summed the figures over; null for ESI's last hour.
pub fn heatLegend(colors: *const MapColors, metric: MapMetric, peak: u32, has_stats: bool, span: ?TrafficSpan) Legend {
    const name = switch (metric) {
        .security, .sovereignty, .adm, .faction_warfare => "",
        .ship_kills => "Ship kills",
        .pod_kills => "Pod kills",
        .npc_kills => "NPC kills",
        .npc_delta => "NPC delta",
        .jumps => "Jumps",
    };
    var legend: Legend = .{ .title = if (span) |summed| .print("{s}, {s}", .{ name, spanLabel(summed) }) else .print("{s}", .{name}) };
    if (!has_stats) {
        legend.add(.{ .swatch = colors.quiet_color, .text = .print("Waiting for figures", .{}) });
    } else if (peak == 0) {
        legend.add(.{ .swatch = colors.quiet_color, .text = .print("None on the map", .{}) });
    } else {
        legend.setRamp(&look.heatRamp(colors));
        legend.ramp_low = .print("1", .{});
        legend.ramp_high = .print("{d}", .{peak});
    }
    return legend;
}

/// NPC kills' change on the hour, from the steepest fall to the steepest rise among those shown, `peak`; `has_delta` once two hours were seen.
pub fn deltaLegend(colors: *const MapColors, peak: u32, has_delta: bool) Legend {
    var legend: Legend = .{ .title = .print("NPC delta", .{}) };
    if (!has_delta) {
        legend.add(.{ .swatch = colors.quiet_color, .text = .print("Waiting for a second hour", .{}) });
    } else if (peak == 0) {
        legend.add(.{ .swatch = colors.quiet_color, .text = .print("No change on the map", .{}) });
    } else {
        legend.setRamp(&look.deltaRamp(colors));
        legend.ramp_low = .print("-{d}", .{peak});
        legend.ramp_high = .print("+{d}", .{peak});
    }
    return legend;
}

/// Null `snapshot` until the first fetch.
pub fn sovereigntyLegend(colors: *const MapColors, ranks: *const ownership.HolderRanks, snapshot: ?*const Snapshot) Legend {
    var legend: Legend = .{ .title = .print("Sovereignty", .{}) };
    const stats = snapshot orelse {
        legend.add(.{ .swatch = colors.quiet_color, .text = .print("Waiting for figures", .{}) });
        return legend;
    };
    const named_count = @min(ranks.count, LEGEND_NAMED_ROWS);
    for (ranks.holders[0..named_count], 0..) |ranked, index| {
        const name = stats.holder_names.items[ranked.holder.toInt()];
        legend.add(.{
            .swatch = ranks.colors[index],
            .text = .print("{s}", .{if (name.len > 0) name else "Unknown"}),
            .value = .print("{d}", .{ranked.system_count}),
        });
    }
    var other_count = ranks.other_count;
    for (ranks.holders[named_count..ranks.count]) |ranked| other_count += ranked.system_count;
    if (other_count > 0) legend.add(.{ .swatch = colors.other_holder_color, .text = .print(OTHERS_TEXT, .{}), .value = .print("{d}", .{other_count}) });
    if (ranks.unclaimed_count > 0) legend.add(.{
        .swatch = colors.quiet_color,
        .text = .print("Unclaimed", .{}),
        .value = .print("{d}", .{ranks.unclaimed_count}),
    });
    return legend;
}

/// Says so when none of `nodes` has a sov hub; null `snapshot` until the first fetch.
pub fn admLegend(colors: *const MapColors, snapshot: ?*const Snapshot, nodes: []const layout.Node) Legend {
    var legend: Legend = .{ .title = .print("ADM", .{}) };
    const has_hubs = if (snapshot) |stats| stats.has_hubs else false;
    if (!has_hubs) {
        legend.add(.{ .swatch = colors.quiet_color, .text = .print("Waiting for figures", .{}) });
        return legend;
    }
    for (nodes) |node| {
        if (snapshot.?.hubs[node.system.toInt()] == null) continue;
        legend.setRamp(&look.admRamp(colors));
        legend.ramp_low = admText(sov_hubs.MIN_ADM_TENTHS);
        legend.ramp_high = admText(sov_hubs.MAX_ADM_TENTHS);
        return legend;
    }
    legend.add(.{ .swatch = colors.quiet_color, .text = .print("No sov hubs on the map", .{}) });
    return legend;
}

/// The occupiers of any of `nodes`, most systems first, with how far each system's contested as a ramp; null `snapshot` until the first fetch.
pub fn warfareLegend(colors: *const MapColors, snapshot: ?*const Snapshot, nodes: []const layout.Node) Legend {
    var legend: Legend = .{ .title = .print("Faction warfare", .{}) };
    const stats = snapshot orelse {
        legend.add(.{ .swatch = colors.quiet_color, .text = .print("Waiting for figures", .{}) });
        return legend;
    };
    var counts: std.EnumArray(Faction, usize) = .initFill(0);
    for (nodes) |node| {
        if (stats.warfare[node.system.toInt()].occupier) |occupier| counts.getPtr(occupier).* += 1;
    }
    if (std.mem.allEqual(usize, &counts.values, 0)) {
        legend.add(.{ .swatch = colors.quiet_color, .text = .print("No warzone on the map", .{}) });
        return legend;
    }
    legend.setRamp(&look.warfareRamp(colors));
    legend.ramp_low = .print("Calm", .{});
    legend.ramp_high = .print("Contested", .{});
    var factions = std.enums.values(Faction)[0..].*;
    std.mem.sort(Faction, &factions, &counts, occupiesMore);
    for (factions) |faction| {
        if (counts.get(faction) == 0) break;
        legend.add(.{
            .swatch = look.factionColorOf(faction),
            .text = .print("{s}", .{faction.name()}),
            .value = .print("{d}", .{counts.get(faction)}),
        });
    }
    return legend;
}

/// The regions it reaches, most systems first, as the map shows only a few of them.
pub fn rangeLegend(colors: *const MapColors, reach: *const jump_range.Reach) Legend {
    var legend: Legend = .{ .title = .print("{s} from {s}", .{ jump_range.shipName(reach.ship), universe.systemName(reach.origin) }) };
    const range = jump_range.rangeLightYears(reach.ship);
    if (reach.count == 0) {
        legend.add(.{ .swatch = colors.out_of_range_color, .text = .print("No systems within {d:.1} ly", .{range}) });
        return legend;
    }
    legend.add(.{ .swatch = colors.jump_range_color, .text = .print("Within {d:.1} ly", .{range}), .value = .print(SYSTEMS_FORMAT, .{reach.count}) });

    var order: [universe.REGION_COUNT]RegionIndex = undefined;
    for (&order, 0..) |*region, index| region.* = .fromInt(index);
    std.mem.sort(RegionIndex, &order, reach, reachesMore);
    var named_count: usize = 0;
    for (order[0..LEGEND_NAMED_ROWS]) |region| {
        const count = reach.region_counts[region.toInt()];
        if (count == 0) break;
        legend.add(.{ .swatch = colors.jump_range_color, .text = .print("{s}", .{universe.regionName(region)}), .value = .print("{d}", .{count}) });
        named_count += count;
    }
    if (named_count < reach.count) legend.add(.{
        .swatch = palette.MUTED,
        .text = .print(OTHERS_TEXT, .{}),
        .value = .print("{d}", .{reach.count - named_count}),
    });
    return legend;
}

/// The storms reaching any of `nodes`, credited as EVE-Scout's terms aren't stated; null with none.
pub fn stormLegend(colors: *const MapColors, storms: *const Storms, nodes: []const layout.Node) ?Legend {
    var legend: Legend = .{ .title = .print("Storms, from EVE-Scout", .{}) };
    for (storms.slice()) |*storm| {
        for (nodes) |node| {
            if (storm.zoneOf(node.system) == null) continue;
            legend.add(.{
                .swatch = look.stormColor(colors, storm.kind),
                .text = .print("{s}", .{stormName(storm.kind)}),
                .value = .print("{s}, {d}h", .{ universe.systemName(storm.center), storm.hours_in_system }),
                .is_area = true,
            });
            break;
        }
    }
    return if (legend.row_count > 0) legend else null;
}

/// The incursions reaching any of `nodes`; null with none.
pub fn incursionLegend(colors: *const MapColors, incursions: *const Incursions, nodes: []const layout.Node) ?Legend {
    var legend: Legend = .{ .title = .print("Incursions", .{}) };
    for (incursions.slice()) |*incursion| {
        for (nodes) |node| {
            if (!incursion.infested.isSet(node.system.toInt())) continue;
            legend.add(.{
                .swatch = colors.incursion_color,
                .text = .print("{s}", .{universe.systemName(incursion.staging)}),
                .value = .print("{s}, {d}%", .{ incursionStateName(incursion.state), incursion.influence_percent }),
                .is_area = true,
            });
            break;
        }
    }
    return if (legend.row_count > 0) legend else null;
}

/// The system a gate to a region not shown leads to, and the region it's in.
pub fn exitLabel(exit: layout.Exit) FixedText {
    return .print("{s} - {s}", .{ universe.systemName(exit.destination), universe.regionName(exit.region) });
}

pub fn exitTooltip(from: SystemIndex, destination: SystemIndex) Tooltip {
    var tooltip: Tooltip = .{};
    tooltip.add("{s}", .{universe.regionName(universe.systemInfo(destination).region)});
    tooltip.addRow("Gate", "{s} to {s}", .{ universe.systemName(from), universe.systemName(destination) });
    tooltip.addInkRow("", .muted, "Ctrl+click to show it alongside", .{});
    tooltip.addInkRow("", .muted, PEER_HINT, .{layout.MAX_BORDER_JUMPS});
    return tooltip;
}

/// What a map showing `regions` is called.
pub fn regionsTitle(regions: []const RegionIndex) FixedText {
    return .print("{f}", .{RegionNames{ .regions = regions }});
}

/// What Range View or Jump Tree is called.
pub fn systemMapTitle(shown: *const SystemMap) FixedText {
    const origin = universe.systemName(shown.origin());
    return switch (shown.*) {
        .range => |*reach| .print("{s} Range from {s}", .{ jump_range.shipName(reach.ship), origin }),
        .tree => |*tree| .print("{d} {s} from {s}", .{ tree.jumps, if (tree.jumps == 1) "Jump" else "Jumps", origin }),
    };
}

/// How many jumps out one of Jump Tree's rows is.
pub fn jumpRowLabel(row: layout.JumpRow) FixedText {
    return .print("{d}", .{row.jumps});
}

/// A ring's distance from the middle of Range View.
pub fn ringLabel(ring: layout.Ring) FixedText {
    return .print("{d} ly", .{ring.light_years});
}

/// Names the region, as Reset View drops any others shown with it.
pub fn resetTooltip(region: RegionIndex) Tooltip {
    var tooltip: Tooltip = .{};
    tooltip.add("Reset view to {s}", .{universe.regionName(region)});
    return tooltip;
}

pub fn mapControlTooltip(control: look.MapControl, is_always_on_top: bool) Tooltip {
    var tooltip: Tooltip = .{};
    switch (control) {
        .zoom_in => tooltip.add("Zoom in", .{}),
        .zoom_out => tooltip.add("Zoom out", .{}),
        .fit => tooltip.add("Reset zoom", .{}),
        .always_on_top => tooltip.add("Always on Top: {s}", .{if (is_always_on_top) "On" else "Off"}),
    }
    return tooltip;
}

pub fn noticeTooltip(notice: *const evestars.Notice) Tooltip {
    var tooltip: Tooltip = .{ .title_color = if (notice.is_failure) .{ .shade = popup_look.NOTICE_FAILURE } else .text };
    for (0..notice.line_count) |index| tooltip.add("{s}", .{notice.line(index)});
    return tooltip;
}

/// A hub's name, or the far end's for an Ansiblex gate.
pub fn portalLabel(target: layout.PortalTarget) []const u8 {
    return switch (target) {
        .hub => |hub| hubName(hub),
        .system => |system| universe.systemName(system),
    };
}

/// The gate from `from` to `to`, and whether it's one way.
pub fn bridgeTooltip(colors: *const MapColors, bridges: *const Bridges, from: SystemIndex, to: SystemIndex) Tooltip {
    var tooltip: Tooltip = .{};
    tooltip.add("{s}", .{universe.systemName(to)});
    tooltip.aside = .print("{s}", .{universe.regionName(universe.systemInfo(to).region)});
    const way = if (bridges.isTwoWay(.{ .from = from, .to = to })) "both ways" else "one way";
    tooltip.addColoredRow("Ansiblex", colors.ansiblex_color, "{s} to {s}, {s}", .{ universe.systemName(from), universe.systemName(to), way });
    tooltip.addInkRow("", .muted, "Ctrl+click to show its region alongside", .{});
    return tooltip;
}

/// As short as the wormhole card's rows need: "S", "M", "L", "XL", "Cap" or "?".
pub fn shipSizeShort(size: wormholes_mod.ShipSize) []const u8 {
    return switch (size) {
        .small => "S",
        .medium => "M",
        .large => "L",
        .xlarge => "XL",
        .capital => "Cap",
        .unknown => "?",
    };
}

pub fn hubName(hub: wormholes_mod.Hub) []const u8 {
    return switch (hub) {
        .thera => "Thera",
        .turnur => "Turnur",
    };
}

pub fn cardTabName(tab: look.CardTab) []const u8 {
    return switch (tab) {
        .intel => "Intel",
        .kills => "zKillboard",
    };
}

/// Each of `system`'s connections to `hub`: its signatures, the largest ship it takes and how long it has left.
pub fn portalTooltip(colors: *const MapColors, connections: *const Connections, system: SystemIndex, hub: wormholes_mod.Hub) Tooltip {
    var tooltip: Tooltip = .{};
    tooltip.add("{s}", .{hubName(hub)});
    tooltip.aside = .print("from {s}", .{universe.systemName(system)});
    for (connections.slice()) |*connection| {
        if (connection.system != system or connection.hub != hub) continue;
        tooltip.addColoredRow("Signatures", colors.wormhole_color, "{s} here, {s} in {s}", .{ signatureText(&connection.signature), signatureText(&connection.hub_signature), hubName(hub) });
        tooltip.addRow("Ship size", "{s}, about {d}h left", .{ shipSizeName(connection.ship_size), connection.remaining_hours });
    }
    return tooltip;
}

/// Borrows from `names`.
pub fn killShipName(names: ?*const KillNames, kill: *const Kill) []const u8 {
    const known = names orelse return "Unknown ship";
    return known.get(kill.ship_type_id) orelse "Unknown ship";
}

/// The victim's alliance or corporation, empty while unknown; borrows from `names`.
pub fn killVictimName(names: ?*const KillNames, kill: *const Kill) []const u8 {
    const known = names orelse return "";
    return known.get(kill.victim_id) orelse "";
}

/// "4m ago"; `buffer` holds what's returned.
pub fn killAge(buffer: *[panel_look.TIME_TEXT_MAX]u8, kill: *const Kill, now_seconds: i64) []const u8 {
    return panel_look.relativeTime(buffer, @as(u64, @intCast(@max(0, now_seconds - kill.time_seconds))) * std.time.ms_per_s);
}

fn addSystemTitle(tooltip: *Tooltip, colors: *const MapColors, system: SystemIndex) void {
    const info = universe.systemInfo(system);
    tooltip.add("{s}", .{universe.systemName(system)});
    var security_buffer: [security.SECURITY_TEXT_MAX]u8 = undefined;
    tooltip.accent = .print("{s}", .{security.securityText(&security_buffer, info.security_tenths)});
    tooltip.accent_color = .{ .shade = security.securityTextColor(colors, info.security_tenths) };
    tooltip.aside = .print("{s}", .{universe.regionName(info.region)});
}

/// What a span sums, with how many hours each figure covers, which is fewer than the span's while Eve Stars' record is young.
fn addSpanTraffic(tooltip: *Tooltip, activity: *const Activity, system: SystemIndex) void {
    const stats = activity.systems[system.toInt()];
    tooltip.addRow("Ship kills", "{d} ships, {d} pods in {d}h", .{ stats.ship_kills, stats.pod_kills, activity.kill_hours });
    tooltip.addRow("NPC kills", "{d} in {d}h", .{ stats.npc_kills, activity.kill_hours });
    if (activity.jump_hours > 0) tooltip.addRow("Jumps", "{d} in {d}h", .{ stats.jumps, activity.jump_hours });
}

fn addHourTraffic(tooltip: *Tooltip, snapshot: *const Snapshot, system: SystemIndex) void {
    const stats = snapshot.systems[system.toInt()];
    if (snapshot.has_kills) {
        tooltip.addRow("Ship kills", "{d} ships, {d} pods", .{ stats.ship_kills, stats.pod_kills });
        if (snapshot.has_npc_delta) {
            tooltip.addRow("NPC kills", "{d}, {s}{d} on the hour before", .{ stats.npc_kills, if (stats.npc_delta > 0) "+" else "", stats.npc_delta });
        } else {
            tooltip.addRow("NPC kills", "{d}", .{stats.npc_kills});
        }
    }
    if (snapshot.has_jumps) tooltip.addRow("Jumps", "{d}", .{stats.jumps});
}

fn campaignKindName(kind: campaigns_mod.Kind) []const u8 {
    return switch (kind) {
        .ihub_defense => "Sov hub defense",
        .tcu_defense => "TCU defense",
        .station_defense => "Station defense",
        .station_freeport => "Station freeport",
        .other => "Sov campaign",
    };
}

/// Factions with as many systems keep their order, as the sort is stable.
fn occupiesMore(counts: *const std.EnumArray(Faction, usize), first: Faction, second: Faction) bool {
    return counts.get(first) > counts.get(second);
}

/// Who occupies a warzone system, how far it's contested, and who owns it when that's another.
fn addWarfare(tooltip: *Tooltip, system: faction_warfare.System) void {
    const occupier = system.occupier orelse return;
    const shade = look.factionColorOf(occupier);
    switch (system.state) {
        .vulnerable => tooltip.addColoredRow("Warfare", shade, "{s}, vulnerable", .{occupier.name()}),
        .captured => tooltip.addColoredRow("Warfare", shade, "{s}, captured", .{occupier.name()}),
        .uncontested, .contested => tooltip.addColoredRow("Warfare", shade, "{s}, {d}% contested", .{ occupier.name(), system.contested_percent }),
    }
    const owner = system.owner orelse return;
    if (owner != occupier) tooltip.addRow("Owned by", "{s}", .{owner.name()});
}

/// The hub's ADM, and when it can next be attacked unless its window is over; ESI's windows all end within a day, so they need no date.
fn addHub(tooltip: *Tooltip, colors: *const MapColors, hub: sov_hubs.Hub, now_seconds: i64) void {
    const shade = look.admColor(colors, hub.adm_tenths);
    const adm = admText(hub.adm_tenths);
    const end = timeOfDay(hub.end_seconds);
    if (now_seconds >= hub.end_seconds) {
        tooltip.addColoredRow("ADM", shade, "{s}", .{adm.slice()});
    } else if (now_seconds >= hub.start_seconds) {
        tooltip.addColoredRow("ADM", shade, "{s}, vulnerable until {s} EVE time", .{ adm.slice(), end.slice() });
    } else {
        tooltip.addColoredRow("ADM", shade, "{s}, vulnerable {s}-{s} EVE time", .{ adm.slice(), timeOfDay(hub.start_seconds).slice(), end.slice() });
    }
}

/// "4.2".
fn admText(adm_tenths: u8) FixedText {
    return .print("{d}.{d}", .{ adm_tenths / 10, adm_tenths % 10 });
}

/// "09:30", UTC.
fn timeOfDay(seconds: i64) FixedText {
    const minutes: u64 = @intCast(@divFloor(@mod(seconds, std.time.s_per_day), std.time.s_per_min));
    return .print("{d:0>2}:{d:0>2}", .{ minutes / 60, minutes % 60 });
}

/// "45m", "2h 10m" or "1d 4h"; at least a minute.
fn countdownText(seconds: i64) FixedText {
    const minutes = @max(1, @divFloor(seconds + std.time.s_per_min - 1, std.time.s_per_min));
    if (minutes < 60) return .print("{d}m", .{minutes});
    const hours = @divFloor(minutes, 60);
    if (hours < 24) return .print("{d}h {d:0>2}m", .{ hours, @mod(minutes, 60) });
    return .print("{d}d {d}h", .{ @divFloor(hours, 24), @mod(hours, 24) });
}

fn incursionStateName(state: incursions_mod.State) []const u8 {
    return switch (state) {
        .established => "Established",
        .mobilizing => "Mobilizing",
        .withdrawing => "Withdrawing",
    };
}

fn shipSizeName(size: wormholes_mod.ShipSize) []const u8 {
    return switch (size) {
        .small => "Small",
        .medium => "Medium",
        .large => "Large",
        .xlarge => "Extra large",
        .capital => "Capital",
        .unknown => "Unknown",
    };
}

fn signatureText(signature: *const FixedText) []const u8 {
    return if (signature.length > 0) signature.slice() else "unscanned";
}

/// One line per hub `system` links to, and for Turnur itself how many systems link to it.
fn addWormholes(tooltip: *Tooltip, colors: *const MapColors, connections: *const Connections, system: SystemIndex) void {
    if (universe.systemInfo(system).id == wormholes_mod.TURNUR_ID) tooltip.addColoredRow("Wormholes", colors.wormhole_color, "{d} connections from Turnur", .{connections.countTo(.turnur)});
    for (connections.slice()) |*connection| {
        if (connection.system != system) continue;
        tooltip.addColoredRow("Wormhole", colors.wormhole_color, "{s} via {s}, {s}, {d}h left", .{ hubName(connection.hub), signatureText(&connection.signature), shipSizeName(connection.ship_size), connection.remaining_hours });
    }
}

/// One line per gate out of `system`.
fn addBridges(tooltip: *Tooltip, colors: *const MapColors, bridges: *const Bridges, system: SystemIndex) void {
    for (bridges.slice()) |bridge| {
        if (bridge.from != system) continue;
        tooltip.addColoredRow("Ansiblex", colors.ansiblex_color, "To {s}{s}", .{ universe.systemName(bridge.to), if (bridges.isTwoWay(bridge)) "" else ", one way" });
    }
}

fn stormName(kind: storms_mod.Kind) []const u8 {
    return switch (kind) {
        .electric => "Electric",
        .exotic => "Exotic",
        .gamma => "Gamma Ray",
        .plasma => "Plasma",
    };
}

fn reachesMore(reach: *const jump_range.Reach, first: RegionIndex, second: RegionIndex) bool {
    const first_count = reach.region_counts[first.toInt()];
    const second_count = reach.region_counts[second.toInt()];
    if (first_count != second_count) return first_count > second_count;
    return first.toInt() < second.toInt();
}

/// Distances to two decimal places, since at one a distance just past the range would round down to it.
fn addRange(tooltip: *Tooltip, reach: *const jump_range.Reach, system: SystemIndex) void {
    if (system == reach.origin) {
        tooltip.addRow("Jump range", "{s}, from here", .{jump_range.shipName(reach.ship)});
        return;
    }
    const is_reached = reach.includes(system);
    const why_not = if (is_reached) "" else if (jump_range.acceptsJumps(system)) ", out of range" else ", no cyno possible";
    tooltip.addInkRow("Jump range", if (is_reached) .text else .muted, "{d:.2} ly from {s}{s}", .{ jump_range.distanceLightYears(reach.origin, system), universe.systemName(reach.origin), why_not });
}

/// One line per storm, as overlapping ones both apply.
fn addStorms(tooltip: *Tooltip, colors: *const MapColors, storms: *const Storms, system: SystemIndex) void {
    for (storms.slice()) |*storm| {
        const zone = storm.zoneOf(system) orelse continue;
        const name = stormName(storm.kind);
        const center = universe.systemName(storm.center);
        const storm_color = look.stormColor(colors, storm.kind);
        switch (zone) {
            .center => tooltip.addColoredRow("Storm", storm_color, "{s}, centered here, reported {d}h ago", .{ name, storm.hours_in_system }),
            .core => tooltip.addColoredRow("Storm", storm_color, "{s} core, centered on {s}", .{ name, center }),
            .periphery => tooltip.addColoredRow("Storm", storm_color, "{s} periphery, centered on {s}", .{ name, center }),
        }
    }
}

/// A constellation holds one incursion at most, so the first found is the only one.
fn addIncursion(tooltip: *Tooltip, colors: *const MapColors, incursions: *const Incursions, system: SystemIndex) void {
    for (incursions.slice()) |*incursion| {
        if (!incursion.infested.isSet(system.toInt())) continue;
        const state = incursionStateName(incursion.state);
        if (incursion.staging == system) {
            tooltip.addColoredRow("Incursion", colors.incursion_color, "Staging here: {s}, {d}% influence", .{ state, incursion.influence_percent });
        } else {
            tooltip.addColoredRow("Incursion", colors.incursion_color, "Staged from {s}: {s}, {d}% influence", .{ universe.systemName(incursion.staging), state, incursion.influence_percent });
        }
        return;
    }
}

/// `stats` names the defender, null until the first fetch.
fn addCampaign(tooltip: *Tooltip, colors: *const MapColors, campaigns: *const Campaigns, stats: ?*const Snapshot, system: SystemIndex, now_seconds: i64) void {
    const campaign = campaigns.soonestIn(system) orelse return;
    const kind = campaignKindName(campaign.kind);
    if (campaign.hasStarted(now_seconds)) {
        tooltip.addColoredRow("Sov timer", colors.sov_timer_color, "{s}, running: defender {d}%, attackers {d}%", .{ kind, campaign.defender_percent, campaign.attackers_percent });
    } else {
        tooltip.addColoredRow("Sov timer", colors.sov_timer_color, "{s}, starts in {s}", .{ kind, countdownText(campaign.start_seconds - now_seconds).slice() });
    }
    const snapshot = stats orelse return;
    if (snapshot.allianceName(campaign.defender_id)) |defender| tooltip.addRow("Defender", "{s}", .{defender});
}

fn addCharacters(tooltip: *Tooltip, characters: []const []const u8) void {
    if (characters.len == 0) return;
    if (characters.len > MAX_CHARACTERS_NAMED) {
        tooltip.addRow("Here", "{d} characters", .{characters.len});
        return;
    }
    var names_buffer: [TOOLTIP_LINE_MAX]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&names_buffer);
    for (characters, 0..) |name, index| {
        writer.print("{s}{s}", .{ if (index == 0) "" else ", ", name }) catch {};
    }
    tooltip.addRow("Here", "{s}", .{writer.buffered()});
}

const testing = std.testing;

const DEFAULT_COLORS: MapColors = .{};

const STORM_REPLY =
    \\[{"observation_type":"gamma_a","observation_category":"storm","hours_in_system":17,"system_id":30000439}]
;
const INCURSION_REPLY =
    \\[{"infested_solar_systems":[30000142,30000144],"influence":0.5,"staging_solar_system_id":30000142,"state":"mobilizing"}]
;

const CAMPAIGN_REPLY =
    \\[{"attackers_score":0.4,"defender_id":99,"defender_score":0.6,"event_type":"ihub_defense","solar_system_id":30000142,"start_time":"2026-11-09T22:00:00Z"}]
;

fn testClient(system: SystemIndex, name: []const u8) marks.Mark {
    return .{ .system = system, .source_window = .fromInt(0x1000), .character_name = name, .label = name, .color = 0, .is_active = false };
}

test "the always on top control's tooltip gives its state, as a plain line" {
    try testing.expect(!mapControlTooltip(.always_on_top, true).isDetailed());
    try testing.expectEqualStrings("Always on Top: On", mapControlTooltip(.always_on_top, true).line(0));
    try testing.expectEqualStrings("Always on Top: Off", mapControlTooltip(.always_on_top, false).line(0));
}

test "the sovereignty legend sums up what it doesn't name" {
    var snapshot: Snapshot = try .init(testing.allocator);
    defer snapshot.deinit();
    var ranks: ownership.HolderRanks = .{ .colors = @splat(0), .unclaimed_count = 2 };
    ranks.count = ranks.holders.len;
    for (&ranks.holders, 0..) |*ranked, index| {
        ranked.* = .{ .holder = .fromInt(index), .system_count = 3 };
        try snapshot.holder_ids.append(testing.allocator, @intCast(index));
        try snapshot.holder_names.append(testing.allocator, "");
    }
    const legend = sovereigntyLegend(&DEFAULT_COLORS, &ranks, &snapshot);
    try testing.expectEqual(LEGEND_MAX_ROWS, legend.row_count);
    try testing.expectEqualStrings("Unknown", legend.rows[0].text.slice());
    try testing.expectEqualStrings("3", legend.rows[0].value.slice());
    try testing.expectEqualStrings("Others", legend.rows[LEGEND_MAX_ROWS - 2].text.slice());
    try testing.expectEqualStrings("18", legend.rows[LEGEND_MAX_ROWS - 2].value.slice());
    try testing.expectEqualStrings("Unclaimed", legend.rows[LEGEND_MAX_ROWS - 1].text.slice());
    try testing.expectEqualStrings("2", legend.rows[LEGEND_MAX_ROWS - 1].value.slice());
}

test "the delta legend waits for a second hour, then spans the largest change" {
    try testing.expectEqualStrings("Waiting for a second hour", deltaLegend(&DEFAULT_COLORS, 0, false).rows[0].text.slice());
    const legend = deltaLegend(&DEFAULT_COLORS, 12, true);
    try testing.expectEqualStrings("-12", legend.ramp_low.slice());
    try testing.expectEqualStrings("+12", legend.ramp_high.slice());
}

test "a heat legend says why it has no scale" {
    try testing.expectEqualStrings("Waiting for figures", heatLegend(&DEFAULT_COLORS, .ship_kills, 0, false, null).rows[0].text.slice());
    try testing.expectEqualStrings("None on the map", heatLegend(&DEFAULT_COLORS, .ship_kills, 0, true, null).rows[0].text.slice());
    try testing.expectEqualStrings("Ship kills, 7d", heatLegend(&DEFAULT_COLORS, .ship_kills, 5, true, .week).title.slice());
    const legend = heatLegend(&DEFAULT_COLORS, .jumps, 40, true, null);
    try testing.expectEqualStrings("Jumps", legend.title.slice());
    try testing.expectEqualStrings("40", legend.ramp_high.slice());
}

test "an exit's label names the system it leads to and its region" {
    const jita = universe.findSystem("Jita").?;
    const exit: layout.Exit = .{ .from_index = .fromInt(0), .destination = jita, .region = universe.systemInfo(jita).region, .x = 0, .y = 0 };
    try testing.expectEqualStrings("Jita - The Forge", exitLabel(exit).slice());
}

test "a map of several regions is titled with all their names" {
    const forge = universe.systemInfo(universe.findSystem("Jita").?).region;
    const domain = universe.systemInfo(universe.findSystem("Amarr").?).region;
    try testing.expectEqualStrings("The Forge", regionsTitle(&.{forge}).slice());
    try testing.expectEqualStrings("The Forge + Domain", regionsTitle(&.{ forge, domain }).slice());
}

test "Range View is titled with its ship and middle, and its rings with whole or half light years" {
    const shown: SystemMap = .{ .range = .measure(universe.findSystem("1DQ1-A").?, .command_carrier) };
    try testing.expectEqualStrings("Command Carrier Range from 1DQ1-A", systemMapTitle(&shown).slice());
    var ring: layout.Ring = .{ .light_years = 2, .is_range = false, .x = 0, .y = 0, .radius = 10 };
    try testing.expectEqualStrings("2 ly", ringLabel(ring).slice());
    ring.light_years = 7.5;
    try testing.expectEqualStrings("7.5 ly", ringLabel(ring).slice());
}

test "Jump Tree is titled with its jumps and origin, and its rows with their jumps" {
    const origin = universe.findSystem("C-J6MT").?;
    const near: SystemMap = .{ .tree = .measure(origin, 1) };
    const far: SystemMap = .{ .tree = .measure(origin, 2) };
    try testing.expectEqualStrings("1 Jump from C-J6MT", systemMapTitle(&near).slice());
    try testing.expectEqualStrings("2 Jumps from C-J6MT", systemMapTitle(&far).slice());
    try testing.expectEqualStrings("2", jumpRowLabel(.{ .jumps = 2, .top = 0, .bottom = 10 }).slice());
}

test "a system's tooltip reports what's known about it" {
    var snapshot: Snapshot = try .init(testing.allocator);
    defer snapshot.deinit();
    const jita = universe.findSystem("Jita").?;
    try snapshot.applyKills("[{\"npc_kills\":40,\"pod_kills\":2,\"ship_kills\":7,\"system_id\":30000142}]");

    const tooltip = systemTooltip(&DEFAULT_COLORS, .{
        .system = jita,
        .stats = &snapshot,
        .characters = &.{"Bravo"},
        .intel_message = "hostile",
        .intel_age_ms = 300_000,
    });
    try testing.expectEqualStrings("Jita", tooltip.line(0));
    try testing.expectEqualStrings("0.9", tooltip.accent.slice());
    try testing.expectEqualStrings("The Forge", tooltip.aside.slice());
    try testing.expectEqualStrings("Constellation", tooltip.label(1));
    try testing.expectEqualStrings("Kimotoro", tooltip.line(1));
    try testing.expectEqualStrings("7 ships, 2 pods", tooltip.line(2));
    try testing.expectEqualStrings("40", tooltip.line(3));
    try testing.expectEqualStrings("Bravo", tooltip.line(5));
    try testing.expectEqualStrings("Intel", tooltip.label(6));
    try testing.expectEqualStrings("5m ago: hostile", tooltip.line(6));
    try testing.expect(tooltip.isDetailed());
}

test "a tooltip without stats leaves those lines out" {
    const tooltip = systemTooltip(&DEFAULT_COLORS, .{ .system = universe.findSystem("Jita").? });
    try testing.expectEqual(3, tooltip.line_count);
}

test "a span's tooltip gives Eve Stars' sums and the hours they cover" {
    const jita = universe.findSystem("Jita").?;
    var systems: [universe.SYSTEM_COUNT]stats_mod.SystemStats = @splat(.{});
    systems[jita.toInt()] = .{ .ship_kills = 103, .pod_kills = 40, .npc_kills = 188, .jumps = 2703 };
    const activity: Activity = .{ .allocator = testing.allocator, .systems = &systems, .span = .week, .kill_hours = 3, .jump_hours = 0 };
    const tooltip = systemTooltip(&DEFAULT_COLORS, .{ .system = jita, .activity = &activity });
    try testing.expectEqualStrings("103 ships, 40 pods in 3h", tooltip.line(2));
    try testing.expectEqualStrings("188 in 3h", tooltip.line(3));
    // Past the week Eve Stars keeps jumps for, there's no jumps line.
    try testing.expectEqualStrings("Planets", tooltip.label(4));
}

test "a system's tooltip says when routes avoid it" {
    const tooltip = systemTooltip(&DEFAULT_COLORS, .{ .system = universe.findSystem("Jita").?, .avoided_area = "" });
    try testing.expectEqualStrings("Avoided", tooltip.line(tooltip.line_count - 1));
    const in_area = systemTooltip(&DEFAULT_COLORS, .{ .system = universe.findSystem("Jita").?, .avoided_area = "The Forge" });
    try testing.expectEqualStrings("Avoided with The Forge", in_area.line(in_area.line_count - 1));
}

test "many characters are counted rather than named" {
    const names = [_][]const u8{ "A", "B", "C", "D", "E" };
    const tooltip = systemTooltip(&DEFAULT_COLORS, .{ .system = universe.findSystem("Jita").?, .characters = &names });
    try testing.expectEqualStrings("5 characters", tooltip.line(tooltip.line_count - 1));
}

test "a pin's tooltip names who's there under the system, headed as the system's own tooltip is" {
    const jita = universe.findSystem("Jita").?;
    const tooltip = clientsTooltip(&DEFAULT_COLORS, .{ .system = jita }, &.{ testClient(jita, "Alpha"), testClient(jita, "Bravo") });
    const system_tooltip = systemTooltip(&DEFAULT_COLORS, .{ .system = jita });
    try testing.expectEqualStrings(system_tooltip.line(0), tooltip.line(0));
    try testing.expectEqualStrings(system_tooltip.accent.slice(), tooltip.accent.slice());
    try testing.expectEqualStrings(system_tooltip.aside.slice(), tooltip.aside.slice());
    try testing.expect(tooltip.isDetailed());
    try testing.expectEqual(3, tooltip.line_count);
    try testing.expectEqualStrings("Alpha", tooltip.line(1));
    try testing.expectEqualStrings("Bravo", tooltip.line(2));
}

test "a region's pin gives each client's system beside its name" {
    const jita = universe.findSystem("Jita").?;
    const perimeter = universe.findSystem("Perimeter").?;
    const tooltip = clientsTooltip(&DEFAULT_COLORS, .{ .region = universe.systemInfo(jita).region }, &.{ testClient(jita, "Alpha"), testClient(perimeter, "Bravo") });
    try testing.expectEqualStrings("The Forge", tooltip.line(0));
    try testing.expectEqualStrings("Perimeter", tooltip.label(2));
    try testing.expectEqualStrings("Bravo", tooltip.line(2));
}

test "a pin's tooltip counts the clients it has no row for" {
    const jita = universe.findSystem("Jita").?;
    const clients: [MAX_CLIENT_ROWS + 1]marks.Mark = @splat(testClient(jita, "Alpha"));
    const full = clientsTooltip(&DEFAULT_COLORS, .{ .system = jita }, clients[0..MAX_CLIENT_ROWS]);
    try testing.expectEqualStrings("Alpha", full.line(MAX_CLIENT_ROWS));
    const over = clientsTooltip(&DEFAULT_COLORS, .{ .system = jita }, &clients);
    try testing.expectEqual(full.line_count, over.line_count);
    try testing.expectEqualStrings("+2 more", over.line(MAX_CLIENT_ROWS));
}

test "a system's tooltip says how far it is from a jump range's origin, and why it's out" {
    const origin = universe.findSystem("1DQ1-A").?;
    const titan: jump_range.Reach = .measure(origin, .titan);
    try testing.expectEqualStrings("Titan, from here", systemTooltip(&DEFAULT_COLORS, .{ .system = origin, .reach = &titan }).line(3));
    try testing.expectEqualStrings("0.51 ly from 1DQ1-A", systemTooltip(&DEFAULT_COLORS, .{ .system = universe.findSystem("8WA-Z6").?, .reach = &titan }).line(3));
    try testing.expectEqualStrings("6.46 ly from 1DQ1-A, out of range", systemTooltip(&DEFAULT_COLORS, .{ .system = universe.findSystem("UEXO-Z").?, .reach = &titan }).line(3));
    const lowsec: jump_range.Reach = .measure(universe.findSystem("Amamake").?, .titan);
    try testing.expectEqualStrings("0.86 ly from Amamake, no cyno possible", systemTooltip(&DEFAULT_COLORS, .{ .system = universe.findSystem("Osoggur").?, .reach = &lowsec }).line(3));
}

test "a range's legend gives the total, the biggest regions and sums up the rest" {
    const reach: jump_range.Reach = .measure(universe.findSystem("1DQ1-A").?, .jump_freighter);
    const legend = rangeLegend(&DEFAULT_COLORS, &reach);
    try testing.expectEqualStrings("Jump Freighter from 1DQ1-A", legend.title.slice());
    try testing.expectEqualStrings("Within 10.0 ly", legend.rows[0].text.slice());
    try testing.expect(std.mem.endsWith(u8, legend.rows[0].value.slice(), " systems"));
    try testing.expect(legend.row_count >= 2);
    try testing.expect(legend.row_count <= LEGEND_MAX_ROWS);
}

test "a range with nothing in it says so" {
    var reach: jump_range.Reach = .{ .origin = universe.findSystem("Jita").?, .ship = .titan };
    reach.count = 0;
    try testing.expectEqualStrings("No systems within 6.0 ly", rangeLegend(&DEFAULT_COLORS, &reach).rows[0].text.slice());
}

test "a region's tooltip counts what's in jump range only while one shows" {
    const reach: jump_range.Reach = .measure(universe.findSystem("1DQ1-A").?, .titan);
    const region = universe.systemInfo(reach.origin).region;
    try testing.expectEqual(2, regionTooltip(&DEFAULT_COLORS, .{ .region = region, .system_count = 10 }).line_count);
    try testing.expectEqual(3, regionTooltip(&DEFAULT_COLORS, .{ .region = region, .system_count = 10, .reach = &reach }).line_count);
}

test "a system's tooltip names the storm over it and how it stands" {
    const storms: Storms = try .parse(testing.allocator, STORM_REPLY);
    const center = storms.storms[0].center;
    var links = universe.neighbours(center);
    try testing.expectEqualStrings("Gamma Ray, centered here, reported 17h ago", systemTooltip(&DEFAULT_COLORS, .{ .system = center, .storms = &storms }).line(3));
    try testing.expectEqualStrings("Gamma Ray core, centered on OEG-K9", systemTooltip(&DEFAULT_COLORS, .{ .system = links.next().?, .storms = &storms }).line(3));
    try testing.expectEqual(3, systemTooltip(&DEFAULT_COLORS, .{ .system = universe.findSystem("Jita").?, .storms = &storms }).line_count);
}

test "a region's tooltip names the storms centred in it" {
    const storms: Storms = try .parse(testing.allocator, STORM_REPLY);
    const region = universe.systemInfo(storms.storms[0].center).region;
    try testing.expectEqualStrings("Gamma Ray at OEG-K9", regionTooltip(&DEFAULT_COLORS, .{ .region = region, .system_count = 10, .storms = &storms }).line(2));
}

test "the storm legend lists what reaches the map, and is absent without any" {
    const storms: Storms = try .parse(testing.allocator, STORM_REPLY);
    const nearby = [_]layout.Node{.{ .system = storms.storms[0].center, .x = 0, .y = 0 }};
    const row = stormLegend(&DEFAULT_COLORS, &storms, &nearby).?.rows[0];
    try testing.expectEqualStrings("Gamma Ray", row.text.slice());
    try testing.expectEqualStrings("OEG-K9, 17h", row.value.slice());
    const distant = [_]layout.Node{.{ .system = universe.findSystem("Jita").?, .x = 0, .y = 0 }};
    try testing.expect(stormLegend(&DEFAULT_COLORS, &storms, &distant) == null);
}

test "a system's tooltip says how it stands in an incursion" {
    const incursions: Incursions = try .parse(testing.allocator, INCURSION_REPLY);
    const jita = universe.findSystem("Jita").?;
    try testing.expectEqualStrings("Staging here: Mobilizing, 50% influence", systemTooltip(&DEFAULT_COLORS, .{ .system = jita, .incursions = &incursions }).line(3));
    try testing.expectEqualStrings("Staged from Jita: Mobilizing, 50% influence", systemTooltip(&DEFAULT_COLORS, .{ .system = universe.findSystemById(30000144).?, .incursions = &incursions }).line(3));
    try testing.expectEqual(3, systemTooltip(&DEFAULT_COLORS, .{ .system = universe.findSystem("Amarr").?, .incursions = &incursions }).line_count);
}

test "a region's tooltip names the incursions staging in it" {
    const incursions: Incursions = try .parse(testing.allocator, INCURSION_REPLY);
    const region = universe.systemInfo(incursions.incursions[0].staging).region;
    try testing.expectEqualStrings("Staging at Jita", regionTooltip(&DEFAULT_COLORS, .{ .region = region, .system_count = 10, .incursions = &incursions }).line(2));
}

test "the incursion legend lists what reaches the map, and is absent without any" {
    const incursions: Incursions = try .parse(testing.allocator, INCURSION_REPLY);
    const nearby = [_]layout.Node{.{ .system = incursions.incursions[0].staging, .x = 0, .y = 0 }};
    const row = incursionLegend(&DEFAULT_COLORS, &incursions, &nearby).?.rows[0];
    try testing.expectEqualStrings("Jita", row.text.slice());
    try testing.expectEqualStrings("Mobilizing, 50%", row.value.slice());
    const distant = [_]layout.Node{.{ .system = universe.findSystem("Amarr").?, .x = 0, .y = 0 }};
    try testing.expect(incursionLegend(&DEFAULT_COLORS, &incursions, &distant) == null);
}

test "a timer counts down to its start, then gives the defender's score" {
    const campaigns: Campaigns = try .parse(testing.allocator, CAMPAIGN_REPLY);
    const start = campaigns.campaigns[0].start_seconds;
    try testing.expectEqualStrings("45m", timerText(&campaigns.campaigns[0], start - 45 * 60).slice());
    try testing.expectEqualStrings("1m", timerText(&campaigns.campaigns[0], start - 5).slice());
    try testing.expectEqualStrings("2h 05m", timerText(&campaigns.campaigns[0], start - (2 * 60 + 5) * 60).slice());
    try testing.expectEqualStrings("1d 4h", timerText(&campaigns.campaigns[0], start - 28 * 3600).slice());
    try testing.expectEqualStrings("def 60%", timerText(&campaigns.campaigns[0], start).slice());
}

test "a system's tooltip gives its sov timer and defender" {
    var snapshot: Snapshot = try .init(testing.allocator);
    defer snapshot.deinit();
    try snapshot.applyCampaigns(CAMPAIGN_REPLY);
    try snapshot.applyNames("[{\"id\":99,\"name\":\"Defenders\"}]");
    const jita = universe.findSystem("Jita").?;
    const start = snapshot.campaigns.campaigns[0].start_seconds;
    const upcoming = systemTooltip(&DEFAULT_COLORS, .{ .system = jita, .stats = &snapshot, .campaigns = &snapshot.campaigns, .now_seconds = start - 600 });
    try testing.expectEqualStrings("Sov hub defense, starts in 10m", upcoming.line(upcoming.line_count - 2));
    try testing.expectEqualStrings("Defenders", upcoming.line(upcoming.line_count - 1));
    const running = systemTooltip(&DEFAULT_COLORS, .{ .system = jita, .campaigns = &snapshot.campaigns, .now_seconds = start });
    try testing.expectEqualStrings("Sov hub defense, running: defender 60%, attackers 40%", running.line(running.line_count - 1));
}

test "a system's tooltip gives its hub's ADM, and when it's vulnerable until that's over" {
    var snapshot: Snapshot = try .init(testing.allocator);
    defer snapshot.deinit();
    const system = universe.findSystem("Jita").?;
    try snapshot.applyHubs("[{\"solar_system_id\":30000142,\"vulnerability_occupancy_level\":4.2,\"vulnerable_start_time\":\"2026-12-27T22:05:00Z\",\"vulnerable_end_time\":\"2026-12-28T02:20:00Z\"}]");
    const hub = snapshot.hubs[system.toInt()].?;

    const upcoming = systemTooltip(&DEFAULT_COLORS, .{ .system = system, .stats = &snapshot, .now_seconds = hub.start_seconds - 1 });
    try testing.expectEqualStrings("ADM", upcoming.label(2));
    try testing.expectEqualStrings("4.2, vulnerable 22:05-02:20 EVE time", upcoming.line(2));
    const open = systemTooltip(&DEFAULT_COLORS, .{ .system = system, .stats = &snapshot, .now_seconds = hub.start_seconds });
    try testing.expectEqualStrings("4.2, vulnerable until 02:20 EVE time", open.line(2));
    const over = systemTooltip(&DEFAULT_COLORS, .{ .system = system, .stats = &snapshot, .now_seconds = hub.end_seconds });
    try testing.expectEqualStrings("4.2", over.line(2));
}

test "the ADM legend says why it has no scale" {
    var snapshot: Snapshot = try .init(testing.allocator);
    defer snapshot.deinit();
    const nodes = [_]layout.Node{.{ .system = universe.findSystem("Jita").?, .x = 0, .y = 0 }};
    try testing.expectEqualStrings("Waiting for figures", admLegend(&DEFAULT_COLORS, null, &nodes).rows[0].text.slice());
    try testing.expectEqualStrings("Waiting for figures", admLegend(&DEFAULT_COLORS, &snapshot, &nodes).rows[0].text.slice());
    try snapshot.applyHubs("[{\"solar_system_id\":30002187,\"vulnerability_occupancy_level\":4.2}]");
    try testing.expectEqualStrings("No sov hubs on the map", admLegend(&DEFAULT_COLORS, &snapshot, &nodes).rows[0].text.slice());
    try snapshot.applyHubs("[{\"solar_system_id\":30000142,\"vulnerability_occupancy_level\":4.2}]");
    const legend = admLegend(&DEFAULT_COLORS, &snapshot, &nodes);
    try testing.expectEqual(0, legend.row_count);
    try testing.expectEqualStrings("1.0", legend.ramp_low.slice());
    try testing.expectEqualStrings("6.0", legend.ramp_high.slice());
}

test "a portal's tooltip lists each connection between its system and hub" {
    var connections: Connections = .{};
    try connections.add(testing.allocator, "[{\"in_system_id\":30000205,\"in_signature\":\"UQL-360\",\"out_signature\":\"WJF-372\",\"max_ship_size\":\"large\",\"remaining_hours\":3},{\"in_system_id\":30000205}]", .thera);
    const obe = universe.findSystemById(30000205).?;
    const tooltip = portalTooltip(&DEFAULT_COLORS, &connections, obe, .thera);
    try testing.expectEqualStrings("Thera", tooltip.line(0));
    try testing.expectEqualStrings("UQL-360 here, WJF-372 in Thera", tooltip.line(1));
    try testing.expectEqualStrings("Large, about 3h left", tooltip.line(2));
    try testing.expectEqualStrings("unscanned here, unscanned in Thera", tooltip.line(3));
    try testing.expectEqualStrings("Thera via UQL-360, Large, 3h left", systemTooltip(&DEFAULT_COLORS, .{ .system = obe, .wormholes = &connections }).line(3));
}

test "a system's tooltip lists its Ansiblex gates, and a bridge's tooltip says which way it goes" {
    var bridges: Bridges = .{ .is_ready = true };
    const jita = universe.findSystem("Jita").?;
    const amarr = universe.findSystem("Amarr").?;
    bridges.bridges[0] = .{ .from = jita, .to = amarr };
    bridges.count = 1;
    const tooltip = systemTooltip(&DEFAULT_COLORS, .{ .system = jita, .bridges = &bridges });
    try testing.expectEqualStrings("To Amarr, one way", tooltip.line(tooltip.line_count - 1));
    try testing.expectEqualStrings("Jita to Amarr, one way", bridgeTooltip(&DEFAULT_COLORS, &bridges, jita, amarr).line(1));
    bridges.bridges[1] = .{ .from = amarr, .to = jita };
    bridges.count = 2;
    try testing.expectEqualStrings("Jita to Amarr, both ways", bridgeTooltip(&DEFAULT_COLORS, &bridges, jita, amarr).line(1));
}

test "Turnur's tooltip counts its connections" {
    var connections: Connections = .{};
    try connections.add(testing.allocator, "[{\"in_system_id\":30000205},{\"in_system_id\":30000142}]", .turnur);
    const turnur = universe.findSystemById(wormholes_mod.TURNUR_ID).?;
    try testing.expectEqualStrings("2 connections from Turnur", systemTooltip(&DEFAULT_COLORS, .{ .system = turnur, .wormholes = &connections }).line(3));
}

test "a warzone system's tooltip names its occupier, contest and owner" {
    var snapshot: Snapshot = try .init(testing.allocator);
    defer snapshot.deinit();
    try snapshot.applyWarfare("[{\"contested\":\"contested\",\"occupier_faction_id\":500003,\"owner_faction_id\":500002,\"solar_system_id\":30002957,\"victory_points\":37500,\"victory_points_threshold\":75000}]");
    const system = universe.findSystemById(30002957).?;
    const tooltip = systemTooltip(&DEFAULT_COLORS, .{ .system = system, .stats = &snapshot });
    try testing.expectEqualStrings("Amarr Empire, 50% contested", tooltip.line(tooltip.line_count - 3));
    try testing.expectEqualStrings("Minmatar Republic", tooltip.line(tooltip.line_count - 2));
}

test "the warfare legend lists the occupiers on the map, most systems first" {
    var snapshot: Snapshot = try .init(testing.allocator);
    defer snapshot.deinit();
    const nodes = [_]layout.Node{ .{ .system = .fromInt(0), .x = 0, .y = 0 }, .{ .system = .fromInt(1), .x = 0, .y = 0 }, .{ .system = .fromInt(2), .x = 0, .y = 0 } };
    try testing.expectEqualStrings("No warzone on the map", warfareLegend(&DEFAULT_COLORS, &snapshot, &nodes).rows[0].text.slice());
    snapshot.warfare[0] = .{ .occupier = .gallente_federation };
    snapshot.warfare[1] = .{ .occupier = .caldari_state };
    snapshot.warfare[2] = .{ .occupier = .caldari_state };
    const legend = warfareLegend(&DEFAULT_COLORS, &snapshot, &nodes);
    try testing.expectEqual(2, legend.row_count);
    try testing.expectEqualStrings("Caldari State", legend.rows[0].text.slice());
    try testing.expectEqualStrings("2", legend.rows[0].value.slice());
}

test "a system just past the regions offers to peer through it, or to stop" {
    const jita = universe.findSystem("Jita").?;
    try testing.expectEqualStrings("Shift+click to show 5 jumps past this border", systemTooltip(&DEFAULT_COLORS, .{ .system = jita, .peering = .available }).line(3));
    try testing.expectEqualStrings("Shift+click to hide the systems past this border", systemTooltip(&DEFAULT_COLORS, .{ .system = jita, .peering = .peered }).line(3));
    try testing.expectEqual(3, systemTooltip(&DEFAULT_COLORS, .{ .system = jita }).line_count);
}

test "a system with everything to report still names its characters and intel" {
    var snapshot: Snapshot = try .init(testing.allocator);
    defer snapshot.deinit();
    try snapshot.applyKills("[{\"npc_kills\":40,\"pod_kills\":2,\"ship_kills\":7,\"system_id\":30000439}]");
    try snapshot.applyJumps("[{\"ship_jumps\":12,\"system_id\":30000439}]");
    try snapshot.applySovereignty("[{\"alliance_id\":99,\"system_id\":30000439}]");
    try snapshot.applyCampaigns("[{\"attackers_score\":0.4,\"defender_id\":99,\"defender_score\":0.6,\"event_type\":\"ihub_defense\",\"solar_system_id\":30000439,\"start_time\":\"2026-11-09T22:00:00Z\"}]");
    try snapshot.applyNames("[{\"id\":99,\"name\":\"Defenders\"}]");
    try snapshot.applyHubs("[{\"solar_system_id\":30000439,\"vulnerability_occupancy_level\":4.2}]");
    const system = universe.findSystemById(30000439).?;
    const reach: jump_range.Reach = .measure(system, .titan);
    const storms: Storms = try .parse(testing.allocator,
        \\[{"observation_type":"gamma_a","observation_category":"storm","hours_in_system":17,"system_id":30000439},
        \\{"observation_type":"plasma_a","observation_category":"storm","hours_in_system":3,"system_id":30000439}]
    );
    const incursions: Incursions = try .parse(testing.allocator,
        \\[{"infested_solar_systems":[30000439],"influence":0.5,"staging_solar_system_id":30000439,"state":"mobilizing"}]
    );
    var connections: Connections = .{};
    try connections.add(testing.allocator, "[{\"in_system_id\":30000439}]", .thera);
    var bridges: Bridges = .{ .is_ready = true };
    bridges.bridges[0] = .{ .from = system, .to = universe.findSystem("Jita").? };
    bridges.count = 1;

    const tooltip = systemTooltip(&DEFAULT_COLORS, .{
        .system = system,
        .stats = &snapshot,
        .characters = &.{"Bravo"},
        .intel_message = "hostile",
        .avoided_area = "",
        .reach = &reach,
        .storms = &storms,
        .incursions = &incursions,
        .campaigns = &snapshot.campaigns,
        .wormholes = &connections,
        .bridges = &bridges,
        .peering = .available,
    });
    try testing.expectEqual(20, tooltip.line_count);
    try testing.expectEqualStrings("Here", tooltip.label(17));
    try testing.expectEqualStrings("Intel", tooltip.label(18));
}

test "a long intel line is cut to its buffer" {
    const message: [TOOLTIP_LINE_MAX * 2]u8 = @splat('x');
    const tooltip = systemTooltip(&DEFAULT_COLORS, .{ .system = universe.findSystem("Jita").?, .intel_message = &message });
    try testing.expectEqual(TOOLTIP_LINE_MAX - 1, tooltip.line(tooltip.line_count - 1).len);
}
