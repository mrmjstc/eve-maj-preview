//! A window's input as panels handle it, decoded from the OS's messages.
const std = @import("std");
const win32 = @import("win32.zig");
const xlib = @import("x11/xlib.zig");

/// One wheel notch: Windows' WHEEL_DELTA, and each press of X11's buttons 4 and 5.
pub const WHEEL_NOTCH = 120;

/// In the window's own pixels.
pub const Point = struct { x: i32, y: i32 };

pub const Size = struct { width: i32, height: i32 };

pub const Wheel = struct {
    /// On the screen, not in the window, as Windows reports it.
    screen: Point,
    /// WHEEL_NOTCH per notch, positive away from the user.
    delta: i16,
};

pub const WindowEvent = union(enum) {
    pointer_move: Point,
    /// The pointer left the window, once PanelWindow.trackPointerLeave asked to be told.
    pointer_leave,
    left_press: Point,
    left_release: Point,
    right_press: Point,
    right_release: Point,
    wheel: Wheel,
    /// A virtual key code (`platform/virtual_keys.zig`) pressed while the window has the keyboard.
    key_press: u32,
    /// One UTF-16 code unit typed, Backspace's 8 included.
    text_input: u16,
    /// The window lost the keyboard.
    focus_lost,
    /// The client area's new size; never sent for a minimize.
    resized: Size,
    /// The OS wants the window's contents drawn again.
    paint,
    /// The user asked to close the window.
    close_requested,
    /// Another window took the pointer, so a drag ends without a release.
    capture_lost,
    /// A PanelWindow.startTimer timer with this ID fired.
    timer: usize,
    /// The pointer is over the client area; the handler says whether it set the cursor, else the window's own is shown.
    set_cursor,
    /// The user finished moving or resizing the window.
    move_ended,
    /// A double click on the part the window is dragged by.
    caption_double_click,

    /// Null for a message panels don't handle.
    pub fn fromMessage(msg: win32.UINT, wParam: win32.WPARAM, lParam: win32.LPARAM) ?WindowEvent {
        const point: Point = .{ .x = win32.lparamX(lParam), .y = win32.lparamY(lParam) };
        return switch (msg) {
            win32.WM_MOUSEMOVE => .{ .pointer_move = point },
            win32.WM_MOUSELEAVE => .pointer_leave,
            win32.WM_LBUTTONDOWN => .{ .left_press = point },
            win32.WM_LBUTTONUP => .{ .left_release = point },
            win32.WM_RBUTTONDOWN => .{ .right_press = point },
            win32.WM_RBUTTONUP => .{ .right_release = point },
            win32.WM_MOUSEWHEEL => .{ .wheel = .{ .screen = point, .delta = win32.getWheelDelta(@truncate(wParam)) } },
            win32.WM_KEYDOWN => .{ .key_press = @truncate(wParam) },
            win32.WM_CHAR => .{ .text_input = @truncate(wParam) },
            win32.WM_KILLFOCUS => .focus_lost,
            win32.WM_SIZE => if (wParam == win32.SIZE_MINIMIZED) null else .{ .resized = .{ .width = point.x, .height = point.y } },
            win32.WM_PAINT => .paint,
            win32.WM_CLOSE => .close_requested,
            win32.WM_CAPTURECHANGED => .capture_lost,
            win32.WM_TIMER => .{ .timer = wParam },
            win32.WM_SETCURSOR => if (setCursorHitTest(lParam) == win32.HTCLIENT) .set_cursor else null,
            win32.WM_EXITSIZEMOVE => .move_ended,
            win32.WM_NCLBUTTONDBLCLK => if (wParam == @as(win32.WPARAM, @intCast(win32.HTCAPTION))) .caption_double_click else null,
            else => null,
        };
    }

    /// Null for an X event panels don't handle; wheel notches arrive as presses of buttons 4 and 5.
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

    /// What the window procedure returns for an event its handler took.
    pub fn handledResult(self: WindowEvent) win32.LRESULT {
        return if (self == .set_cursor) win32.TRUE else 0;
    }
};

