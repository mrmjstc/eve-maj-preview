//! The configuration window's Mouse tab: what clicking and hovering over a thumbnail does, and the marks Shift+Click and Ctrl+Click leave; main thread only.
const ui = @import("ui");
const position_pad = @import("../position_pad.zig");
const mark_picker = @import("mouse/mark_picker.zig");
const zoom_picture = @import("mouse/zoom_picture.zig");
const widgets = @import("../widgets.zig");
const window_mod = @import("../window.zig");

const Window = window_mod.Window;

pub fn show(window: *Window, context: *ui.Frame) !void {
    var columns = try window.widgets.openColumns(context, .str("knots.mouse.columns"));
    try clicks(window, context);
    if (window.session.showsThumbnails()) try hoverZoom(window, context);
    try columns.next(context);
    try exclusion(window, context);
    try checkMarks(window, context);
    try columns.close(context);
}

fn clicks(window: *Window, context: *ui.Frame) !void {
    const interaction = window.session.profile().child("interaction");
    const card = try window.widgets.openCard(context, "Clicks", .{});
    window.widgets.describeRow("Clicks go through thumbnails and the Client List to what's behind.");
    try window.bind.toggle(context, interaction, "click_through", "Click Through");
    const group = try widgets.openGroup(context, .str("knots.mouse.clicks"), !interaction.get("click_through"));
    window.widgets.describeRow("Mouse Up waits until you let go, so sliding off first cancels the click.");
    try window.bind.segmented(context, interaction, "click_trigger", "Click Trigger", &.{ "Mouse Down", "Mouse Up" });
    window.widgets.describeRow("The pointer over thumbnails and the Client List.");
    try window.bind.choice(context, interaction, "hover_cursor", "Hover Cursor");
    try group.close(context);
    try card.close(context);
}

fn hoverZoom(window: *Window, context: *ui.Frame) !void {
    const interaction = window.session.profile().child("interaction");
    const card = try window.widgets.openCard(context, "Zoom", .{});
    // A thumbnail that clicks go through doesn't see the mouse either.
    const reacting = try widgets.openGroup(context, .str("knots.mouse.zoom"), !interaction.get("click_through"));
    window.widgets.describeRow("A bigger copy of the thumbnail under the mouse.");
    try window.bind.toggle(context, interaction, "hover_zoom_enabled", "Zoom on Hover");
    try zoom_picture.show(window, context);
    const zooming = try widgets.openGroup(context, .str("knots.mouse.zoom.look"), interaction.get("hover_zoom_enabled"));
    window.widgets.describeRow("Shrinks to fit if it would go off the monitor.");
    try window.bind.slider(context, interaction, "hover_zoom_percent", "Zoom Size", .{ .step = 10, .display = .percent });
    window.widgets.describeRow("The part of the thumbnail that stays put as it grows.");
    const row = try window.widgets.openBinding(context, .str("knots.mouse.zoom.anchor"), "Zoom Anchor");
    if (try position_pad.show(&window.widgets, context, .str("knots.mouse.zoom.anchor.pad"), interaction.get("hover_zoom_anchor"))) |picked| interaction.set("hover_zoom_anchor", picked);
    try row.close(context);
    try zooming.close(context);
    try reacting.close(context);
    try card.close(context);
}

fn exclusion(window: *Window, context: *ui.Frame) !void {
    const settings = window.session.profile().child("exclusion");
    const card = try window.widgets.openCard(context, "Character Exclusion", .{});
    window.widgets.describeRow("Shift+click a thumbnail to skip its character when cycling.");
    try window.bind.toggle(context, settings, "enable_shift_click_exclude", "Shift+Click to Exclude");
    // Not grayed while Shift+Click is off, since a hotkey excludes characters too.
    window.widgets.describeRow("Minimizes them straight away, without the delay.");
    try window.bind.toggle(context, settings, "auto_minimize_excluded", "Auto-Minimize Excluded Characters");
    window.widgets.describeRow("So does closing its client.");
    try window.bind.toggle(context, settings, "logout_clears_exclusion", "Logging Out Clears Exclusion");
    if (window.session.showsThumbnails()) try mark_picker.rows(window, context, .exclusion, "exclusion_overlay_style", "exclusion_overlay_color", "Drawn over an excluded thumbnail.");
    try card.close(context);
}

fn checkMarks(window: *Window, context: *ui.Frame) !void {
    const settings = window.session.profile().child("check_mark");
    const card = try window.widgets.openCard(context, "Check Marks", .{});
    window.widgets.describeRow("Ctrl+click a thumbnail to mark its character, for anything you like.");
    try window.bind.toggle(context, settings, "enable_ctrl_click_check", "Ctrl+Click to Check");
    const group = try widgets.openGroup(context, .str("knots.mouse.check_marks"), settings.get("enable_ctrl_click_check"));
    window.widgets.describeRow("So does closing its client.");
    try window.bind.toggle(context, settings, "logout_clears_check_mark", "Logging Out Clears Check Mark");
    if (window.session.showsThumbnails()) try mark_picker.rows(window, context, .check, "check_mark_overlay_style", "check_mark_overlay_color", "Drawn over a checked thumbnail.");
    try group.close(context);
    try card.close(context);
}
