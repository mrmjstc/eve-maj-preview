//! What the app asks of the X11 window manager through EWMH: which window is active, whether one is minimized, and activating or closing one.
const xlib = @import("xlib.zig");
const connection_mod = @import("connection.zig");
const log = @import("../../log.zig");

const Connection = connection_mod.Connection;
const slog = log.Scoped("x11");

/// EWMH's source indication for a request from a pager, which window managers honour without focus-stealing checks.
const SOURCE_PAGER = 2;

/// A minimized window activate restored, to focus once the window manager shows it; main thread only.
var g_restoring: ?xlib.Window = null;

/// Null when no window is active, or the window manager doesn't say.
pub fn activeWindow(connection: *const Connection) ?xlib.Window {
    const active = connection.property(connection.root, connection.atoms.net_active_window, xlib.XA_WINDOW) orelse return null;
    defer active.free();
    const window = active.longs()[0];
    return if (window == 0) null else window;
}

pub fn isMinimized(connection: *const Connection, window: xlib.Window) bool {
    const states = connection.property(window, connection.atoms.net_wm_state, xlib.XA_ATOM) orelse return false;
    defer states.free();
    for (states.longs()) |state| {
        if (state == connection.atoms.net_wm_state_hidden) return true;
    }
    return false;
}

/// Raises and focuses `window`, restoring it if it's minimized; a restored window is focused through handleEvent.
pub fn activate(connection: *const Connection, window: xlib.Window) !void {
    // Xfwm4 restores a minimized window without focusing it, so it's asked again once the window shows.
    g_restoring = if (isMinimized(connection, window)) window else null;
    try requestActive(connection, window);
}

/// Focuses a window activate restored, once it shows; needs the window's property changes selected, as ProcessWatch does.
pub fn handleEvent(event: *const xlib.XEvent) void {
    const window = g_restoring orelse return;
    const connection = connection_mod.current() orelse return;
    if (event.type != xlib.PropertyNotify or event.xproperty.window != window or event.xproperty.atom != connection.atoms.net_wm_state) return;
    if (isMinimized(connection, window)) return;
    g_restoring = null;
    requestActive(connection, window) catch |err| slog.warn("Failed to focus restored window {x}: {}", .{ window, err });
}

/// Asks the window's app to close it, as its close button would; the app may still refuse.
pub fn requestClose(connection: *const Connection, window: xlib.Window) !void {
    try sendToWindowManager(connection, window, connection.atoms.net_close_window, .{ xlib.CurrentTime, SOURCE_PAGER, 0, 0, 0 });
}

fn requestActive(connection: *const Connection, window: xlib.Window) !void {
    try sendToWindowManager(connection, window, connection.atoms.net_active_window, .{ SOURCE_PAGER, xlib.CurrentTime, 0, 0, 0 });
}

fn sendToWindowManager(connection: *const Connection, window: xlib.Window, message_type: xlib.Atom, data: [5]c_long) !void {
    var event: xlib.XEvent = .{ .xclient = .{
        .type = xlib.ClientMessage,
        .serial = 0,
        .send_event = 1,
        .display = connection.display,
        .window = window,
        .message_type = message_type,
        .format = 32,
        .data = data,
    } };
    if (xlib.XSendEvent(connection.display, connection.root, 0, xlib.SubstructureRedirectMask | xlib.SubstructureNotifyMask, &event) == 0) return error.SendEventFailed;
    connection.flush();
}