fn setCursorHitTest(lParam: win32.LPARAM) win32.LRESULT {
    return @as(u16, @truncate(@as(usize, @bitCast(lParam))));
}

const testing = std.testing;

/// A mouse message's lParam for `x` and `y`, packed as Windows packs it.
fn testLparam(x: i16, y: i16) win32.LPARAM {
    const low: u16 = @bitCast(x);
    const high: u16 = @bitCast(y);
    return @intCast(@as(u32, high) << 16 | low);
}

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

test "a press decodes to its point, negative coordinates included" {
    try testing.expectEqual(WindowEvent{ .left_press = .{ .x = 12, .y = 34 } }, WindowEvent.fromMessage(win32.WM_LBUTTONDOWN, 0, testLparam(12, 34)));
    try testing.expectEqual(WindowEvent{ .pointer_move = .{ .x = -5, .y = -7 } }, WindowEvent.fromMessage(win32.WM_MOUSEMOVE, 0, testLparam(-5, -7)));
}

test "a timer decodes to its ID, and other messages to null" {
    try testing.expectEqual(WindowEvent{ .timer = 3 }, WindowEvent.fromMessage(win32.WM_TIMER, 3, 0));
    try testing.expectEqual(null, WindowEvent.fromMessage(win32.WM_ERASEBKGND, 0, 0));
}

test "a wheel turn decodes its signed delta, and a minimize no size" {
    const wheel_toward_user: win32.WPARAM = @as(u32, @as(u16, @bitCast(@as(i16, -120)))) << 16;
    try testing.expectEqual(WindowEvent{ .wheel = .{ .screen = .{ .x = 1, .y = 2 }, .delta = -120 } }, WindowEvent.fromMessage(win32.WM_MOUSEWHEEL, wheel_toward_user, testLparam(1, 2)));
    try testing.expectEqual(null, WindowEvent.fromMessage(win32.WM_SIZE, win32.SIZE_MINIMIZED, testLparam(0, 0)));
}

test "a cursor request decodes only over the client area" {
    try testing.expectEqual(WindowEvent.set_cursor, WindowEvent.fromMessage(win32.WM_SETCURSOR, 0, win32.HTCLIENT));
    try testing.expectEqual(null, WindowEvent.fromMessage(win32.WM_SETCURSOR, 0, win32.HTCAPTION));
}

test "X button presses and releases decode to the window's point" {
    try testing.expectEqual(WindowEvent{ .left_press = .{ .x = 12, .y = 34 } }, WindowEvent.fromXEvent(&testButtonEvent(xlib.ButtonPress, xlib.Button1, 12, 34)));
    try testing.expectEqual(WindowEvent{ .right_release = .{ .x = 5, .y = 6 } }, WindowEvent.fromXEvent(&testButtonEvent(xlib.ButtonRelease, xlib.Button3, 5, 6)));
    try testing.expectEqual(null, WindowEvent.fromXEvent(&testButtonEvent(xlib.ButtonPress, 2, 0, 0)));
}

test "X wheel buttons decode to a notch each, on the screen" {
    try testing.expectEqual(WindowEvent{ .wheel = .{ .screen = .{ .x = 101, .y = 202 }, .delta = 120 } }, WindowEvent.fromXEvent(&testButtonEvent(xlib.ButtonPress, xlib.Button4, 1, 2)));
    try testing.expectEqual(WindowEvent{ .wheel = .{ .screen = .{ .x = 101, .y = 202 }, .delta = -120 } }, WindowEvent.fromXEvent(&testButtonEvent(xlib.ButtonPress, xlib.Button5, 1, 2)));
    try testing.expectEqual(null, WindowEvent.fromXEvent(&testButtonEvent(xlib.ButtonRelease, xlib.Button4, 1, 2)));
}
