//! Borderless windows the window manager leaves alone (override-redirect), placed and stacked by the app itself, as thumbnails and panels are.
const std = @import("std");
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

/// Through the compositor, which reads _NET_WM_WINDOW_OPACITY; full opacity removes it.
pub fn setOpacity(connection: *const Connection, window: xlib.Window, opacity: u8) void {
    if (opacity == 255) {
        _ = xlib.XDeleteProperty(connection.display, window, connection.atoms.net_wm_window_opacity);
        return;
    }
    // 0xFFFFFFFF is fully opaque.
    const value: c_ulong = @as(c_ulong, opacity) * 0x0101_0101;
    _ = xlib.XChangeProperty(connection.display, window, connection.atoms.net_wm_window_opacity, xlib.XA_CARDINAL, 32, xlib.PropModeReplace, std.mem.asBytes(&value), 1);
}

/// An empty input shape lets clicks through to whatever is beneath.
pub fn setClickThrough(connection: *const Connection, window: xlib.Window, is_click_through: bool) void {
    const region = if (is_click_through) xlib.XFixesCreateRegion(connection.display, null, 0) else xlib.None;
    defer if (region != xlib.None) xlib.XFixesDestroyRegion(connection.display, region);
    xlib.XFixesSetWindowShapeRegion(connection.display, window, xlib.ShapeInput, 0, 0, region);
}
