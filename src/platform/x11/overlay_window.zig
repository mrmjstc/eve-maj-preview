//! X11's overlay window: an ARGB override-redirect window that lets clicks through.
const xlib = @import("xlib.zig");
const argb_window = @import("argb_window.zig");
const ceiling = @import("ceiling.zig");
const connection_mod = @import("connection.zig");
const popup_window = @import("popup_window.zig");
const overlay_bitmap = @import("../overlay_bitmap.zig");
const geometry = @import("../../util/geometry.zig");
const log = @import("../../log.zig");

const ArgbWindow = argb_window.ArgbWindow;
const Connection = connection_mod.Connection;
const OverlayBitmap = overlay_bitmap.OverlayBitmap;
const slog = log.Scoped("overlay_window");

pub const OverlayWindow = struct {
    window: ?ArgbWindow = null,

    pub fn deinit(self: *OverlayWindow) void {
        var window = self.window orelse return;
        const connection = connection_mod.current() orelse return;
        ceiling.forget(connection, window.window);
        window.deinit(connection);
        self.window = null;
    }

    pub fn show(self: *OverlayWindow, rect: geometry.Rect, bitmap: *const OverlayBitmap) void {
        const connection = connection_mod.current() orelse return;
        const window = self.placed(connection, rect) orelse return;
        _ = xlib.XMapRaised(connection.display, window.window);
        // An override-redirect window is mapped once the server has the request, and pixels put before then are lost.
        _ = xlib.XSync(connection.display, 0);
        window.present(connection, bitmap.canvas()) catch |err| {
            slog.warn("Failed to draw an overlay window: {}", .{err});
            return;
        };
        connection.flush();
    }

    pub fn hide(self: *const OverlayWindow) void {
        const window = self.window orelse return;
        const connection = connection_mod.current() orelse return;
        _ = xlib.XUnmapWindow(connection.display, window.window);
        connection.flush();
    }

    /// Moved to `rect`, or made there on first use; null, logged, if it can't be made.
    fn placed(self: *OverlayWindow, connection: *const Connection, rect: geometry.Rect) ?ArgbWindow {
        if (self.window) |window| {
            _ = xlib.XMoveResizeWindow(connection.display, window.window, rect.left, rect.top, @intCast(@max(rect.width(), 1)), @intCast(@max(rect.height(), 1)));
            return window;
        }
        const window = ArgbWindow.init(connection, rect.topLeft(), rect.size(), "EVE-Maj Preview overlay", .popup) catch |err| {
            slog.err("Failed to create an overlay window: {}", .{err});
            return null;
        };
        popup_window.setClickThrough(connection, window.window, true);
        ceiling.keepClear(connection, window.window);
        self.window = window;
        return window;
    }
};
