//! Dragging for the panels: the list view and the History and Intel panels move themselves by their header strip, while Windows moves the Map Panel by its title bar and we snap.
const win32 = @import("../platform/win32.zig");
const vk = @import("../platform/virtual_keys.zig");
const input_state = @import("../platform/input_state.zig");
const panel_window = @import("../platform/panel_window.zig");
const window_event = @import("../platform/window_event.zig");
const set = @import("../thumbnail/set.zig");
const snapping = @import("../drag/snapping.zig");
const log = @import("../log.zig");

const PanelWindow = panel_window.PanelWindow;
const Point = window_event.Point;
const ThumbnailSet = set.ThumbnailSet;
const slog = log.Scoped("drag");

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
            .anchor = .{ .x = bounds.left, .y = bounds.top },
            .width = bounds.right - bounds.left,
            .height = bounds.bottom - bounds.top,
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
        const snapped: snapping.SnapPosition = if (thumbnail_set) |active_set| snapping.applyPanelSnapping(active_set, .{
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

/// The Map Panel's drag, from the press on its title bar until Windows' move loop ends; main thread only.
pub const PanelDrag = struct {
    /// Where the left button went down on the drag handle, which Windows only starts moving once the cursor has left it.
    press_cursor: ?win32.POINT = null,
    /// Moves are measured from here, since WM_MOVING's rect already holds earlier snaps.
    anchor_cursor: win32.POINT = .{ .x = 0, .y = 0 },
    /// The window rect when the drag began.
    anchor_rect: win32.RECT = .{ .left = 0, .top = 0, .right = 0, .bottom = 0 },
    /// How far in from the window rect each side of the drawn frame sits; nonzero only for a normal window's invisible resize borders.
    frame_inset: win32.RECT = .{ .left = 0, .top = 0, .right = 0, .bottom = 0 },

    /// Measured from the press while the button is still down, so the panel keeps the cursor's grip, else from the cursor now, as a keyboard move is.
    fn begin(self: *PanelDrag, hwnd: win32.HWND) void {
        const press = self.press_cursor;
        self.press_cursor = null;
        if (!win32.toBool(win32.GetWindowRect(hwnd, &self.anchor_rect))) {
            slog.debug("Failed to read where a panel drag started, so it may jump", .{});
        }
        const held_press = if (win32.isKeyDown(vk.VK_LBUTTON)) press else null;
        if (held_press) |point| {
            self.anchor_cursor = point;
        } else if (!win32.toBool(win32.GetCursorPos(&self.anchor_cursor))) {
            slog.debug("Failed to read the cursor where a panel drag started, so it may jump", .{});
        }
        const visible = win32.visibleWindowRect(hwnd) orelse self.anchor_rect;
        self.frame_inset = .{
            .left = visible.left - self.anchor_rect.left,
            .top = visible.top - self.anchor_rect.top,
            .right = self.anchor_rect.right - visible.right,
            .bottom = self.anchor_rect.bottom - visible.bottom,
        };
    }

    /// Places it by the cursor's move since the drag began, not Windows' possibly already-snapped `rect`, then snaps the drawn frame.
    fn place(self: *const PanelDrag, thumbnail_set: ?*const ThumbnailSet, hwnd: win32.HWND, rect: *win32.RECT) void {
        const width = rect.right - rect.left;
        const height = rect.bottom - rect.top;

        var cursor: win32.POINT = undefined;
        if (!win32.toBool(win32.GetCursorPos(&cursor))) {
            slog.debug("Failed to get the cursor position while dragging a panel", .{});
            return;
        }
        const inset = self.frame_inset;
        const intended_x = self.anchor_rect.left + (cursor.x - self.anchor_cursor.x) + inset.left;
        const intended_y = self.anchor_rect.top + (cursor.y - self.anchor_cursor.y) + inset.top;
        const visible_width = width - inset.left - inset.right;
        const visible_height = height - inset.top - inset.bottom;

        const snapped: snapping.SnapPosition = if (thumbnail_set) |active_set| snapping.applyPanelSnapping(active_set, .{
            .x = intended_x,
            .y = intended_y,
            .width = visible_width,
            .height = visible_height,
            .window = .fromHwnd(hwnd),
        }) else .{ .x = intended_x, .y = intended_y };

        rect.left = snapped.x - inset.left;
        rect.top = snapped.y - inset.top;
        rect.right = rect.left + width;
        rect.bottom = rect.top + height;
    }
};

/// The Map Panel's title bar drag and snapping (none without `thumbnail_set`); null for the rest, WM_EXITSIZEMOVE included.
/// `panel_drag`: null before the window's owner is attached, when Windows moves it unsnapped.
pub fn handleMessage(panel_drag: ?*PanelDrag, thumbnail_set: ?*const ThumbnailSet, hwnd: win32.HWND, msg: win32.UINT, wParam: win32.WPARAM, lParam: win32.LPARAM) ?win32.LRESULT {
    switch (msg) {
        win32.WM_NCLBUTTONDOWN => {
            const dragging = panel_drag orelse return null;
            // Not handled: Windows still runs its move loop from it.
            if (wParam == @as(win32.WPARAM, @intCast(win32.HTCAPTION))) dragging.press_cursor = .{ .x = win32.lparamX(lParam), .y = win32.lparamY(lParam) };
            return null;
        },
        win32.WM_ENTERSIZEMOVE => {
            const dragging = panel_drag orelse return null;
            dragging.begin(hwnd);
            return 0;
        },
        win32.WM_MOVING => {
            const dragging = panel_drag orelse return null;
            dragging.place(thumbnail_set, hwnd, win32.lparamToPtr(win32.RECT, lParam));
            return win32.TRUE;
        },
        win32.WM_ERASEBKGND => return win32.TRUE,
        else => return null,
    }
}
