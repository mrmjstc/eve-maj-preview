//! The configuration window's Map tab, its Panel page: how regions are placed and opened, and the panel's window; main thread only.
const std = @import("std");
const ui = @import("ui");
const config = @import("../../../config.zig");
const session = @import("../session.zig");
const panel_settings = @import("panel_settings.zig");
const preview_card = @import("preview_card.zig");
const scene = @import("map/scene.zig");
const window_mod = @import("../window.zig");

const MapRef = session.Ref(config.MapPanel);
const Window = window_mod.Window;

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
            .apart => "Regions are kept well apart.",
            .compact => "Regions fit closely, so they're larger.",
            .spread_out => "Evenly spaced, so names fit.",
        };
    }
};

pub fn show(window: *Window, context: *ui.Frame) !void {
    const map = window.session.profile().child("map_panel");
    var columns = try window.widgets.openColumns(context, .src(@src()));
    const preview: preview_card.PreviewCard = try .open(window, context, .{ .key_name = "map", .height = scene.HEIGHT, .has_theme = true });
    try scene.show(window, context, &preview.scene, null);
    try preview.close(context, map.get("show"));
    try layout(window, context, map);
    try navigation(window, context, map);
    try columns.next(context);
    const panel_window = try window.widgets.openNamedCard(context, "Window:map", "Window", .{});
    try panel_settings.windowRows(window, context, map, .map);
    try panel_window.close(context);
    try columns.close(context);
    window.map_preview.settle(context);
}

fn layout(window: *Window, context: *ui.Frame, map: MapRef) !void {
    const card = try window.widgets.openNamedCard(context, "Layout:map", "Layout", .{});
    const current: RegionLayout = .current(map);
    window.widgets.describeRow(current.hint());
    const row = try window.widgets.openWrappingBinding(context, .str("knots.map.region_layout"), "Region Layout");
    const picked = try window.widgets.segmented(context, .str("knots.map.region_layout.ways"), &.{ "Apart", "Compact", "Spread Out" }, @backingInt(current));
    if (picked) |index| std.enums.values(RegionLayout)[index].save(map);
    try row.close(context);
    window.widgets.describeRow("How far into the next regions the map shows.");
    try window.bind.number(context, map, "border_jumps", "Neighboring Systems", .{ .unit = "jumps", .singular_unit = "jump" });
    window.map_preview.lightRow(window, .neighboring_systems);
    try panel_settings.fontRow(window, context, map, "For system names. Hover a system to see one that doesn't fit.");
    window.map_preview.lightRow(window, .system_names);
    try window.widgets.cardNote(context, .str("knots.map.border.note"), "Shift+click a gate leading off the map to toggle 5 jumps past it.", null);
    try card.close(context);
}

fn navigation(window: *Window, context: *ui.Frame, map: MapRef) !void {
    const card = try window.widgets.openCard(context, "Navigation", .{});
    window.widgets.describeRow("Opens a client's region when you switch to it or it jumps.");
    try window.bind.toggle(context, map, "follow_active", "Follow Active Client");
    window.widgets.describeRow("Scroll out past the region to open the New Eden map.");
    try window.bind.toggle(context, map, "wheel_opens_new_eden", "Scroll Out to New Eden");
    try window.widgets.cardNote(context, .str("knots.map.regions.note"), "Pick regions with the Regions button, or click a gate to one.", null);
    try card.close(context);
}
