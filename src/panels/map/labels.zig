//! Measures the names on the map and places them clear of its systems, gates, cards and each other.
const geometry = @import("../../util/geometry.zig");
const fonts_mod = @import("fonts.zig");
const look = @import("look.zig");
const state = @import("state.zig");
const text = @import("text.zig");
const panel_chrome = @import("../panel_chrome.zig");
const campaigns_mod = @import("../../map/campaigns.zig");
const layout = @import("../../map/layout.zig");
const security = @import("../../map/security.zig");
const universe = @import("../../map/universe.zig");

const Campaigns = campaigns_mod.Campaigns;
const LabelWidths = state.LabelWidths;
const Layout = layout.Layout;
const MapFonts = fonts_mod.MapFonts;
const Rect = geometry.Rect;
const Writer = panel_chrome.Writer;

/// Whether each of `map_layout`'s nodes has a sov timer among `campaigns`, whose text goes on a line under the name; `buffer` holds what's returned.
pub fn timedNodes(map_layout: *const Layout, campaigns: ?*const Campaigns, buffer: *[layout.MAX_NODES]bool) []const bool {
    const has_timer = buffer[0..map_layout.node_count];
    @memset(has_timer, false);
    const shown = campaigns orelse return has_timer;
    for (map_layout.nodes[0..has_timer.len], has_timer) |node, *is_timed| is_timed.* = shown.soonestIn(node.system) != null;
    return has_timer;
}

/// After `map_layout` is built, with `writer` holding the label font.
pub fn measure(widths: *LabelWidths, map_layout: *const Layout, writer: *Writer) void {
    for (map_layout.nodes[0..map_layout.node_count], 0..) |node, index| {
        widths.names[index] = writer.width(universe.systemName(node.system));
        var buffer: [security.SECURITY_TEXT_MAX]u8 = undefined;
        widths.securities[index] = writer.width(security.securityText(&buffer, universe.systemInfo(node.system).security_tenths));
    }
    for (map_layout.exits[0..map_layout.exit_count], widths.exits[0..map_layout.exit_count]) |exit, *width| {
        width.* = writer.width(text.exitLabel(exit).slice());
    }
    widths.timer = 0;
    for (text.TIMER_TEXT_SAMPLES) |sample| widths.timer = @max(widths.timer, writer.width(sample));
}

/// Places every name in `body`, clear of `covered`; `widths` are measure's and `has_timer` is timedNodes'.
pub fn place(map_layout: *Layout, widths: *const LabelWidths, writer: *Writer, body: Rect, fonts: MapFonts, covered: []const Rect, has_timer: []const bool) void {
    const zoom = map_layout.view.zoom;
    writer.select(fonts.label_font);
    var node_widths: [layout.MAX_NODES]i32 = undefined;
    for (node_widths[0..has_timer.len], has_timer, 0..) |*width, is_timed, index| width.* = nodeWidth(widths, zoom, index, is_timed);
    var node_shapes: [layout.MAX_NODES]layout.LabelShape = @splat(.{});
    const timer_shape: layout.LabelShape = .{ .line_count = 2, .clearance = look.timerLabelClearance(zoom) };
    for (node_shapes[0..has_timer.len], has_timer) |*shape, is_timed| {
        if (is_timed) shape.* = timer_shape;
    }
    var portal_widths: [layout.MAX_PORTALS]i32 = undefined;
    for (map_layout.portals[0..map_layout.portal_count], portal_widths[0..map_layout.portal_count]) |portal, *width| width.* = writer.width(text.portalLabel(portal.target));
    var ring_widths: [layout.MAX_RINGS]i32 = undefined;
    const rings = map_layout.rings[0..map_layout.ring_count];
    for (rings, ring_widths[0..rings.len]) |ring, *width| width.* = writer.width(text.ringLabel(ring).slice());
    writer.select(fonts.title_font);
    var jump_row_widths: [layout.MAX_JUMP_ROWS]i32 = undefined;
    const jump_rows = map_layout.jump_rows[0..map_layout.jump_row_count];
    for (jump_rows, jump_row_widths[0..jump_rows.len]) |row, *width| width.* = writer.width(text.jumpRowLabel(row).slice());
    const sizes: layout.LabelSizes = .{
        .nodes = &node_widths,
        .node_shapes = node_shapes[0..has_timer.len],
        .exits = &widths.exits,
        .portals = &portal_widths,
        .rings = &ring_widths,
        .jump_rows = &jump_row_widths,
        .jump_row_height = fonts.title_height,
    };
    map_layout.placeLabels(body, covered, sizes, fonts.label_height, look.labelClearance(zoom));

    var region_widths: [layout.MAX_GROUPS]i32 = undefined;
    const groups = map_layout.groupRegions();
    for (groups, region_widths[0..groups.len]) |region, *width| width.* = writer.width(universe.regionName(region));
    map_layout.placeRegionLabels(body, covered, &region_widths, fonts.title_height);
}

/// A name's width with its security once `zoom` shows it; a sov timer goes on the line below.
fn nodeWidth(widths: *const LabelWidths, zoom: f32, node_index: usize, has_timer: bool) i32 {
    var width = widths.names[node_index];
    if (look.showsSecurityLabel(zoom)) width += look.LABEL_SUFFIX_GAP + widths.securities[node_index];
    return if (has_timer) @max(width, widths.timer) else width;
}
