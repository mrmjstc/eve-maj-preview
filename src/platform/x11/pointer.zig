//! What the X server says the pointer and keyboard hold right now, and grabbing the pointer for a drag.
const xlib = @import("xlib.zig");
const window_id = @import("../window_id.zig");
const connection_mod = @import("connection.zig");
const handles = @import("handles.zig");

pub const State = struct {
    /// On the screen.
    x: i32,
    y: i32,
    /// The held modifiers and buttons, as X's ShiftMask, Button1Mask and the rest.
    mask: c_uint,
};

/// Null without a connection, or if the pointer is on another screen.
pub fn query() ?State {
    const connection = connection_mod.current() orelse return null;
    var root: xlib.Window = undefined;
    var child: xlib.Window = undefined;
    var root_x: c_int = 0;
    var root_y: c_int = 0;
    var window_x: c_int = 0;
    var window_y: c_int = 0;
    var mask: c_uint = 0;
    if (xlib.XQueryPointer(connection.display, connection.root, &root, &child, &root_x, &root_y, &window_x, &window_y, &mask) == 0) return null;
    return .{ .x = root_x, .y = root_y, .mask = mask };
}

pub fn isKeysymDown(keysym: u32) bool {
    const connection = connection_mod.current() orelse return false;
    const keycode = xlib.XKeysymToKeycode(connection.display, keysym);
    if (keycode == 0) return false;
    var keys: [32]u8 = undefined;
    _ = xlib.XQueryKeymap(connection.display, &keys);
    return keys[keycode / 8] & (@as(u8, 1) << @intCast(keycode % 8)) != 0;
}

/// Sends the pointer's moves and releases to `window` until ungrab; false if another app holds it.
pub fn grab(window: window_id.OwnWindow) bool {
    const connection = connection_mod.current() orelse return false;
    const mask: c_uint = @intCast(xlib.ButtonReleaseMask | xlib.PointerMotionMask);
    return xlib.XGrabPointer(connection.display, handles.windowOf(window.windowId()), 0, mask, xlib.GrabModeAsync, xlib.GrabModeAsync, .none, .none, xlib.CurrentTime) == xlib.GrabSuccess;
}

pub fn ungrab() void {
    const connection = connection_mod.current() orelse return;
    _ = xlib.XUngrabPointer(connection.display, xlib.CurrentTime);
}
