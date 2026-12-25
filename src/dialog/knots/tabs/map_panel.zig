//! The configuration window's Map & Intel tab: its size, look, when it shows, its live figures, Eve Stars, the Intel Panel and the map's colours; main thread only.
const ui = @import("ui");
const shell = @import("../../../platform/shell.zig");
const config = @import("../../../config.zig");
const evestars = @import("../../../map/evestars.zig");
const session = @import("../session.zig");
const style = @import("../style.zig");
const map_colors = @import("map_colors.zig");
const panel_settings = @import("panel_settings.zig");
const window_mod = @import("../window.zig");
const log = @import("../../../log.zig");

const IntelRef = session.Ref(config.IntelPanel);
const MapRef = session.Ref(config.MapPanel);
const Window = window_mod.Window;
const slog = log.Scoped("dialog_knots");

pub fn show(window: *Window, context: *ui.Frame) !void {
    const ref = window.session.profile().child("map_panel");

    const section = try window.widgets.openSection(context, "Map", "A map of one or more regions, with their gates, security and who's there. Hover a system for its details.", &style.section);
    try window.bind.toggle(context, ref, "show", "Enable Map");
    try window.widgets.hintText(context, .src(@src()), "Pick a region with its Regions button, or click a gate leading out of the map.");
    try section.close(context);

    const is_shown = ref.get("show");
    try layout(window, context, ref, is_shown);
    try panel_settings.visibility(window, context, ref, .map, .{ .is_shown = is_shown });
    try behavior(window, context, ref, is_shown);
    try eveStars(window, context, ref, is_shown);
    try intelPanel(window, context, window.session.profile().child("intel_panel"));
    try map_colors.show(window, context, ref, is_shown);
}

fn eveStars(window: *Window, context: *ui.Frame, ref: MapRef, is_shown: bool) !void {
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
    try window.bind.toggle(context, ref, "show_ansiblex", "Show Ansiblex Gates");
    try window.widgets.hintText(context, .src(@src()), "Draws the gates your Eve Stars characters can jump, as dashed arcs. A read-only token is enough.");
    try window.bind.segmented(context, ref, "route_preference", "Route Preference", &.{ "Shorter", "Safer", "Less Secure" });
    try window.widgets.hintText(context, .src(@src()), "Keep this the same as the game's autopilot setting, or a client may route differently between waypoints.");
    try window.widgets.hintText(context, .src(@src()), "Routes avoid your Eve Stars account's saved list. Right-click a system on the map and pick Avoid System to add or remove it, or edit the list in Eve Stars' Settings.");
    try window.bind.toggle(context, ref, "route_ansiblex", "Use Ansiblex Gates");
    try window.widgets.hintText(context, .src(@src()), "Routes through your Eve Stars account's gates. Keep the game's Ansiblex setting the same.");
    const zones = try window.widgets.openGroup(context, .src(@src()), ref.get("route_ansiblex"));
    try window.bind.toggleSegments(context, ref, &.{ "route_avoid_zone1", "route_avoid_zone2", "route_avoid_zone3", "route_avoid_zone4", "route_avoid_zone5" }, "Avoid Zones", &.{ "1", "2", "3", "4", "5" });
    try window.widgets.hintText(context, .src(@src()), "Skips gates landing in these zones: zone 1 is within 5 ly of their alliance's capital, and each next zone 5 ly further out.");
    try zones.close(context);
    try window.bind.toggle(context, ref, "route_every_waypoint", "Set Every System as a Waypoint");
    try window.widgets.hintText(context, .src(@src()), "Flies the planned route whatever the game's autopilot settings. Uses more of each character's ESI limit and takes a little longer.");
    try window.widgets.hintText(context, .src(@src()), "These can also be changed from the map's right-click menu.");
    try options.close(context);
    try section.close(context);
}

fn intelPanel(window: *Window, context: *ui.Frame, ref: IntelRef) !void {
    const section = try window.widgets.openSection(context, "Intel Panel", "Lists every report from your intel channels, beside the map or on its own.", &style.section);
    try window.bind.toggle(context, ref, "show", "Enable Intel Panel");
    try window.widgets.hintText(context, .src(@src()), "Lists reports at any distance.");
    const options = try window.widgets.openGroup(context, .src(@src()), ref.get("show"));
    try window.bind.toggle(context, ref, "attached", "Inside Map");
    try window.widgets.hintText(context, .src(@src()), "Shows as a card over the map, below its search, with as many reports as fit. Off gives it a window of its own.");
    try window.bind.toggle(context, ref, "color_system_names", "Color System Names");
    try window.widgets.hintText(context, .src(@src()), "Shows each system in the same color as its name on thumbnails: System Colors first, then unique colors if those are on.");
    try window.bind.toggle(context, ref, "look_up_pilots", "Look Up Pilots");
    try window.widgets.hintText(context, .src(@src()), "Asks CCP which names linked in reports are pilots, so a report's right-click menu can open them on zKillboard. Leaves out the characters you have running.");
    try window.bind.toggle(context, ref, "show_timestamp", "Show Timestamps");
    try window.widgets.hintText(context, .src(@src()), "Shows how long ago each row came in, like \"5m ago\".");
    try window.bind.toggle(context, ref, "merge_enabled", "Merge Repeats");
    const merge = try window.widgets.openGroup(context, .src(@src()), ref.get("merge_enabled"));
    try window.bind.number(context, ref, "merge_window_sec", "Merge Window", .{ .unit = "s" });
    try window.widgets.hintText(context, .src(@src()), "Repeats this close together share a row with a count.");
    try merge.close(context);
    const detached = try window.widgets.openGroup(context, .src(@src()), !ref.get("attached"));
    const size = try window.widgets.openBinding(context, .src(@src()), "Size");
    try window.bind.sizeBoxes(context, ref, "width", "height");
    try size.close(context);
    const font = try window.widgets.openBinding(context, .src(@src()), "Font");
    try window.bind.fontBoxes(context, ref, "font_name", "font_size", "font_weight");
    try font.close(context);
    try panel_settings.visibilityRows(window, context, ref, .intel, true);
    try detached.close(context);
    try options.close(context);
    try section.close(context);
}

