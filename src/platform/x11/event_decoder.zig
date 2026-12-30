//! X11's event decoder: an X event decoded into a WindowEvent.
const std = @import("std");
const xlib = @import("xlib.zig");
const window_event = @import("../window_event.zig");
const geometry = @import("../../util/geometry.zig");

const Point = geometry.Point;
const WindowEvent = window_event.WindowEvent;
const WHEEL_NOTCH = window_event.WHEEL_NOTCH;

/// What each of the app's drawn windows selects: its exposures, and the pointer's presses, moves and leaving.
pub const INPUT_MASK = xlib.ExposureMask | xlib.ButtonPressMask | xlib.ButtonReleaseMask | xlib.PointerMotionMask | xlib.LeaveWindowMask;

/// Null for an X event panels and thumbnails don't handle; wheel notches arrive as presses of buttons 4 and 5.
pub fn fromXEvent(event: *const xlib.XEvent) ?WindowEvent {
    return switch (event.type) {
        xlib.MotionNotify => .{ .pointer_move = .{ .x = event.xmotion.x, .y = event.xmotion.y } },
        xlib.LeaveNotify => .pointer_leave,
        xlib.ButtonPress => {
            const button = &event.xbutton;
            const point: Point = .{ .x = button.x, .y = button.y };
            return switch (button.button) {
                xlib.Button1 => .{ .left_press = point },
                xlib.Button3 => .{ .right_press = point },
                xlib.Button4, xlib.Button5 => .{ .wheel = .{
                    .screen = .{ .x = button.x_root, .y = button.y_root },
                    .delta = if (button.button == xlib.Button4) WHEEL_NOTCH else -WHEEL_NOTCH,
                } },
                else => null,
            };
        },
        xlib.ButtonRelease => {
            const button = &event.xbutton;
            const point: Point = .{ .x = button.x, .y = button.y };
            return switch (button.button) {
                xlib.Button1 => .{ .left_release = point },
                xlib.Button3 => .{ .right_release = point },
                else => null,
            };
        },
        xlib.Expose => .paint,
        xlib.FocusOut => .focus_lost,
        xlib.ConfigureNotify => .{ .resized = .{ .width = event.xconfigure.width, .height = event.xconfigure.height } },
        else => null,
    };
}

const testing = std.testing;

/// An X button event with only what fromXEvent reads set.
fn testButtonEvent(event_type: c_int, button: c_uint, x: c_int, y: c_int) xlib.XEvent {
    var event: xlib.XEvent = .{ .pad = @splat(0) };
    event.xbutton.type = event_type;
    event.xbutton.button = button;
    event.xbutton.x = x;
    event.xbutton.y = y;
    event.xbutton.x_root = x + 100;
    event.xbutton.y_root = y + 200;
    return event;
}

test "X button presses and releases decode to the window's point" {
    try testing.expectEqual(WindowEvent{ .left_press = .{ .x = 12, .y = 34 } }, fromXEvent(&testButtonEvent(xlib.ButtonPress, xlib.Button1, 12, 34)));
    try testing.expectEqual(WindowEvent{ .right_release = .{ .x = 5, .y = 6 } }, fromXEvent(&testButtonEvent(xlib.ButtonRelease, xlib.Button3, 5, 6)));
    try testing.expectEqual(null, fromXEvent(&testButtonEvent(xlib.ButtonPress, 2, 0, 0)));
}

test "X wheel buttons decode to a notch each, on the screen" {
    try testing.expectEqual(WindowEvent{ .wheel = .{ .screen = .{ .x = 101, .y = 202 }, .delta = 120 } }, fromXEvent(&testButtonEvent(xlib.ButtonPress, xlib.Button4, 1, 2)));
    try testing.expectEqual(WindowEvent{ .wheel = .{ .screen = .{ .x = 101, .y = 202 }, .delta = -120 } }, fromXEvent(&testButtonEvent(xlib.ButtonPress, xlib.Button5, 1, 2)));
    try testing.expectEqual(null, fromXEvent(&testButtonEvent(xlib.ButtonRelease, xlib.Button4, 1, 2)));
}
