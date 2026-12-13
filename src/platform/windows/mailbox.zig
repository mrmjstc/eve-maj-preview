//! Windows' main-loop mailbox: posts and timers through the hidden timer window's message queue.
const win32 = @import("../win32.zig");
const mailbox = @import("../mailbox.zig");

pub const Mailbox = struct {
    /// The hidden window whose message loop is the main thread's.
    target: win32.HWND,

    /// Any thread; fails when the main loop's queue refuses it, e.g. while it's full.
    pub fn post(self: Mailbox, kind: u32, payload: usize) !void {
        if (!win32.toBool(win32.PostMessageA(self.target, mailbox.WM_MAILBOX, kind, @bitCast(payload)))) return error.PostFailed;
    }

    /// Main thread; restarts the timer if it's running, and each firing arrives as a timer Delivery with `id`.
    pub fn startTimer(self: Mailbox, id: usize, interval_ms: u32) !void {
        if (win32.SetTimer(self.target, id, interval_ms, null) == 0) return error.SetTimerFailed;
    }

    /// Main thread.
    pub fn stopTimer(self: Mailbox, id: usize) void {
        _ = win32.KillTimer(self.target, id);
    }
};