fn layout(window: *Window, context: *ui.Frame, ref: MapRef, is_shown: bool) !void {
    const section = try window.widgets.openNamedSection(context, "Layout:map", "Layout", "The panel's size and font. A bigger panel fits more system names.", &style.section);
    const options = try window.widgets.openGroup(context, .src(@src()), is_shown);
    const size = try window.widgets.openBinding(context, .src(@src()), "Size");
    try window.bind.sizeBoxes(context, ref, "width", "height");
    try size.close(context);
    const font = try window.widgets.openBinding(context, .src(@src()), "System Name Font");
    try window.bind.fontBoxes(context, ref, "font_name", "font_size", "font_weight");
    try font.close(context);
    try window.widgets.hintText(context, .src(@src()), "Names that don't fit show when you hover their system.");
    try window.widgets.hintText(context, .src(@src()), "The buttons, cards and tooltips use this window's font and colors.");
    try options.close(context);
    try section.close(context);
}

fn behavior(window: *Window, context: *ui.Frame, ref: MapRef, is_shown: bool) !void {
    const section = try window.widgets.openSection(context, "Behavior", "What the map follows, where its figures come from, and how intel shows.", &style.section);
    const options = try window.widgets.openGroup(context, .src(@src()), is_shown);
    try window.bind.toggle(context, ref, "follow_active", "Follow Active Client");
    try window.widgets.hintText(context, .src(@src()), "Opens a client's region when you switch to it, or when it jumps into another.");
    try window.bind.toggle(context, ref, "wheel_opens_new_eden", "Scroll Out to New Eden");
    try window.widgets.hintText(context, .src(@src()), "Scrolling out past the whole region, after a pause, opens the New Eden map. Off, only the map's title and the zoom-out button open it.");
    try window.bind.number(context, ref, "border_jumps", "Show Past Borders", .{ .unit = "jumps" });
    try window.widgets.hintText(context, .src(@src()), "Also shows the systems this many jumps into neighboring regions, beside the gates leading there and named for their region, with their intel and kills. 0 shows none.");
    try window.widgets.hintText(context, .src(@src()), "Shift+click a gate leading out of the map to show 5 jumps past that border alone, whatever this is set to. The map remembers it; Shift+click again to hide them.");
    try window.bind.toggle(context, ref, "show_character_names", "Show Character Names");
    try window.widgets.hintText(context, .src(@src()), "Tags each system with a client in it. More than one in a system shows as a count.");
    try window.bind.toggle(context, ref, "live_stats", "Live Stats");
    try window.widgets.hintText(context, .src(@src()), "Fetches kills, jumps and sovereignty from CCP while the panel shows. They cover the last hour; with an Eve Stars token, the span bar beside the metrics sums the last 24 hours or 7 days instead.");
    const live_stats = try window.widgets.openGroup(context, .src(@src()), ref.get("live_stats"));
    try window.bind.toggle(context, ref, "show_storms", "Show Storms");
    try window.widgets.hintText(context, .src(@src()), "Marks metaliminal storms and how far they spread. Positions come from EVE-Scout's player reports, so they can lag.");
    try window.bind.toggle(context, ref, "show_incursions", "Show Incursions");
    try window.widgets.hintText(context, .src(@src()), "Marks the systems each incursion infests and where it stages, as reported by CCP.");
    try window.bind.toggle(context, ref, "show_sov_timers", "Show Sov Timers");
    try window.widgets.hintText(context, .src(@src()), "Squares each system with a sovereignty campaign, with a countdown to its start, then the defender's score once it runs.");
    try window.bind.toggle(context, ref, "show_wormholes", "Show Thera and Turnur");
    try window.widgets.hintText(context, .src(@src()), "Marks each system with a wormhole to Thera or Turnur, from EVE-Scout's player reports. Hover the mark for its signatures.");
    try live_stats.close(context);
    try window.bind.toggle(context, ref, "show_kills", "Show zKillboard Kills");
    try window.widgets.hintText(context, .src(@src()), "Follows zKillboard's live feed while the map shows: each kill ripples out and leaves a fading mark, and the Intel card's zKillboard tab lists those on the map.");
    const kills = try window.widgets.openGroup(context, .src(@src()), ref.get("show_kills"));
    try window.bind.number(context, ref, "kill_lifetime_min", "Kill Lifetime", .{ .unit = "min" });
    try window.widgets.hintText(context, .src(@src()), "How long a kill stays on the map and in the list.");
    try kills.close(context);
    try window.bind.toggle(context, ref, "show_intel", "Mark Systems With Intel");
    try window.widgets.hintText(context, .src(@src()), "Highlights systems named in intel channels. Needs log monitoring and an intel rule.");
    const intel = try window.widgets.openGroup(context, .src(@src()), ref.get("show_intel"));
    const intel_settings = window.session.profile().child("intel");
    try window.bind.number(context, intel_settings, "shrink_sec", "Intel Shrink Time", .{ .unit = "s" });
    try window.widgets.hintText(context, .src(@src()), "New intel shows as a large circle, which shrinks over this time and then leaves the map.");
    try window.bind.toggle(context, intel_settings, "show_clear", "Mark Cleared Systems");
    try window.widgets.hintText(context, .src(@src()), "Gives a system's intel circle the Cleared Systems color when someone calls it clear or clr.");
    try intel.close(context);
    try options.close(context);
    try section.close(context);
}
