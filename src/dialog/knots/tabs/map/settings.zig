//! The settings of each of the Map tab's parts, and the switches that show them; main thread only.
const std = @import("std");
const ui = @import("ui");
const shell = @import("../../../../platform/shell.zig");
const config = @import("../../../../config.zig");
const evestars = @import("../../../../map/evestars.zig");
const session = @import("../../session.zig");
const style = @import("../../style.zig");
const widgets = @import("../../widgets.zig");
const chatlog = @import("../chatlog.zig");
const colors = @import("colors.zig");
const panel_settings = @import("../panel_settings.zig");
const parts = @import("parts.zig");
const preview = @import("preview.zig");
const window_mod = @import("../../window.zig");
const log = @import("../../../../log.zig");

const ColorsRef = session.Ref(config.MapColors);
const MapRef = session.Ref(config.MapPanel);
const Part = parts.Part;
const Window = window_mod.Window;
const slog = log.Scoped("dialog_knots");

const ZONE_FIELDS = [_][]const u8{ "route_avoid_zone1", "route_avoid_zone2", "route_avoid_zone3", "route_avoid_zone4", "route_avoid_zone5" };

/// How regions shown together are placed; spread_systems and compact_maps save it.
const RegionLayout = enum {
    apart,
    compact,
    spread_out,

    fn current(map: MapRef) RegionLayout {
        if (map.get("spread_systems")) return .spread_out;
        return if (map.get("compact_maps")) .compact else .apart;
    }

    fn save(self: RegionLayout, map: MapRef) void {
        map.set("spread_systems", self == .spread_out);
        if (self != .spread_out) map.set("compact_maps", self == .compact);
    }

    /// English.
    fn hint(self: RegionLayout) []const u8 {
        return switch (self) {
            .apart => "Regions shown together are kept well apart.",
            .compact => "Regions fit into each other's empty space, so they're drawn larger with shorter lines between them.",
            .spread_out => "Systems are spaced evenly, with fewer gates crossing and more room for names. They no longer sit where EVE's map has them.",
        };
    }
};

/// `ref_index` keys the switch apart from the same one drawn elsewhere.
pub fn showSwitch(window: *Window, context: *ui.Frame, part: Part, ref_index: usize) !void {
    const map = mapRef(window, ref_index);
    switch (part) {
        .window, .layout, .navigation, .background_names, .your_characters, .selection, .gates, .security, .activity, .sovereignty, .routes, .jump_range => {},
        .live_data => try window.bind.toggle(context, map, "live_stats", ""),
        .storms => try fetchedSwitch(window, context, map, "show_storms", map.get("live_stats")),
        .incursions => try fetchedSwitch(window, context, map, "show_incursions", map.get("live_stats")),
        .sov_timers => try fetchedSwitch(window, context, map, "show_sov_timers", map.get("live_stats")),
        .wormholes => try fetchedSwitch(window, context, map, "show_wormholes", map.get("live_stats")),
        .ansiblex => try fetchedSwitch(window, context, map, "show_ansiblex", window.session.global().get("evestars_enabled")),
        .kills => try window.bind.toggle(context, map, "show_kills", ""),
        .intel => try window.bind.toggle(context, map, "show_intel", ""),
        .region_dividers => try window.bind.toggle(context, map, "show_region_dividers", ""),
        .eve_stars => {
            var global = window.session.global();
            global.index = ref_index;
            try window.bind.toggle(context, global, "evestars_enabled", "");
        },
    }
}

