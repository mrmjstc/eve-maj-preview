//! A window's input as panels handle it, decoded from the OS's messages.
const std = @import("std");
const win32 = @import("win32.zig");

/// In the window's own pixels.
pub const Point = struct { x: i32, y: i32 };

pub const WindowEvent = union(enum) {
    pointer_move: Point,
    /// The pointer left the window, once PanelWindow.trackPointerLeave asked to be told.
    pointer_leave,
    left_press: Point,
    left_release: Point,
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
            win32.WM_CAPTURECHANGED => .capture_lost,
            win32.WM_TIMER => .{ .timer = wParam },
            win32.WM_SETCURSOR => if (setCursorHitTest(lParam) == win32.HTCLIENT) .set_cursor else null,
            win32.WM_EXITSIZEMOVE => .move_ended,
            win32.WM_NCLBUTTONDBLCLK => if (wParam == @as(win32.WPARAM, @intCast(win32.HTCAPTION))) .caption_double_click else null,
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

test "a press decodes to its point, negative coordinates included" {
    try testing.expectEqual(WindowEvent{ .left_press = .{ .x = 12, .y = 34 } }, WindowEvent.fromMessage(win32.WM_LBUTTONDOWN, 0, testLparam(12, 34)));
    try testing.expectEqual(WindowEvent{ .pointer_move = .{ .x = -5, .y = -7 } }, WindowEvent.fromMessage(win32.WM_MOUSEMOVE, 0, testLparam(-5, -7)));
}

test "a timer decodes to its ID, and other messages to null" {
    try testing.expectEqual(WindowEvent{ .timer = 3 }, WindowEvent.fromMessage(win32.WM_TIMER, 3, 0));
    try testing.expectEqual(null, WindowEvent.fromMessage(win32.WM_PAINT, 0, 0));
}

test "a cursor request decodes only over the client area" {
    try testing.expectEqual(WindowEvent.set_cursor, WindowEvent.fromMessage(win32.WM_SETCURSOR, 0, win32.HTCLIENT));
    try testing.expectEqual(null, WindowEvent.fromMessage(win32.WM_SETCURSOR, 0, win32.HTCAPTION));
}
