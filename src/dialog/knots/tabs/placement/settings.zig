//! The Placement tab's settings for thumbnails placed by hand, and for how panels snap; main thread only.
const ui = @import("ui");
const config = @import("../../../../config.zig");
const session = @import("../../session.zig");
const widgets = @import("../../widgets.zig");
const window_mod = @import("../../window.zig");

const InteractionRef = session.Ref(config.Interaction);
const Window = window_mod.Window;

pub fn dragging(window: *Window, context: *ui.Frame) !void {
    const profile = window.session.profile();
    const interaction = profile.child("interaction");
    const group = try widgets.openGroup(context, .str("knots.placement.dragging"), !interaction.get("click_through"));
    window.widgets.describeRow("Right-drag moves one thumbnail, Ctrl+right-drag moves them all.");
    try window.bind.toggle(context, interaction, "enable_dragging", "Enable Dragging");
    try group.close(context);
    window.widgets.describeRow("When off, thumbnails always start at the Start Position.");
    try window.bind.toggle(context, profile.child("display"), "honor_saved_positions", "Restore Saved Positions");
    try window.widgets.cardNote(context, .str("knots.placement.dragging.note"), "Thumbnails can't be dragged while Click Through is on.", .toPage(.mouse));
}

pub fn snapping(window: *Window, context: *ui.Frame) !void {
    const profile = window.session.profile();
    const can_drag = canDrag(profile.child("interaction"));
    if (!can_drag) try window.widgets.note(context, .str("knots.placement.snapping.off"), "Thumbnails can't be dragged now, so nothing snaps.");
    const ref = profile.child("snapping");
    const rows = try widgets.openGroup(context, .str("knots.placement.snapping"), can_drag);
    window.widgets.describeRow("Turns all the snapping below on or off.");
    try window.bind.toggle(context, ref, "enabled", "Snap While Dragging");
    const group = try widgets.openGroup(context, .str("knots.placement.snapping.to"), ref.get("enabled"));
    window.widgets.describeRow("Thumbnails stick to the edges of your monitors.");
    try window.bind.toggle(context, ref, "screen_edges", "Screen Edges");
    window.widgets.describeRow("Thumbnails stick to each other's edges.");
    try window.bind.toggle(context, ref, "thumbnail_edges", "Thumbnail Edges");
    window.widgets.describeRow("Thumbnails stick to the client list and the other panels.");
    try window.bind.toggle(context, ref, "panel_edges", "Panel Edges");
    window.widgets.describeRow("Includes characters that aren't logged in.");
    try window.bind.toggle(context, ref, "ghost_positions", "Other Characters' Saved Positions");
    window.widgets.describeRow("How close a thumbnail gets before it snaps into place.");
    try window.bind.number(context, ref, "threshold", "Snap Distance", .{ .unit = "px" });
    try group.close(context);
    window.widgets.describeRow("Shows where your other characters' thumbnails go.");
    try window.bind.toggle(context, ref, "show_ghost_position_borders", "Outline Saved Positions While Dragging");
    try rows.close(context);
}

pub fn newThumbnails(window: *Window, context: *ui.Frame) !void {
    const display = window.session.profile().child("display");
    window.widgets.describeRow("Characters with no saved position line up from here, left to right.");
    const start = try window.widgets.openWrappingBinding(context, .str("knots.placement.start"), "Start Position");
    window.widgets.useRowPart("X");
    try window.bind.unitNumberBox(context, display, "start_x", "x", .{});
    window.widgets.useRowPart("Y");
    try window.bind.unitNumberBox(context, display, "start_y", "y", .{});
    window.widgets.useRowPart(null);
    try start.close(context);
    window.widgets.describeRow("The gap between thumbnails lined up from the Start Position.");
    try window.bind.number(context, display, "new_thumbnail_spacing", "Spacing", .{ .unit = "px" });
}

pub fn panelSnapping(window: *Window, context: *ui.Frame) !void {
    const ref = window.session.profile().child("panel_snapping");
    window.widgets.describeRow("Turns all the snapping below on or off.");
    try window.bind.toggle(context, ref, "enabled", "Snap While Dragging");
    const group = try widgets.openGroup(context, .str("knots.placement.panels.to"), ref.get("enabled"));
    window.widgets.describeRow("Panels stick to the edges of your monitors.");
    try window.bind.toggle(context, ref, "screen_edges", "Screen Edges");
    window.widgets.describeRow("Panels stick to each other's edges.");
    try window.bind.toggle(context, ref, "panel_edges", "Other Panels");
    if (window.session.showsThumbnails()) {
        window.widgets.describeRow("Panels stick to thumbnails' edges.");
        try window.bind.toggle(context, ref, "thumbnail_edges", "Thumbnail Edges");
    }
    window.widgets.describeRow("How close a panel gets before it snaps into place.");
    try window.bind.number(context, ref, "threshold", "Snap Distance", .{ .unit = "px" });
    try group.close(context);
}

fn canDrag(interaction: InteractionRef) bool {
    return interaction.get("enable_dragging") and !interaction.get("click_through");
}