pub fn show(window: *Window, context: *ui.Frame, part: Part, ref_index: usize) !void {
    const map = mapRef(window, ref_index);
    var map_colors = map.child("colors");
    map_colors.index = ref_index;
    switch (part) {
        .window => try panel_settings.windowRows(window, context, map, .map),
        .layout => try layout(window, context, map),
        .navigation => try navigation(window, context, map),
        .background_names => try colors.backgroundAndNames(window, context, map_colors),
        .live_data => try widgets.cardText(context, .str("knots.map.live_data"), &.{
            "Kills, jumps and sovereignty come from CCP and cover the last hour. With an Eve Stars token, the bar beside the metrics also sums the last 24 hours or 7 days.",
            "Storms, Incursions, Sov Timers and Thera & Turnur need it on.",
        }),
        .your_characters => try colors.yourCharacters(window, context, map, map_colors),
        .selection => try colors.selection(window, context, map_colors),
        .gates => try colors.gates(window, context, map_colors),
        .security => try colors.security(window, context, map_colors),
        .activity => try colors.activity(window, context, map_colors),
        .sovereignty => try colors.sovereignty(window, context, map_colors),
        .storms => try storms(window, context, map, map_colors),
        .incursions => {
            try liveDataNotice(window, context, map, part);
            try colors.color(window, context, map_colors, "incursion_color", "Color", "The systems an incursion infests.");
        },
        .sov_timers => {
            try liveDataNotice(window, context, map, part);
            try colors.color(window, context, map_colors, "sov_timer_color", "Color", "The square on a contested system, its countdown and its constellation's zone.");
        },
        .wormholes => {
            try liveDataNotice(window, context, map, part);
            try colors.color(window, context, map_colors, "wormhole_color", "Color", "The dashed lines marking a wormhole to either, and the ring around Turnur.");
        },
        .ansiblex => {
            try eveStarsNotice(window, context, part);
            try colors.color(window, context, map_colors, "ansiblex_color", "Color", "The arcs between your Eve Stars account's gates.");
            try window.widgets.cardNote(context, .str("knots.map.ansiblex.note"), "Needs an Eve Stars token, which can be read-only.", null);
        },
        .kills => try kills(window, context, map, map_colors),
        .intel => try intel(window, context, map_colors),
        .region_dividers => try colors.color(window, context, map_colors, "region_divider_color", "Color", "The lines Region Dividers draws between regions shown together."),
        .eve_stars => try eveStars(window, context),
        .routes => try routes(window, context, map, map_colors),
        .jump_range => {
            try colors.color(window, context, map_colors, "jump_range_color", "Jump Range", "Systems a ship can jump to, and the ring around the one it jumps from.");
            try colors.color(window, context, map_colors, "out_of_range_color", "Out of Jump Range", "Systems the ship can't reach.");
            try window.widgets.cardNote(context, .str("knots.map.range.note"), "Right-click a system on the map and pick Jump Range to choose a ship.", null);
        },
    }
}

/// A layer's switch, grayed while what it's fetched by is off.
fn fetchedSwitch(window: *Window, context: *ui.Frame, map: MapRef, comptime field: []const u8, is_fetched: bool) !void {
    const group = try widgets.openInlineGroup(context, ui.Key.str("knots.map.switch:" ++ field).indexed(map.index), is_fetched);
    try window.bind.toggle(context, map, field, "");
    try group.close(context);
}

fn layout(window: *Window, context: *ui.Frame, map: MapRef) !void {
    try panel_settings.fontRow(window, context, map, "For the systems' names. Those that don't fit show when you hover their system.");
    preview.lightRow(window, .system_names);
    const current: RegionLayout = .current(map);
    window.widgets.describeRow(current.hint());
    const row = try window.widgets.openWrappingBinding(context, .str("knots.map.region_layout"), "Region Layout");
    const picked = try window.widgets.segmented(context, .str("knots.map.region_layout.ways"), &.{ "Apart", "Compact", "Spread Out" }, @backingInt(current));
    if (picked) |index| std.enums.values(RegionLayout)[index].save(map);
    try row.close(context);
    window.widgets.describeRow("Also shows systems this many jumps into the next regions; 0 shows none.");
    try window.bind.number(context, map, "border_jumps", "Neighboring Systems", .{ .unit = "jumps", .singular_unit = "jump" });
    preview.lightRow(window, .neighboring_systems);
    try window.widgets.cardNote(context, .str("knots.map.border.note"), "Shift+click a gate leading out of the map to show 5 jumps past that border alone. Shift+click it again to hide them.", null);
}

fn navigation(window: *Window, context: *ui.Frame, map: MapRef) !void {
    window.widgets.describeRow("Opens a client's region when you switch to it, or when it jumps into another.");
    try window.bind.toggle(context, map, "follow_active", "Follow Active Client");
    window.widgets.describeRow("Scrolling out past the whole region opens the New Eden map. Off, only the map's title and the zoom-out button open it.");
    try window.bind.toggle(context, map, "wheel_opens_new_eden", "Scroll Out to New Eden");
    try window.widgets.cardNote(context, .str("knots.map.regions.note"), "Pick regions with the map's Regions button, or click a gate leading out of the map.", null);
}

fn storms(window: *Window, context: *ui.Frame, map: MapRef, map_colors: ColorsRef) !void {
    try liveDataNotice(window, context, map, .storms);
    try colors.color(window, context, map_colors, "electric_storm_color", "Electric Storms", "");
    try colors.color(window, context, map_colors, "exotic_storm_color", "Exotic Storms", "");
    try colors.color(window, context, map_colors, "gamma_storm_color", "Gamma Storms", "");
    try colors.color(window, context, map_colors, "plasma_storm_color", "Plasma Storms", "");
    try window.widgets.cardNote(context, .str("knots.map.storms.note"), "Positions come from EVE-Scout's player reports, so they can lag.", null);
}

fn kills(window: *Window, context: *ui.Frame, map: MapRef, map_colors: ColorsRef) !void {
    window.widgets.describeRow("How long a kill stays on the map and in the list.");
    try window.bind.number(context, map, "kill_lifetime_min", "Keep Kills For", .{ .unit = "min" });
    preview.lightRow(window, .{ .layer = .kills });
    try colors.color(window, context, map_colors, "kill_color", "Color", "The ripple and fading mark of a kill from zKillboard.");
    try window.widgets.cardNote(context, .str("knots.map.kills.note"), "The Intel card's zKillboard tab, on the map, lists them too.", null);
}

