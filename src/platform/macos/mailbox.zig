//! macOS's mailbox: AppKit's own run loop, which the app and the configuration window share.
const native = @import("native.zig");
const mailbox = @import("../mailbox.zig");

const Delivery = mailbox.Delivery;

pub const Mailbox = struct {
    pub fn post(_: Mailbox, kind: u32, payload: usize) !void {
        native.maj_post(kind, payload);
    }

    pub fn startTimer(_: Mailbox, id: usize, interval_ms: u32) !void {
        native.maj_timer_start(id, interval_ms);
    }

    pub fn stopTimer(_: Mailbox, id: usize) void {
        native.maj_timer_stop(id);
    }

    pub fn requestQuit(_: Mailbox) void {
        g_has_quit_request = true;
        native.maj_loop_wake();
    }
};

/// Set by requestQuit, and read by the entry point's loop.
pub var g_has_quit_request: bool = false;

pub fn deliveryOf(is_timer: bool, kind: u32, payload: usize) Delivery {
    return if (is_timer) .{ .timer = payload } else .{ .posted = .{ .kind = kind, .payload = payload } };
}
