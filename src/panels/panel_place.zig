//! Keeps a panel on a connected monitor: one whose place is off every monitor is shown on the nearest, until that place is on one again.
const panel_window = @import("../platform/panel_window.zig");
const geometry = @import("../util/geometry.zig");
const placement = @import("../layout/placement.zig");
const log = @import("../log.zig");

const PanelWindow = panel_window.PanelWindow;
const Point = geometry.Point;
const slog = log.Scoped("panel_place");

/// Returns at once for a checked panel at its own place; one shown elsewhere is checked on every call, as the client list resizes with its rows.
pub fn keepOnScreen(panel: *PanelWindow, screens: []const geometry.Rect) void {
    const is_unchecked = panel.is_place_unchecked;
    if (!is_unchecked and panel.shown_at == null) return;
    // The OS brings these back itself, so the check waits until the panel is a normal window again.
    if (panel.isMaximized() or panel.windowId().isMinimized()) return;
    const bounds = panel.bounds() orelse return;

    const home = panel.home;
    const home_rect: geometry.Rect = .fromSized(.{ .left = home.x, .top = home.y, .width = bounds.width(), .height = bounds.height() });
    const pulled = placement.pulledOnScreen(home_rect, screens);
    const place: Point = if (pulled) |position| .{ .x = position.x, .y = position.y } else home;
    panel.is_place_unchecked = false;

    const current = panel.shown_at orelse home;
    const is_same = place.x == current.x and place.y == current.y;
    // An unchecked one is moved even so, as the OS may have moved it when a monitor went.
    if (is_same and !is_unchecked) return;
    if (!is_same) slog.info("Showing a panel placed at ({}, {}) at ({}, {}), to fit the monitors", .{ home.x, home.y, place.x, place.y });
    panel.showAt(place);
}
