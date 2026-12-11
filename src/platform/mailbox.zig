//! Hands the main thread a small event from any thread, through the main loop's own queue, and runs the main loop's timers.
const win32 = @import("win32.zig");

/// The timer window's message for a Mailbox post: wParam carries the event's kind, lParam its payload.
pub const WM_MAILBOX = win32.WM_APP + 24;

pub const Mailbox = struct {
    /// The hidden window whose message loop is the main thread's.
    target: win32.HWND,

    /// Any thread; fails when the main loop's queue refuses it, e.g. while it's full.
    pub fn post(self: Mailbox, kind: u32, payload: usize) !void {
        if (!win32.toBool(win32.PostMessageA(self.target, WM_MAILBOX, kind, @bitCast(payload)))) return error.PostFailed;
    }

    /// Main thread; restarts the timer if it's running, and each firing arrives as WM_TIMER with `id` in wParam.
    pub fn startTimer(self: Mailbox, id: usize, interval_ms: u32) !void {
        if (win32.SetTimer(self.target, id, interval_ms, null) == 0) return error.SetTimerFailed;
    }

    /// Main thread.
    pub fn stopTimer(self: Mailbox, id: usize) void {
        _ = win32.KillTimer(self.target, id);
    }
};