fn intel(window: *Window, context: *ui.Frame, map_colors: ColorsRef) !void {
    if (!window.session.global().target.chatlog.enabled) {
        try window.widgets.noticeWithButton(context, .str("knots.map.intel.logs"), "Intel comes from EVE's chat logs, so it needs Log Monitoring.", "Go to Log Monitoring", chatlog.PLACE);
    }
    try colors.color(window, context, map_colors, "intel_color", "Color", "The circle on a system named in an intel channel.");
    try colors.color(window, context, map_colors, "clear_intel_color", "Cleared Systems", "The same circle once someone calls the system clear.");
    try window.widgets.cardNote(context, .str("knots.map.intel.note"), "How long intel stays, and the panel that lists it, are on their own tab.", .toPage(.intel));
}

fn eveStars(window: *Window, context: *ui.Frame) !void {
    const global = window.session.global();
    const group = try window.widgets.openGroup(context, .str("knots.map.eve_stars"), global.get("evestars_enabled"));
    window.widgets.describeRow("Make one on the Eve Stars site, under Pilot then API. It's kept on this PC, outside your profiles.");
    const row = try window.widgets.openStackedBinding(context, .str("knots.map.token"), "API Token");
    try window.bind.textBox(context, global, "evestars_token", "evestars_...");
    const is_clicked = try widgets.glyphButton(context, .str("knots.map.token.get"), .open_window, "Get a Token", &style.add_button, false);
    if (is_clicked) shell.openUrl(evestars.SITE_URL) catch |err| slog.warn("Failed to open '{s}' in the browser: {}", .{ evestars.SITE_URL, err });
    try row.close(context);
    try window.widgets.cardNote(context, .str("knots.map.token.note"), "Then right-click a system on the map, or a report in the Intel Panel, to set it as a group's or character's destination.", null);
    try group.close(context);
}

fn routes(window: *Window, context: *ui.Frame, map: MapRef, map_colors: ColorsRef) !void {
    try eveStarsNotice(window, context, .routes);
    const group = try window.widgets.openGroup(context, .str("knots.map.routes"), window.session.global().get("evestars_enabled"));
    window.widgets.describeRow("Keep this the same as the game's autopilot setting, or a client may route differently between waypoints.");
    const preference = try window.widgets.openWrappingBinding(context, .str("knots.map.route_preference"), "Route Preference");
    try window.bind.segmentedBox(context, map, "route_preference", &.{ "Shorter", "Safer", "Less Secure" });
    try preference.close(context);
    window.widgets.describeRow("Your Eve Stars account's gates. Keep the game's Ansiblex setting the same.");
    try window.bind.toggle(context, map, "route_ansiblex", "Use Ansiblex Gates");
    const zones = try window.widgets.openGroup(context, .str("knots.map.zones"), map.get("route_ansiblex"));
    window.widgets.describeRow("Zone 1 is within 5 ly of the gate's capital, each next one 5 ly further.");
    try window.bind.toggleSegments(context, map, &ZONE_FIELDS, "Avoid Zones", &.{ "1", "2", "3", "4", "5" });
    try zones.close(context);
    window.widgets.describeRow("Flies the planned route whatever the game's autopilot settings, but takes a little longer to send.");
    try window.bind.toggle(context, map, "route_every_waypoint", "Every System as Waypoint");
    try group.close(context);
    try colors.color(window, context, map_colors, "route_color", "Planned Routes", "The line under the gates of a route planned with Eve Stars.");
    try colors.color(window, context, map_colors, "avoided_color", "Avoided Systems", "The cross on systems your routes avoid. Right-click a system on the map to add or remove it.");
}

fn liveDataNotice(window: *Window, context: *ui.Frame, map: MapRef, part: Part) !void {
    if (map.get("live_stats")) return;
    try window.widgets.noticeWithButton(context, ui.Key.str("knots.map.needs_live_data").indexed(@backingInt(part)), "Needs Live Data, which is off.", "Go to Live Data", parts.placeOf(.live_data));
}

fn eveStarsNotice(window: *Window, context: *ui.Frame, part: Part) !void {
    if (window.session.global().get("evestars_enabled")) return;
    try window.widgets.noticeWithButton(context, ui.Key.str("knots.map.needs_eve_stars").indexed(@backingInt(part)), "Needs Eve Stars, which is off.", "Go to Eve Stars", parts.placeOf(.eve_stars));
}

fn mapRef(window: *Window, ref_index: usize) MapRef {
    var map = window.session.profile().child("map_panel");
    map.index = ref_index;
    return map;
}
