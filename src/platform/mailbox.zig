//! Hands the main thread a small event from any thread, through the main loop's own queue, and runs the main loop's timers.
const std = @import("std");
const builtin = @import("builtin");
const win32 = @import("win32.zig");

const impl = switch (builtin.os.tag) {
    .windows => @import("windows/mailbox.zig"),
    .linux => @import("linux/event_loop.zig"),
    else => @compileError("Unsupported OS"),
};

/// The timer window's message for a Mailbox post: wParam carries the event's kind, lParam its payload.
pub const WM_MAILBOX = win32.WM_APP + 24;

/// What reached the main loop through a Mailbox.
pub const Delivery = union(enum) {
    /// A post's kind and payload, unchecked, since any process can post to the main loop.
    posted: struct { kind: u32, payload: usize },
    /// A startTimer timer with this ID fired.
    timer: usize,

    /// Null for a message that isn't a Mailbox's.
    pub fn fromMessage(msg: win32.UINT, wParam: win32.WPARAM, lParam: win32.LPARAM) ?Delivery {
        return switch (msg) {
            WM_MAILBOX => .{ .posted = .{ .kind = std.math.cast(u32, wParam) orelse return null, .payload = @bitCast(lParam) } },
            win32.WM_TIMER => .{ .timer = wParam },
            else => null,
        };
    }
};

/// A copy is as good as the original: it only names the main loop.
pub const Mailbox = impl.Mailbox;
