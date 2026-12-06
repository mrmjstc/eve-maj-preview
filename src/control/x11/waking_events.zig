//! Which X events wake the tick on Linux; no I/O.
const std = @import("std");
const xlib = @import("../../platform/x11/xlib.zig");

/// Input to the app's windows and its grabbed hotkeys, as Windows' waking_messages counts them; never a paint or a property change.
pub fn isWaking(event_type: c_int) bool {
    return switch (event_type) {
        xlib.KeyPress,
        xlib.KeyRelease,
        xlib.ButtonPress,
        xlib.ButtonRelease,
        => true,
        else => isPointerMove(event_type),
    };
}

/// The cursor moving, entering or leaving, as opposed to a click or key.
pub fn isPointerMove(event_type: c_int) bool {
    return switch (event_type) {
        xlib.MotionNotify, xlib.EnterNotify, xlib.LeaveNotify => true,
        else => false,
    };
}

const testing = std.testing;

test "input wakes the tick, but paints and window changes don't" {
    try testing.expect(isWaking(xlib.KeyPress));
    try testing.expect(isWaking(xlib.ButtonRelease));
    try testing.expect(isWaking(xlib.LeaveNotify));
    try testing.expect(!isWaking(xlib.Expose));
    try testing.expect(!isWaking(xlib.PropertyNotify));
    try testing.expect(!isWaking(xlib.ConfigureNotify));
}

test "moves and crossings are pointer moves, but clicks and keys aren't" {
    try testing.expect(isPointerMove(xlib.MotionNotify));
    try testing.expect(isPointerMove(xlib.EnterNotify));
    try testing.expect(!isPointerMove(xlib.ButtonPress));
    try testing.expect(!isPointerMove(xlib.KeyPress));
}
