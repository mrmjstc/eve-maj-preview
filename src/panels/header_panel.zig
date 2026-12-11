//! The window class and procedure shared by the panels dragged by their header strip: the client list and the History and Intel panels.
const win32 = @import("../platform/win32.zig");
const gdi_overlay = @import("../platform/gdi_overlay.zig");
const panel_window = @import("../platform/panel_window.zig");
const window_event = @import("../platform/window_event.zig");
const drag = @import("drag.zig");
const panel_header = @import("panel_header.zig");
const log = @import("../log.zig");

const PanelWindow = panel_window.PanelWindow;
const WindowEvent = window_event.WindowEvent;
const slog = log.Scoped("header_panel");

/// What a panel's header keeps between messages; main thread only.
pub const HeaderInput = struct {
    hovered: ?panel_header.Hit = null,
    /// Set while a pointer_leave is armed, so it's armed once per visit.
    is_tracking_leave: bool = false,
    panel_drag: drag.PanelDrag = .{},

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
            const window = panel_window.ownerOf(Window, hwnd);
            // The header's buttons take clicks; the rest of it drags the panel unless it's locked.
            if (msg == win32.WM_NCHITTEST) {
                if (window) |open| {
                    if (screenHitAt(open, hwnd, lParam) != null or open.isPositionLocked()) return win32.HTCLIENT;
                }
            }
            const thumbnail_set = if (window) |open| open.host.thumbnail_set() else null;
            const panel_drag = if (window) |open| &open.header_input.panel_drag else null;
            if (drag.handleMessage(panel_drag, thumbnail_set, hwnd, msg, wParam, lParam, panel_header.HEIGHT)) |result| return result;
            const open = window orelse return win32.DefWindowProcA(hwnd, msg, wParam, lParam);
            const event = WindowEvent.fromMessage(msg, wParam, lParam) orelse return win32.DefWindowProcA(hwnd, msg, wParam, lParam);
            if (!handle(open, event)) return win32.DefWindowProcA(hwnd, msg, wParam, lParam);
            return event.handledResult();
        }

        /// The header's own input, then the panel's.
        fn handle(open: *Window, event: WindowEvent) bool {
            switch (event) {
                .move_ended => {
                    open.saveWindowPosition();
                    return true;
                },
                .caption_double_click => {
                    open.toggleCollapsed();
                    return true;
                },
                .pointer_move => |point| {
                    const hit = open.headerLayout().hitAt(point.x, point.y);
                    if (open.header_input.hover(&open.panel, hit)) open.redraw();
                },
                .pointer_leave => if (open.header_input.leave()) open.redraw(),
                .left_press => |point| if (open.headerLayout().hitAt(point.x, point.y)) |hit| {
                    switch (hit) {
                        .chevron => open.toggleCollapsed(),
                        .button => |action| open.runHeaderAction(action),
                    }
                    return true;
                },
                .left_release, .capture_lost, .timer, .set_cursor, .right_press, .right_release, .wheel, .key_press, .text_input, .focus_lost, .resized, .paint, .close_requested => {},
            }
            return open.handleEvent(event);
        }

        /// From WM_NCHITTEST's screen position.
        fn screenHitAt(open: *const Window, hwnd: win32.HWND, lParam: win32.LPARAM) ?panel_header.Hit {
            var window_rect: win32.RECT = undefined;
            if (!win32.toBool(win32.GetWindowRect(hwnd, &window_rect))) return null;
            return open.headerLayout().hitAt(win32.lparamX(lParam) - window_rect.left, win32.lparamY(lParam) - window_rect.top);
        }
    };
}
