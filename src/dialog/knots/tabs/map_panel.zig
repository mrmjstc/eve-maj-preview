//! The configuration window's Map Options tab: the map's size, font and layout, its layers and visibility, what it follows, and Eve Stars with its routes; main thread only.
const std = @import("std");
const ui = @import("ui");
const shell = @import("../../../platform/shell.zig");
const config = @import("../../../config.zig");
const evestars = @import("../../../map/evestars.zig");
const look = @import("../../../panels/map/look.zig");
const map_text = @import("../../../panels/map/text.zig");
const session = @import("../session.zig");
const style = @import("../style.zig");
const map_preview = @import("map_preview.zig");
const panel_preview = @import("panel_preview.zig");
const panel_settings = @import("panel_settings.zig");
const window_mod = @import("../window.zig");
const log = @import("../../../log.zig");

const MapRef = session.Ref(config.MapPanel);
const Window = window_mod.Window;
const slog = log.Scoped("dialog_knots");

/// How regions shown together are placed; spread_systems and compact_maps save it.
const RegionLayout = enum {
    apart,
    compact,
    spread_out,

    fn current(ref: MapRef) RegionLayout {
        if (ref.get("spread_systems")) return .spread_out;
        return if (ref.get("compact_maps")) .compact else .apart;
    }

    fn save(self: RegionLayout, ref: MapRef) void {
        ref.set("spread_systems", self == .spread_out);
        if (self != .spread_out) ref.set("compact_maps", self == .compact);
    }
};

pub fn show(window: *Window, context: *ui.Frame) !void {
    const ref = window.session.profile().child("map_panel");

    const section = try window.widgets.openSection(context, "Map", "A map of one or more regions, with their gates, security and who's there. Hover a system for its details.", &style.section);
    try window.bind.toggle(context, ref, "show", "Enable Map");
    try window.widgets.hintText(context, .src(@src()), "Pick a region with its Regions button, or click a gate leading out of the map.");
    try section.close(context);

    const is_shown = ref.get("show");
    try layout(window, context, ref, is_shown);
    try layers(window, context, ref, is_shown);
    try panel_settings.visibility(window, context, ref, .map, .{ .is_shown = is_shown });
    try navigation(window, context, ref, is_shown);
    try eveStars(window, context, is_shown);
    try routes(window, context, ref, is_shown);
    map_preview.settle(window, context);
}

fn layout(window: *Window, context: *ui.Frame, ref: MapRef, is_shown: bool) !void {
    const section = try window.widgets.openNamedSection(context, "Layout:map", "Layout", "Layout", "The panel's size and font, and how its regions are placed. A bigger panel fits more system names.", &style.section);
    const options = try window.widgets.openGroup(context, .src(@src()), is_shown);
    const size = try window.widgets.openBinding(context, .src(@src()), "Size");
    try window.bind.sizeBoxes(context, ref, "width", "height");
    try size.close(context);
    const font = try window.widgets.openBinding(context, .src(@src()), "System Name Font");
    try panel_settings.fontBoxes(window, context, ref, .map);
    try font.close(context);
    map_preview.lightRow(window, .system_names);
    try panel_settings.fontHint(window, context, .map);
    try window.widgets.hintText(context, .src(@src()), "Names that don't fit show when you hover their system.");
    try window.widgets.hintText(context, .src(@src()), "The buttons, cards and tooltips take their look from Panel Theme on the Appearance tab.");
    try regionLayout(window, context, ref);
    try window.bind.number(context, ref, "border_jumps", "Neighboring Systems", .{ .unit = "jumps", .singular_unit = "jump" });
    map_preview.lightRow(window, .neighboring_systems);
    try window.widgets.hintText(context, .src(@src()), "Also shows the systems this many jumps into neighboring regions, beside the gates leading there and named for their region, with their intel and kills. 0 shows none.");
    try window.widgets.hintText(context, .src(@src()), "Shift+click a gate leading out of the map to show 5 jumps past that border alone, whatever this is set to. The map remembers it; Shift+click again to hide them.");
    try options.close(context);
    try section.close(context);
}

