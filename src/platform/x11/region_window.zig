//! X11's side of the region select's window: an ARGB override-redirect window over every monitor that holds the keyboard while it's shown.
const std = @import("std");
const xlib = @import("xlib.zig");
const argb_window = @import("argb_window.zig");
const connection_mod = @import("connection.zig");
const keysyms = @import("keysyms.zig");
const pointer = @import("pointer.zig");
const thumbnail_windows = @import("thumbnail_windows.zig");
const win32 = @import("../win32.zig");
const region_window = @import("../region_window.zig");
const window_event = @import("../window_event.zig");
const log = @import("../../log.zig");

const ArgbWindow = argb_window.ArgbWindow;
const Cursor = region_window.Cursor;
const Handler = region_window.Handler;
const OverlayBitmap = thumbnail_windows.OverlayBitmap;
const WindowEvent = window_event.WindowEvent;
const slog = log.Scoped("region_select");

/// The cursor font has no diagonal double arrows, so corners stand in for them, as other X apps do.
const CURSOR_SHAPES: std.EnumArray(Cursor, c_uint) = .init(.{
    .arrow = xlib.XC_left_ptr,
    .crosshair = xlib.XC_crosshair,
    .hand = xlib.XC_hand2,
    .text = xlib.XC_xterm,
    .move = xlib.XC_fleur,
    .resize_horizontal = xlib.XC_sb_h_double_arrow,
    .resize_vertical = xlib.XC_sb_v_double_arrow,
    .resize_diagonal_down = xlib.XC_bottom_right_corner,
    .resize_diagonal_up = xlib.XC_top_right_corner,
});

pub const Instance = void;

/// Main thread only; handleXEvent finds it while it's open, so it must stay put until hide.
pub const RegionWindow = struct {
    /// Made by open and destroyed by hide, as the desktop may have changed size between selections.
    window: ?ArgbWindow = null,
    handler: ?Handler = null,
    /// Put back when the window is exposed; borrowed from the overlay, which keeps it until hide.
    presented: ?*const OverlayBitmap = null,
    /// Made on first use, freed by deinit; None until then.
    cursors: std.EnumArray(Cursor, xlib.Cursor) = .initFill(xlib.None),
    shown_cursor: ?Cursor = null,

    pub fn open(self: *RegionWindow, _: Instance, rect: win32.RECT, handler: Handler) !void {
        const connection = connection_mod.current() orelse return error.MissingConnection;
        self.hide();
        self.window = try .create(connection, .{ .x = rect.left, .y = rect.top }, .{ .width = win32.rectWidth(rect), .height = win32.rectHeight(rect) }, "EVE-Maj Preview region", .popup);
        self.handler = handler;
        g_open = self;
    }

    pub fn present(self: *RegionWindow, bitmap: *const OverlayBitmap) void {
        const window = self.window orelse return;
        const connection = connection_mod.current() orelse return;
        self.presented = bitmap;
        window.present(connection, bitmap.canvas()) catch |err| slog.warn("Failed to show the region overlay: {}", .{err});
    }

    pub fn reveal(self: *const RegionWindow) void {
        const window = self.window orelse return;
        const connection = connection_mod.current() orelse return;
        _ = xlib.XMapRaised(connection.display, window.window);
        // The grab needs the window viewable, which the map makes it once the server has it.
        _ = xlib.XSync(connection.display, 0);
        if (xlib.XGrabKeyboard(connection.display, window.window, 0, xlib.GrabModeAsync, xlib.GrabModeAsync, xlib.CurrentTime) != xlib.GrabSuccess) {
            slog.warn("Failed to take the keyboard for the region overlay, so only the mouse can save or cancel it", .{});
        }
    }

    pub fn hide(self: *RegionWindow) void {
        const window = self.window orelse return;
        const connection = connection_mod.current() orelse return;
        _ = xlib.XUngrabKeyboard(connection.display, xlib.CurrentTime);
        pointer.ungrab();
        window.destroy(connection);
        self.window = null;
        self.presented = null;
        self.shown_cursor = null;
        if (g_open == self) g_open = null;
    }

    /// False without a window.
    pub fn setCursor(self: *RegionWindow, cursor: Cursor) bool {
        const window = self.window orelse return false;
        const connection = connection_mod.current() orelse return false;
        if (self.shown_cursor == cursor) return true;
        if (self.cursors.get(cursor) == xlib.None) self.cursors.set(cursor, xlib.XCreateFontCursor(connection.display, CURSOR_SHAPES.get(cursor)));
        _ = xlib.XDefineCursor(connection.display, window.window, self.cursors.get(cursor));
        self.shown_cursor = cursor;
        return true;
    }

    pub fn capturePointer(self: *const RegionWindow) void {
        const window = self.window orelse return;
        if (!pointer.grab(window.window)) slog.debug("Failed to grab the pointer for the region overlay's drag", .{});
    }

    pub fn releasePointer(self: *const RegionWindow) void {
        _ = self;
        pointer.ungrab();
    }

    pub fn deinit(self: *RegionWindow) void {
        self.hide();
        const connection = connection_mod.current() orelse return;
        for (self.cursors.values) |cursor| {
            if (cursor != xlib.None) _ = xlib.XFreeCursor(connection.display, cursor);
        }
        self.cursors = .initFill(xlib.None);
    }
};

/// The window shown now, if any; main thread only.
var g_open: ?*RegionWindow = null;

/// Hands the open window's input to its handler; the main loop hands it every X event.
pub fn handleXEvent(event: *const xlib.XEvent) void {
    const shown = g_open orelse return;
    const window = shown.window orelse return;
    if (event.xany.window != window.window) return;
    const handler = shown.handler orelse return;
    switch (event.type) {
        xlib.KeyPress => {
            var key_event = event.xkey;
            // Unshifted, as Windows reports the key rather than what Shift makes of it.
            const keysym: u32 = @truncate(xlib.XLookupKeysym(&key_event, 0));
            if (keysyms.vkFor(keysym)) |code| _ = handler.handle(handler.context, .{ .key_press = code });
            return;
        },
        xlib.Expose => {
            if (shown.presented) |bitmap| shown.present(bitmap);
            return;
        },
        else => {},
    }
    const decoded = WindowEvent.fromXEvent(event) orelse return;
    _ = handler.handle(handler.context, decoded);
    // X has no WM_SETCURSOR, so the cursor is picked again after each pointer event; the handler may have hidden the window by now.
    switch (decoded) {
        .pointer_move, .left_press, .left_release, .right_press => if (shown.window != null) {
            _ = handler.handle(handler.context, .set_cursor);
        },
        else => {},
    }
}
