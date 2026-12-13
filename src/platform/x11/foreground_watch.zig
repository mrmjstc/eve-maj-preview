//! The foreground's changes, as the root window's _NET_ACTIVE_WINDOW property; the main loop hands handleXEvent every X event.
const xlib = @import("xlib.zig");
const connection_mod = @import("connection.zig");
const foreground_watch = @import("../foreground_watch.zig");
const window_id = @import("../window_id.zig");

const Handler = foreground_watch.Handler;
const WindowId = window_id.WindowId;

pub const ForegroundWatch = struct {
    pub fn open(handler: Handler) !ForegroundWatch {
        g_handler = handler;
        return .{};
    }

    pub fn close(_: *const ForegroundWatch) void {
        g_handler = null;
    }
};

/// Set while a watch runs; main thread only.
var g_handler: ?Handler = null;

/// Hands the running watch the new foreground when the window manager reports one.
pub fn handleXEvent(event: *const xlib.XEvent) void {
    if (event.type != xlib.PropertyNotify) return;
    const handler = g_handler orelse return;
    const connection = connection_mod.current() orelse return;
    if (event.xproperty.window != connection.root or event.xproperty.atom != connection.atoms.net_active_window) return;
    handler(WindowId.foreground());
}
