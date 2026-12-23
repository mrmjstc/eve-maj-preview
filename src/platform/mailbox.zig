//! Hands the main thread a small event from any thread, through the main loop's own queue, and runs the main loop's timers.
const builtin = @import("builtin");

const impl = switch (builtin.target.os.tag) {
    .windows => @import("windows/mailbox.zig"),
    .linux => @import("linux/event_loop.zig"),
    .macos => @import("macos/mailbox.zig"),
    else => @compileError("Unsupported OS"),
};

/// What reached the main loop through a Mailbox.
pub const Delivery = union(enum) {
    /// A post's kind and payload, unchecked, since any process can post to the main loop.
    posted: struct { kind: u32, payload: usize },
    /// A startTimer timer with this ID fired.
    timer: usize,
};

/// A copy is as good as the original: it only names the main loop.
pub const Mailbox = struct {
    impl: impl.Mailbox,

    /// Any thread; fails when the main loop's queue refuses it, e.g. while it's full.
    pub fn post(self: Mailbox, kind: u32, payload: usize) !void {
        return self.impl.post(kind, payload);
    }

    /// Main thread; restarts the timer if it's running, and each firing arrives as a timer Delivery with `id`.
    pub fn startTimer(self: Mailbox, id: usize, interval_ms: u32) !void {
        return self.impl.startTimer(id, interval_ms);
    }

    /// Main thread.
    pub fn stopTimer(self: Mailbox, id: usize) void {
        self.impl.stopTimer(id);
    }

    /// Main thread; the main loop ends once it has handled what's queued.
    pub fn requestQuit(self: Mailbox) void {
        self.impl.requestQuit();
    }
};
