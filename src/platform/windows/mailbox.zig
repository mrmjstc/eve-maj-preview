//! Windows' main-loop mailbox: posts and timers through the hidden timer window's message queue.
const std = @import("std");
const win32 = @import("win32.zig");
const mailbox = @import("../mailbox.zig");
const messages = @import("messages.zig");
const os_error = @import("os_error.zig");

const Delivery = mailbox.Delivery;

pub const Mailbox = struct {
    /// The hidden window whose message loop is the main thread's.
    target: win32.HWND,

    pub fn post(self: Mailbox, kind: u32, payload: usize) !void {
        if (!win32.toBool(win32.PostMessageA(self.target, messages.WM_MAILBOX, kind, @bitCast(payload)))) return os_error.last(.warn, error.PostFailed);
    }

    pub fn startTimer(self: Mailbox, id: usize, interval_ms: u32) !void {
        if (win32.SetTimer(self.target, id, interval_ms, null) == 0) return os_error.last(.warn, error.SetTimerFailed);
    }

    pub fn stopTimer(self: Mailbox, id: usize) void {
        _ = win32.KillTimer(self.target, id);
    }

    pub fn requestQuit(_: Mailbox) void {
        win32.PostQuitMessage(0);
    }
};

/// Null for a message that isn't a Mailbox's.
pub fn deliveryOf(msg: win32.UINT, wParam: win32.WPARAM, lParam: win32.LPARAM) ?Delivery {
    return switch (msg) {
        messages.WM_MAILBOX => .{ .posted = .{ .kind = std.math.cast(u32, wParam) orelse return null, .payload = @bitCast(lParam) } },
        win32.WM_TIMER => .{ .timer = wParam },
        else => null,
    };
}
