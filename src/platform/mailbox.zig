//! Hands the main thread a small event from any thread, through the main loop's own queue.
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
};
