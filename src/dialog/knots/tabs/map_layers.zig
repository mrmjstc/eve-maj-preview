//! The configuration window's Map tab, its Layers page: what the map draws over its systems, each in a row with its colours and switch; main thread only.
const ui = @import("ui");
const config = @import("../../../config.zig");
const highlight = @import("../../../panels/map/highlight.zig");
const look = @import("../../../panels/map/look.zig");
const map_text = @import("../../../panels/map/text.zig");
const session = @import("../session.zig");
const widgets = @import("../widgets.zig");
const chatlog = @import("chatlog.zig");
const map_routes = @import("map_routes.zig");
const preview_card = @import("preview_card.zig");
const scene = @import("map/scene.zig");
const lang = @import("../../../lang/lang.zig");
const window_mod = @import("../window.zig");

const MapRef = session.Ref(config.MapPanel);
const Window = window_mod.Window;

/// One of a layer's colours, by its field in config.MapColors and what its swatch is called, in English.
const Swatch = struct { field: []const u8, label: []const u8 = "Color" };

const LayerOptions = struct {
    swatches: []const Swatch = &.{},
    /// A number before the swatches, by its field in config.MapPanel; in minutes.
    minutes_field: ?[]const u8 = null,
};

pub fn show(window: *Window, context: *ui.Frame) !void {
    const map = window.session.profile().child("map_panel");
    var columns = try window.widgets.openColumns(context, .src(@src()));
    const preview: preview_card.PreviewCard = try .open(window, context, .{ .key_name = "map_layers", .height = scene.HEIGHT, .hint = "Hover a layer to light it up here." });
    try scene.show(window, context, &preview.scene, null);
    try preview.close(context, map.get("show"));
    try otherLayers(window, context, map);
    try columns.next(context);
    try liveData(window, context, map);
    try columns.close(context);
    window.map_preview.settle(context);
}

/// Everything fetched from CCP and EVE-Scout, under the switch that fetches it.
fn liveData(window: *Window, context: *ui.Frame, map: MapRef) !void {
    const card = try window.widgets.openCard(context, "Live Data", .{});
    window.widgets.describeRow("Kills, jumps, sov and events, while the map shows.");
    try window.bind.toggle(context, map, "live_stats", "Fetch Live Data");
    window.map_preview.lightRow(window, .live_data);
    const fetched = try widgets.openGroup(context, .str("knots.map.fetched"), map.get("live_stats"));
    window.widgets.describeRow("Electric, exotic, gamma and plasma, as reported.");
    try layerRow(window, context, map, .storms, .{ .swatches = &.{
        .{ .field = "electric_storm_color", .label = "Electric Storms" },
        .{ .field = "exotic_storm_color", .label = "Exotic Storms" },
        .{ .field = "gamma_storm_color", .label = "Gamma Storms" },
        .{ .field = "plasma_storm_color", .label = "Plasma Storms" },
    } });
    window.widgets.describeRow("Each one's systems, and where it stages.");
    try layerRow(window, context, map, .incursions, .{ .swatches = &.{.{ .field = "incursion_color" }} });
    window.widgets.describeRow("A countdown on contested systems, then the score.");
    try layerRow(window, context, map, .sov_timers, .{ .swatches = &.{.{ .field = "sov_timer_color" }} });
    window.widgets.describeRow("Their wormholes. Hover for signatures.");
    try layerRow(window, context, map, .wormholes, .{ .swatches = &.{.{ .field = "wormhole_color" }} });
    try fetched.close(context);
    try window.widgets.cardNote(context, .str("knots.map.live_data.span"), "Covers the last hour. An Eve Stars token adds 24h and 7d.", map_routes.EVE_STARS_LINK);
    try card.close(context);
}

fn otherLayers(window: *Window, context: *ui.Frame, map: MapRef) !void {
    const card = try window.widgets.openCard(context, "Other Layers", .{});
    window.widgets.describeRow("Each ripples out and leaves a mark, kept this long.");
    try layerRow(window, context, map, .kills, .{ .swatches = &.{.{ .field = "kill_color" }}, .minutes_field = "kill_lifetime_min" });
    if (window.session.global().target.chatlog.enabled) {
        window.widgets.describeRowWithLink("Systems named in your channels.", .toPage(.intel));
    } else {
        window.widgets.describeRowWithLink("Needs Log Monitoring.", .{ .label = "Log Monitoring", .place = chatlog.PLACE });
    }
    try layerRow(window, context, map, .intel, .{});
    try ansiblexGates(window, context, map);
    window.widgets.describeRow("A line between regions shown together.");
    try layerRow(window, context, map, .region_dividers, .{ .swatches = &.{.{ .field = "region_divider_color" }} });
    try card.close(context);
}

/// What it still needs comes before what it is.
fn ansiblexGates(window: *Window, context: *ui.Frame, map: MapRef) !void {
    const global = window.session.global().target;
    if (!global.evestars_enabled) {
        window.widgets.describeRowWithLink("Needs Eve Stars, which is off.", map_routes.EVE_STARS_LINK);
    } else if (global.evestars_token.len == 0) {
        window.widgets.describeRowWithLink("Needs an Eve Stars token, which can be read-only.", map_routes.EVE_STARS_LINK);
    } else {
        window.widgets.describeRow("Gates your Eve Stars characters can use.");
    }
    try layerRow(window, context, map, .ansiblex, .{ .swatches = &.{.{ .field = "ansiblex_color" }} });
}

/// The layer's colours, then its switch, lighting it on the preview.
fn layerRow(window: *Window, context: *ui.Frame, map: MapRef, comptime layer: look.Layer, comptime options: LayerOptions) !void {
    const show_field = "show_" ++ @tagName(layer);
    const colors = map.child("colors");
    // As the map's own Layers menu has them.
    const row = try window.widgets.openBinding(context, .str("knots.map.layer:" ++ @tagName(layer)), comptime map_text.layerLabel(layer));
    const is_available = layer != .ansiblex or window.session.global().get("evestars_enabled");
    const controls = try widgets.openInlineGroup(context, .str("knots.map.layer.controls:" ++ @tagName(layer)), is_available);
    if (options.minutes_field) |field| {
        window.widgets.useRowPart(lang.text("Keep Kills For"));
        try window.bind.unitNumberBox(context, map, field, "min", .{});
    }
    inline for (options.swatches) |swatch| {
        window.widgets.useRowPart(lang.text(swatch.label));
        try window.bind.rgbBox(context, colors, swatch.field);
    }
    window.widgets.useRowPart(null);
    try window.bind.switchBox(context, map, show_field);
    try controls.close(context);
    try row.close(context);
    if (row.is_clicked and is_available) map.set(show_field, !map.get(show_field));
    window.map_preview.lightRow(window, .{ .layer = layer });
    inline for (options.swatches) |swatch| window.map_preview.lightPicker(context, colors, swatch.field, .{ .color = @field(highlight.Color, swatch.field) });
}
