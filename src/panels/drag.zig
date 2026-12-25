//! Dragging a panel by its handle, which the panel runs itself, snapped as it goes.
const input_state = @import("../platform/input_state.zig");
const panel_window = @import("../platform/panel_window.zig");
const geometry = @import("../util/geometry.zig");
const set = @import("../thumbnail/set.zig");
const snapping = @import("../drag/snapping.zig");
const log = @import("../log.zig");

const PanelWindow = panel_window.PanelWindow;
const Point = geometry.Point;
const ThumbnailSet = set.ThumbnailSet;
const slog = log.Scoped("panels_drag");

/// A drag a panel runs itself, from the press on its handle until the release; main thread only.
pub const PointerDrag = struct {
    /// On the screen, at the press.
    anchor_cursor: Point,
    /// The panel's top-left at the press.
    anchor: Point,
    width: i32,
    height: i32,
    has_moved: bool = false,

    /// Null if the panel's position or the cursor couldn't be read.
    pub fn begin(panel: *const PanelWindow) ?PointerDrag {
        const bounds = panel.bounds() orelse return null;
        const cursor = input_state.cursorPosition() orelse {
            slog.debug("Failed to read the cursor to start dragging a panel", .{});
            return null;
        };
        return .{
            .anchor_cursor = cursor,
            .anchor = bounds.topLeft(),
            .width = bounds.width(),
            .height = bounds.height(),
        };
    }

    /// Snapped unless `thumbnail_set` is null; the cursor is read now, as an event's point lags behind the moving window.
    pub fn follow(self: *PointerDrag, thumbnail_set: ?*const ThumbnailSet, panel: *PanelWindow) void {
        const cursor = input_state.cursorPosition() orelse {
            slog.debug("Failed to get the cursor position while dragging a panel", .{});
            return;
        };
        const intended_x = self.anchor.x + (cursor.x - self.anchor_cursor.x);
        const intended_y = self.anchor.y + (cursor.y - self.anchor_cursor.y);
        const snapped: geometry.Point = if (thumbnail_set) |active_set| snapping.applyPanelSnapping(active_set, .{
            .x = intended_x,
            .y = intended_y,
            .width = self.width,
            .height = self.height,
            .window = panel.ownWindow(),
        }) else .{ .x = intended_x, .y = intended_y };
        if (snapped.x == self.anchor.x and snapped.y == self.anchor.y and !self.has_moved) return;
        self.has_moved = true;
        panel.dragTo(snapped.x, snapped.y);
    }
};
