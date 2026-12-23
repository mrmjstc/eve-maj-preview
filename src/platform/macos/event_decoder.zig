//! macOS's event decoder: a native event decoded into a WindowEvent.
const std = @import("std");
const key_codes = @import("key_codes.zig");
const native = @import("native.zig");
const window_event = @import("../window_event.zig");
const geometry = @import("../../util/geometry.zig");

const WindowEvent = window_event.WindowEvent;

/// Null for a key without a virtual key code.
pub fn fromNative(event: native.Event) ?WindowEvent {
    const point: geometry.Point = .{ .x = event.x, .y = event.y };
    return switch (event.kind) {
        .pointer_move => .{ .pointer_move = point },
        .pointer_leave => .pointer_leave,
        .left_press => .{ .left_press = point },
        .left_release => .{ .left_release = point },
        .right_press => .{ .right_press = point },
        .right_release => .{ .right_release = point },
        .wheel => .{ .wheel = .{ .screen = point, .delta = std.math.lossyCast(i16, event.value) } },
        .key_press => .{ .key_press = key_codes.vkFor(@intCast(event.value)) orelse return null },
        .text_input => .{ .text_input = @intCast(event.value) },
        .focus_lost => .focus_lost,
        .resized => .{ .resized = .{ .width = event.x, .height = event.y } },
        .move_ended => .move_ended,
        .close_requested => .close_requested,
    };
}

const testing = std.testing;

test "a wheel event keeps its screen point and delta" {
    try testing.expectEqual(WindowEvent{ .wheel = .{ .screen = .{ .x = 3, .y = 4 }, .delta = -240 } }, fromNative(.{ .kind = .wheel, .x = 3, .y = 4, .value = -240 }));
}

test "a key arrives as its virtual key code, and an unknown one not at all" {
    try testing.expectEqual(WindowEvent{ .key_press = 'A' }, fromNative(.{ .kind = .key_press, .x = 0, .y = 0, .value = 0 }));
    try testing.expectEqual(null, fromNative(.{ .kind = .key_press, .x = 0, .y = 0, .value = 0x7F }));
}
