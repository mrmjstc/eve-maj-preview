//! Raises the app's override-redirect windows to the top of the screen, all behind the tray menu while it's open.
const xlib = @import("xlib.zig");
const connection_mod = @import("connection.zig");

const Connection = connection_mod.Connection;

/// The menu the app draws for its tray icon, while it's open; main thread only.
var g_menu: ?xlib.Window = null;

/// Null before the menu's window is destroyed.
pub fn setMenu(window: ?xlib.Window) void {
    g_menu = window;
}

pub fn raise(connection: *const Connection, window: xlib.Window) void {
    if (g_menu) |menu| {
        if (menu != window) return putBehind(connection, window, menu);
    }
    _ = xlib.XRaiseWindow(connection.display, window);
}

/// Raised first, so it shows where it stays.
pub fn show(connection: *const Connection, window: xlib.Window) void {
    raise(connection, window);
    _ = xlib.XMapWindow(connection.display, window);
}

/// Directly behind `sibling`, another window on the root.
pub fn putBehind(connection: *const Connection, window: xlib.Window, sibling: xlib.Window) void {
    var changes: xlib.XWindowChanges = .{ .sibling = sibling, .stack_mode = xlib.Below };
    _ = xlib.XConfigureWindow(connection.display, window, xlib.CWSibling | xlib.CWStackMode, &changes);
}
