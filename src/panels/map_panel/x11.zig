//! The Map Panel's window on X11, whose input arrives through the panels' shared window class.
const panel_window = @import("../../platform/panel_window.zig");
const window_event = @import("../../platform/window_event.zig");
const map_panel_mod = @import("../map_panel.zig");

const MapPanel = map_panel_mod.MapPanel;
const WindowEvent = window_event.WindowEvent;

/// X11 has no move loop: the panel drags itself, through MapPanel.title_drag.
pub const PanelDrag = struct {};

pub const Class = panel_window.PanelClass(MapPanel, map_panel_mod.WINDOW_CLASS_NAME, handleOwnEvent);

fn handleOwnEvent(map_panel: *MapPanel, event: WindowEvent) bool {
    const window = if (map_panel.window) |*open| open else return false;
    return map_panel.handle(window, event);
}
