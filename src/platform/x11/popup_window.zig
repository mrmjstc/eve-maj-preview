//! Borderless windows the window manager leaves alone (override-redirect), placed and stacked by the app itself, as thumbnails are.
const xlib = @import("xlib.zig");
const connection_mod = @import("connection.zig");
const live_preview = @import("../live_preview.zig");

const Connection = connection_mod.Connection;
const Size = live_preview.Size;

pub const Position = struct { x: i32, y: i32 };

/// Hidden until mapped; black until something draws into it, and reports its exposures and the pointer's presses, moves and leaving.
pub fn create(connection: *const Connection, position: Position, size: Size, name: [*:0]const u8) !xlib.Window {
    const screen = xlib.XDefaultScreen(connection.display);
    var attributes: xlib.XSetWindowAttributes = .{
        .background_pixel = 0,
        .override_redirect = 1,
        .event_mask = xlib.ExposureMask | xlib.ButtonPressMask | xlib.ButtonReleaseMask | xlib.PointerMotionMask | xlib.LeaveWindowMask,
    };
    const width: c_uint = @intCast(@max(size.width, 1));
    const height: c_uint = @intCast(@max(size.height, 1));
    const window = xlib.XCreateWindow(connection.display, connection.root, position.x, position.y, width, height, 0, xlib.XDefaultDepth(connection.display, screen), xlib.InputOutput, xlib.XDefaultVisual(connection.display, screen), xlib.CWBackPixel | xlib.CWOverrideRedirect | xlib.CWEventMask, &attributes);
    if (window == xlib.None) return error.CreateWindowFailed;
    _ = xlib.XStoreName(connection.display, window, name);
    return window;
}

pub fn destroy(connection: *const Connection, window: xlib.Window) void {
    _ = xlib.XDestroyWindow(connection.display, window);
}