fn regionLayout(window: *Window, context: *ui.Frame, ref: MapRef) !void {
    const row = try window.widgets.openBinding(context, .str("knots.map_region_layout"), "Region Layout");
    const picked = try window.widgets.segmented(context, .str("knots.map_region_layout.box"), &.{ "Apart", "Compact", "Spread Out" }, @backingInt(RegionLayout.current(ref)));
    if (picked) |index| std.enums.values(RegionLayout)[index].save(ref);
    try row.close(context);
    try window.widgets.hintText(context, .src(@src()), "Apart keeps regions shown together well apart. Compact fits them into each other's empty space, so they're drawn larger with shorter lines between them.");
    try window.widgets.hintText(context, .src(@src()), "Spread Out spaces their systems evenly over the whole map, with fewer gates crossing and more room for names. Each region keeps to its own part of the map, but systems no longer sit where EVE's map has them.");
}

/// Named and ordered as in the map's own Layers menu.
fn layers(window: *Window, context: *ui.Frame, ref: MapRef, is_shown: bool) !void {
    const section = try window.widgets.openNamedSection(context, "Layers:map", "Layers", "Layers", "What the map draws over its systems. Its Layers button switches the same ones.", &style.section);
    const options = try window.widgets.openGroup(context, .src(@src()), is_shown);
    try window.bind.toggle(context, ref, "live_stats", "Live Data");
    map_preview.lightRow(window, .live_data);
    try window.widgets.hintText(context, .src(@src()), "Fetches kills, jumps and sovereignty from CCP while the panel shows. They cover the last hour; with an Eve Stars token, the span bar beside the metrics sums the last 24 hours or 7 days instead.");
    try window.widgets.hintText(context, .src(@src()), "Storms, Incursions, Sov Timers and Thera & Turnur need it on.");
    const live_data = try window.widgets.openGroup(context, .src(@src()), ref.get("live_stats"));
    try layer(window, context, ref, "show_storms", .storms, "Marks metaliminal storms and how far they spread. Positions come from EVE-Scout's player reports, so they can lag.");
    try layer(window, context, ref, "show_incursions", .incursions, "Marks the systems each incursion infests and where it stages, as reported by CCP.");
    try layer(window, context, ref, "show_sov_timers", .sov_timers, "Squares each system with a sovereignty campaign, with a countdown to its start, then the defender's score once it runs.");
    try layer(window, context, ref, "show_wormholes", .wormholes, "Marks each system with a wormhole to Thera or Turnur, from EVE-Scout's player reports. Hover the mark for its signatures.");
    try live_data.close(context);
    const with_eve_stars = try window.widgets.openGroup(context, .src(@src()), window.session.global().get("evestars_enabled"));
    try layer(window, context, ref, "show_ansiblex", .ansiblex, "Draws the gates your Eve Stars characters can jump, as arcs. Needs an Eve Stars token, which can be read-only.");
    try with_eve_stars.close(context);
    try layer(window, context, ref, "show_kills", .kills, "Follows zKillboard's live feed while the map shows: each kill ripples out and leaves a fading mark, and the Intel card's zKillboard tab lists those on the map.");
    const kills = try window.widgets.openGroup(context, .src(@src()), ref.get("show_kills"));
    try window.bind.number(context, ref, "kill_lifetime_min", "Keep Kills For", .{ .unit = "min" });
    map_preview.lightRow(window, .{ .layer = .kills });
    try window.widgets.hintText(context, .src(@src()), "How long a kill stays on the map and in the list.");
    try kills.close(context);
    // At the inspector's index, as the Intel tab has the same switch and the search draws every tab.
    var intel_ref = ref;
    intel_ref.index = panel_preview.INSPECTOR_INDEX;
    try layer(window, context, intel_ref, "show_intel", .intel, "Highlights systems named in intel channels. Needs log monitoring and an intel rule.");
    try layer(window, context, ref, "show_region_dividers", .region_dividers, "Draws a smooth line between regions shown together, as far from their systems as possible.");
    try options.close(context);
    try section.close(context);
}

fn layer(window: *Window, context: *ui.Frame, ref: MapRef, comptime field: []const u8, which: look.Layer, hint: []const u8) !void {
    try window.bind.toggle(context, ref, field, map_text.layerLabel(which));
    map_preview.lightRow(window, .{ .layer = which });
    try window.widgets.hintText(context, .str("knots.map_layer.hint:" ++ field), hint);
}

