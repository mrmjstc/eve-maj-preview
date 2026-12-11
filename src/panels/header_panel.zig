//! The window class and procedure shared by the panels dragged by their header strip: the client list and the History and Intel panels.
const win32 = @import("../platform/win32.zig");
const clock = @import("../platform/clock.zig");
const input_state = @import("../platform/input_state.zig");
const gdi_overlay = @import("../platform/gdi_overlay.zig");
const panel_window = @import("../platform/panel_window.zig");
const window_event = @import("../platform/window_event.zig");
const drag = @import("drag.zig");
const panel_header = @import("panel_header.zig");
const log = @import("../log.zig");

const PanelWindow = panel_window.PanelWindow;
const Point = window_event.Point;
const WindowEvent = window_event.WindowEvent;
const slog = log.Scoped("header_panel");

/// How far apart a double click's two presses may land.
const DOUBLE_CLICK_SLOP_PX = 4;

const Press = struct { ms: u64, point: Point };

/// What a panel's header keeps between messages; main thread only.
pub const HeaderInput = struct {
    hovered: ?panel_header.Hit = null,
    /// Set while a pointer_leave is armed, so it's armed once per visit.
    is_tracking_leave: bool = false,
    /// Set from a press on the header until its release.
    dragging: ?drag.PointerDrag = null,
    /// The last press on the header's drag area, for spotting a double click.
    last_press: ?Press = null,

    /// Returns whether the hovered part changed.
    fn hover(self: *HeaderInput, panel: *const PanelWindow, hit: ?panel_header.Hit) bool {
        if (!self.is_tracking_leave) {
            self.is_tracking_leave = panel.trackPointerLeave();
            if (!self.is_tracking_leave) slog.debug("Failed to track the cursor leaving a panel, so a lit header button may stay lit", .{});
        }
        if (panel_header.sameHit(self.hovered, hit)) return false;
        self.hovered = hit;
        return true;
    }

    /// Records a press on the drag area; whether it completes a double click with the last one.
    fn isDoubleClick(self: *HeaderInput, point: Point) bool {
        const now_ms = clock.Ticks.now().ms;
        const previous = self.last_press;
        self.last_press = .{ .ms = now_ms, .point = point };
        const last = previous orelse return false;
        if (now_ms -| last.ms > input_state.doubleClickMs()) return false;
        if (@abs(point.x - last.point.x) > DOUBLE_CLICK_SLOP_PX or @abs(point.y - last.point.y) > DOUBLE_CLICK_SLOP_PX) return false;
        // Cleared, so a third press starts a new double click rather than completing another.
        self.last_press = null;
        return true;
    }

    /// Whether a drag ended that moved the panel, which is then to be saved.
    fn endDrag(self: *HeaderInput) bool {
        const ended = self.dragging orelse return false;
        self.dragging = null;
        return ended.has_moved;
    }

    /// Returns whether a part was lit.
    fn leave(self: *HeaderInput) bool {
        self.is_tracking_leave = false;
        const was_lit = self.hovered != null;
        self.hovered = null;
        return was_lit;
    }
};

/// `Window` is attached as its PanelWindow's owner once stored.
/// `Window` fields: `panel: PanelWindow`, `host: panel_host.Host` and `header_input: HeaderInput`.
/// `Window` methods: `headerLayout`, `toggleCollapsed`, `runHeaderAction(action)`, `redraw`, `saveWindowPosition` and `isPositionLocked`.
/// `Window` input: `handleEvent(event)`, given what the header leaves, returning false for an event left to the OS.
pub fn HeaderPanel(comptime Window: type, comptime class_name: [*:0]const u8) type {
    return struct {
        pub const register = gdi_overlay.WindowClass(class_name, windowProc).register;

        fn windowProc(hwnd: win32.HWND, msg: win32.UINT, wParam: win32.WPARAM, lParam: win32.LPARAM) callconv(.c) win32.LRESULT {
            // The panel paints its whole layered window, so there's no background to erase.
            if (msg == win32.WM_ERASEBKGND) return win32.TRUE;
            const open = panel_window.ownerOf(Window, hwnd) orelse return win32.DefWindowProcA(hwnd, msg, wParam, lParam);
            const event = WindowEvent.fromMessage(msg, wParam, lParam) orelse return win32.DefWindowProcA(hwnd, msg, wParam, lParam);
            if (!handle(open, event)) return win32.DefWindowProcA(hwnd, msg, wParam, lParam);
            return event.handledResult();
        }

        /// The header's own input, then the panel's: the header's buttons take clicks, and the rest of it drags the panel unless it's locked.
        fn handle(open: *Window, event: WindowEvent) bool {
            const header_input = &open.header_input;
            switch (event) {
                .pointer_move => |point| {
                    if (header_input.dragging) |*dragging| {
                        dragging.follow(open.host.thumbnail_set(), &open.panel);
                        return true;
                    }
                    const hit = open.headerLayout().hitAt(point.x, point.y);
                    if (header_input.hover(&open.panel, hit)) open.redraw();
                },
                .pointer_leave => if (header_input.leave()) open.redraw(),
                .left_press => |point| {
                    if (open.headerLayout().hitAt(point.x, point.y)) |hit| {
                        switch (hit) {
                            .chevron => open.toggleCollapsed(),
                            .button => |action| open.runHeaderAction(action),
                        }
                        return true;
                    }
                    if (point.y < panel_header.HEIGHT and !open.isPositionLocked()) {
                        if (header_input.isDoubleClick(point)) {
                            open.toggleCollapsed();
                            return true;
                        }
                        header_input.dragging = drag.PointerDrag.begin(&open.panel);
                        if (header_input.dragging != null) open.panel.capturePointer();
                        return true;
                    }
                },
                .left_release => if (header_input.dragging != null) {
                    // Ended first, so the capture_lost from releasing the pointer finds no drag.
                    const has_moved = header_input.endDrag();
                    open.panel.releasePointer();
                    if (has_moved) open.saveWindowPosition();
                    return true;
                },
                // Another window took the pointer, so the panel stays where the drag got to.
                .capture_lost => if (header_input.dragging != null) {
                    if (header_input.endDrag()) open.saveWindowPosition();
                    return true;
                },
                .timer, .set_cursor, .right_press, .right_release, .wheel, .key_press, .text_input, .focus_lost, .resized, .paint, .close_requested, .move_ended, .caption_double_click => {},
            }
            return open.handleEvent(event);
        }
    };
}
