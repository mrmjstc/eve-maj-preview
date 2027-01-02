//! The made-up map in the Preview card of each of the Map tab's pages; main thread only.
const ui = @import("ui");
const highlight = @import("../../../../panels/map/highlight.zig");
const preview_scene = @import("../preview_scene.zig");
const window_mod = @import("../../window.zig");

const Window = window_mod.Window;

/// Leaves the page's settings in sight under it.
pub const HEIGHT: f32 = 246;
/// Small enough that the map's own buttons don't cover its names.
const SCALE: f32 = 0.8;

/// `staged`: what the page needs the map to have something of to show, e.g. a route.
pub fn show(window: *Window, context: *ui.Frame, scene: *const preview_scene.Scene, staged: ?highlight.Focus) !void {
    // The search draws every page in one frame, out of sight, and the pages share one picture.
    if (window.search.isCapturing()) return;
    // Shallow: only one of its switches changes, as the map hides Ansiblex gates while Eve Stars is off.
    var shown = window.session.profile().target.*;
    if (!window.session.global().get("evestars_enabled")) shown.map_panel.show_ansiblex = false;
    try window.map_preview.show(window, context, scene, .{ .config = &shown, .staged = staged, .scale = SCALE });
}
