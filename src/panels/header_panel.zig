//! The window class and procedure shared by the panels dragged by their header strip: the client list and the History and Intel panels.
const panel_window = @import("../platform/panel_window.zig");
const window_event = @import("../platform/window_event.zig");
const double_click_mod = @import("double_click.zig");
const drag = @import("drag.zig");
const panel_header = @import("panel_header.zig");
const theme = @import("theme.zig");
const log = @import("../log.zig");

const PanelWindow = panel_window.PanelWindow;
const WindowEvent = window_event.WindowEvent;
const slog = log.Scoped("header_panel");

/// What a panel's header keeps between messages; main thread only.
pub const HeaderInput = struct {
    hovered: ?panel_header.Hit = null,
    /// Set while a pointer_leave is armed, so it's armed once per visit.
    is_tracking_leave: bool = false,
    /// Set from a press on the header until its release.
    dragging: ?drag.PointerDrag = null,
    /// Presses on the header's drag area.
    double_click: double_click_mod.DoubleClick = .{},

    /// Returns whether a part was lit.
    pub fn leave(self: *HeaderInput) bool {
        self.is_tracking_leave = false;
        const was_lit = self.hovered != null;
        self.hovered = null;
        return was_lit;
    }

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

    /// Whether a drag ended that moved the panel, which is then to be saved.
    fn endDrag(self: *HeaderInput) bool {
        const ended = self.dragging orelse return false;
        self.dragging = null;
        return ended.has_moved;
    }
};

/// `Window` is attached as its PanelWindow's owner once stored.
/// `Window` fields: `panel: PanelWindow`, `config: *const Config`, `host: panel_host.Host` and `header_input: HeaderInput`.
/// `Window` methods: `headerLayout`, `toggleCollapsed`, `runHeaderAction(action)`, `redraw`, `saveWindowPosition` and `isPositionLocked`.
/// `Window` input: `handleEvent(event)`, given what the header leaves, returning false for an event left to the OS.
pub fn HeaderPanel(comptime Window: type, comptime class_name: [*:0]const u8) type {
    return struct {
        pub const register = panel_window.PanelClass(Window, class_name, handle).register;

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
                            .collapse => open.toggleCollapsed(),
                            .button => |action| open.runHeaderAction(action),
                        }
                        return true;
                    }
                    if (point.y < theme.chosen(open.config.panel_theme).header.height and !open.isPositionLocked()) {
                        if (header_input.double_click.isDoubleClick(point)) {
                            open.toggleCollapsed();
                            return true;
                        }
                        header_input.dragging = .begin(&open.panel);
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