fn navigation(window: *Window, context: *ui.Frame, ref: MapRef, is_shown: bool) !void {
    const section = try window.widgets.openSection(context, "Navigation", "Which regions the map opens by itself, and how you leave them.", &style.section);
    const options = try window.widgets.openGroup(context, .src(@src()), is_shown);
    try window.bind.toggle(context, ref, "follow_active", "Follow Active Client");
    try window.widgets.hintText(context, .src(@src()), "Opens a client's region when you switch to it, or when it jumps into another.");
    try window.bind.toggle(context, ref, "wheel_opens_new_eden", "Scroll Out to New Eden");
    try window.widgets.hintText(context, .src(@src()), "Scrolling out past the whole region, after a pause, opens the New Eden map. Off, only the map's title and the zoom-out button open it.");
    try options.close(context);
    try section.close(context);
}

fn eveStars(window: *Window, context: *ui.Frame, is_shown: bool) !void {
    const section = try window.widgets.openSection(context, "Eve Stars", "Plans routes and sets destinations in your game clients through evestars.net.", &style.section);
    const global = window.session.global();
    const enable = try window.widgets.openGroup(context, .src(@src()), is_shown);
    var is_enabled: bool = global.get("evestars_enabled");
    const clicked = try window.widgets.switchRowWithLink(context, .src(@src()), "Enable Eve Stars", "Learn more", &is_enabled);
    if (clicked.is_flipped) global.set("evestars_enabled", is_enabled);
    if (clicked.is_action_clicked) shell.openUrl(evestars.SITE_URL) catch |err| slog.warn("Failed to open '{s}' in the browser: {}", .{ evestars.SITE_URL, err });
    try window.widgets.hintText(context, .src(@src()), "Applies to every profile.");
    try window.widgets.hintText(context, .src(@src()), "Right-click a system on the map, or a report in the Intel Panel, to set it as a group's or character's destination.");
    try enable.close(context);
    const options = try window.widgets.openGroup(context, .src(@src()), is_shown and global.get("evestars_enabled"));
    try window.bind.text(context, global, "evestars_token", "API Token", "evestars_...");
    try window.widgets.hintText(context, .src(@src()), "Make one on the Eve Stars site, under Pilot then API. It's kept on this PC, outside your profiles.");
    try options.close(context);
    try section.close(context);
}

fn routes(window: *Window, context: *ui.Frame, ref: MapRef, is_shown: bool) !void {
    const section = try window.widgets.openSection(context, "Routes", "How Eve Stars plans the routes you send. These can also be changed from the map's right-click menu.", &style.section);
    const options = try window.widgets.openGroup(context, .src(@src()), is_shown and window.session.global().get("evestars_enabled"));
    try window.bind.segmented(context, ref, "route_preference", "Route Preference", &.{ "Shorter", "Safer", "Less Secure" });
    try window.widgets.hintText(context, .src(@src()), "Keep this the same as the game's autopilot setting, or a client may route differently between waypoints.");
    try window.widgets.hintText(context, .src(@src()), "Routes avoid your Eve Stars account's saved list. Right-click a system on the map and pick Avoid System to add or remove it, or edit the list in Eve Stars' Settings.");
    try window.bind.toggle(context, ref, "route_ansiblex", "Use Ansiblex Gates");
    try window.widgets.hintText(context, .src(@src()), "Routes through your Eve Stars account's gates. Keep the game's Ansiblex setting the same.");
    const zones = try window.widgets.openGroup(context, .src(@src()), ref.get("route_ansiblex"));
    try window.bind.toggleSegments(context, ref, &.{ "route_avoid_zone1", "route_avoid_zone2", "route_avoid_zone3", "route_avoid_zone4", "route_avoid_zone5" }, "Avoid Ansiblex Zones", &.{ "1", "2", "3", "4", "5" });
    try window.widgets.hintText(context, .src(@src()), "Skips gates landing in these zones: zone 1 is within 5 ly of their alliance's capital, and each next zone 5 ly further out.");
    try zones.close(context);
    try window.bind.toggle(context, ref, "route_every_waypoint", "Every System as Waypoint");
    try window.widgets.hintText(context, .src(@src()), "Flies the planned route whatever the game's autopilot settings. Uses more of each character's ESI limit and takes a little longer.");
    try options.close(context);
    try section.close(context);
}
