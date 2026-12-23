//! A window's input as panels and thumbnails handle it, which each OS's event_decoder.zig decodes.
const std = @import("std");
const geometry = @import("../util/geometry.zig");

const Point = geometry.Point;
const Size = geometry.Size;

/// One wheel notch: Windows' WHEEL_DELTA, and each press of X11's buttons 4 and 5.
pub const WHEEL_NOTCH = 120;

pub const Wheel = struct {
    /// On the screen, not in the window, as Windows reports it.
    screen: Point,
    /// WHEEL_NOTCH per notch, positive away from the user.
    delta: i16,
};

/// Points are in the window's own pixels unless a field says otherwise.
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

    /// With the window's own positions and sizes in units of `scale` pixels.
    pub fn scaledDown(self: WindowEvent, scale: u31) WindowEvent {
        return switch (self) {
            .pointer_move => |point| .{ .pointer_move = point.scaledDown(scale) },
            .left_press => |point| .{ .left_press = point.scaledDown(scale) },
            .left_release => |point| .{ .left_release = point.scaledDown(scale) },
            .right_press => |point| .{ .right_press = point.scaledDown(scale) },
            .right_release => |point| .{ .right_release = point.scaledDown(scale) },
            .resized => |size| .{ .resized = size.scaledDown(scale) },
            .pointer_leave, .wheel, .key_press, .text_input, .focus_lost, .paint, .close_requested, .capture_lost, .timer, .set_cursor, .move_ended, .caption_double_click => self,
        };
    }
};

const testing = std.testing;

test "scaling an event down moves its point in the window, not a wheel's on the screen" {
    const press: WindowEvent = .{ .left_press = .{ .x = 41, .y = 20 } };
    try testing.expectEqual(Point{ .x = 20, .y = 10 }, press.scaledDown(2).left_press);
    try testing.expectEqual(press, press.scaledDown(1));
    const wheel: WindowEvent = .{ .wheel = .{ .screen = .{ .x = 41, .y = 20 }, .delta = WHEEL_NOTCH } };
    try testing.expectEqual(wheel, wheel.scaledDown(2));
}
