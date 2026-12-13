//! Windows' event decoder: a window message decoded into a WindowEvent, and what the window procedure returns for one handled.
const std = @import("std");
const win32 = @import("../win32.zig");
const window_event = @import("../window_event.zig");
const geometry = @import("../../util/geometry.zig");

const Point = geometry.Point;
const WindowEvent = window_event.WindowEvent;

/// Null for a message panels and thumbnails don't handle.
pub fn fromMessage(msg: win32.UINT, wParam: win32.WPARAM, lParam: win32.LPARAM) ?WindowEvent {
    const point: Point = .{ .x = win32.lparamX(lParam), .y = win32.lparamY(lParam) };
    return switch (msg) {
        win32.WM_MOUSEMOVE => .{ .pointer_move = point },
        win32.WM_MOUSELEAVE => .pointer_leave,
        win32.WM_LBUTTONDOWN => .{ .left_press = point },
        win32.WM_LBUTTONUP => .{ .left_release = point },
        win32.WM_RBUTTONDOWN => .{ .right_press = point },
        win32.WM_RBUTTONUP => .{ .right_release = point },
        win32.WM_MOUSEWHEEL => .{ .wheel = .{ .screen = point, .delta = win32.wheelDelta(@truncate(wParam)) } },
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

/// What the window procedure returns for an event its handler took.
pub fn handledResult(event: WindowEvent) win32.LRESULT {
    return if (event == .set_cursor) win32.TRUE else 0;
}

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
    try testing.expectEqual(WindowEvent{ .left_press = .{ .x = 12, .y = 34 } }, fromMessage(win32.WM_LBUTTONDOWN, 0, testLparam(12, 34)));
    try testing.expectEqual(WindowEvent{ .pointer_move = .{ .x = -5, .y = -7 } }, fromMessage(win32.WM_MOUSEMOVE, 0, testLparam(-5, -7)));
}

test "a timer decodes to its ID, and other messages to null" {
    try testing.expectEqual(WindowEvent{ .timer = 3 }, fromMessage(win32.WM_TIMER, 3, 0));
    try testing.expectEqual(null, fromMessage(win32.WM_ERASEBKGND, 0, 0));
}

test "a wheel turn decodes its signed delta, and a minimize no size" {
    const wheel_toward_user: win32.WPARAM = @as(u32, @as(u16, @bitCast(@as(i16, -120)))) << 16;
    try testing.expectEqual(WindowEvent{ .wheel = .{ .screen = .{ .x = 1, .y = 2 }, .delta = -120 } }, fromMessage(win32.WM_MOUSEWHEEL, wheel_toward_user, testLparam(1, 2)));
    try testing.expectEqual(null, fromMessage(win32.WM_SIZE, win32.SIZE_MINIMIZED, testLparam(0, 0)));
}

test "a cursor request decodes only over the client area" {
    try testing.expectEqual(WindowEvent.set_cursor, fromMessage(win32.WM_SETCURSOR, 0, win32.HTCLIENT));
    try testing.expectEqual(null, fromMessage(win32.WM_SETCURSOR, 0, win32.HTCAPTION));
}
