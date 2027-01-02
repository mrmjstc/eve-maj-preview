//! The configuration window's Map tab, its Routes page: Eve Stars, which plans routes and sets destinations, and the colours of routes and jump ranges; main thread only.
const ui = @import("ui");
const shell = @import("../../../platform/shell.zig");
const config = @import("../../../config.zig");
const evestars = @import("../../../map/evestars.zig");
const session = @import("../session.zig");
const style = @import("../style.zig");
const widgets = @import("../widgets.zig");
const preview_card = @import("preview_card.zig");
const scene = @import("map/scene.zig");
const window_mod = @import("../window.zig");
const log = @import("../../../log.zig");

const MapRef = session.Ref(config.MapPanel);
const Window = window_mod.Window;
const slog = log.Scoped("dialog_knots");

const EVE_STARS = "Eve Stars";
/// To where it's switched on and given its token.
pub const EVE_STARS_LINK: widgets.NoteLink = .{ .label = EVE_STARS, .place = .{ .page = .map_routes, .section = widgets.sectionKey(EVE_STARS) } };
const ZONE_FIELDS = [_][]const u8{ "route_avoid_zone1", "route_avoid_zone2", "route_avoid_zone3", "route_avoid_zone4", "route_avoid_zone5" };

pub fn show(window: *Window, context: *ui.Frame) !void {
    const map = window.session.profile().child("map_panel");
    var columns = try window.widgets.openColumns(context, .src(@src()));
    const preview: preview_card.PreviewCard = try .open(window, context, .{ .key_name = "map_routes", .height = scene.HEIGHT });
    try scene.show(window, context, &preview.scene, .{ .color = .route_color });
    try preview.close(context, map.get("show"));
    try jumpRange(window, context, map);
    try columns.next(context);
    try eveStars(window, context);
    try plannedRoutes(window, context, map);
    try columns.close(context);
    window.map_preview.settle(context);
}

fn jumpRange(window: *Window, context: *ui.Frame, map: MapRef) !void {
    const colors = map.child("colors");
    const card = try window.widgets.openCard(context, "Jump Range", .{});
    try window.map_preview.colorRow(window, context, colors, "jump_range_color", "In Range", "And the ring around the starting system.");
    try window.map_preview.colorRow(window, context, colors, "out_of_range_color", "Out of Range", "Systems the ship can't reach.");
    try window.widgets.cardNote(context, .str("knots.map.range.note"), "Right-click a system and pick Jump Range to choose a ship.", null);
    try card.close(context);
}

fn eveStars(window: *Window, context: *ui.Frame) !void {
    const global = window.session.global();
    const card = try window.widgets.openCard(context, EVE_STARS, .{ .scope = .all_profiles });
    window.widgets.describeRow("Plans routes and sets destinations through evestars.net.");
    try window.bind.toggle(context, global, "evestars_enabled", "Use Eve Stars");
    const group = try widgets.openGroup(context, .str("knots.map.eve_stars"), global.get("evestars_enabled"));
    window.widgets.describeRow("Make one under Pilot, then API. Kept on this PC for all profiles.");
    const row = try window.widgets.openStackedBinding(context, .str("knots.map.token"), "API Token");
    try window.bind.textBox(context, global, "evestars_token", "evestars_...");
    const is_clicked = try widgets.glyphButton(context, .str("knots.map.token.get"), .open_window, "Get a Token", &style.add_button, false);
    if (is_clicked) shell.openUrl(evestars.SITE_URL) catch |err| slog.warn("Failed to open '{s}' in the browser: {}", .{ evestars.SITE_URL, err });
    try row.close(context);
    try window.widgets.cardNote(context, .str("knots.map.token.note"), "Then right-click a system or intel report to set a destination.", null);
    try group.close(context);
    try card.close(context);
}

fn plannedRoutes(window: *Window, context: *ui.Frame, map: MapRef) !void {
    const colors = map.child("colors");
    const card = try window.widgets.openCard(context, "Planned Routes", .{});
    const group = try widgets.openGroup(context, .str("knots.map.routes"), window.session.global().get("evestars_enabled"));
    window.widgets.describeRow("Match the game's autopilot setting.");
    try window.bind.wrappingSegmented(context, map, "route_preference", "Route Preference", &.{ "Shorter", "Safer", "Less Secure" });
    window.widgets.describeRow("Match the game's Ansiblex setting.");
    try window.bind.toggle(context, map, "route_ansiblex", "Use Ansiblex Gates");
    const zones = try widgets.openGroup(context, .str("knots.map.zones"), map.get("route_ansiblex"));
    window.widgets.describeRow("Each is 5 ly further from the capital.");
    try window.bind.toggleSegments(context, map, &ZONE_FIELDS, "Avoid Zones", &.{ "1", "2", "3", "4", "5" });
    try zones.close(context);
    window.widgets.describeRow("Ignores the game's autopilot setting, but is slower to send.");
    try window.bind.toggle(context, map, "route_every_waypoint", "Every System as Waypoint");
    try window.map_preview.colorRow(window, context, colors, "route_color", "Route Color", "The line under the gates of a route.");
    try window.map_preview.colorRow(window, context, colors, "avoided_color", "Avoided Systems", "Marked with a cross. Right-click a system to avoid it.");
    try group.close(context);
    try card.close(context);
}
