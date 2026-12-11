//! What wakes the main thread: other threads' posts through a platform Mailbox, and its timers.
const std = @import("std");
const mailbox_mod = @import("platform/mailbox.zig");

const Mailbox = mailbox_mod.Mailbox;

/// The main loop's repeating timers; each value is the timer's ID with the OS.
pub const Timer = enum(u8) {
    /// Drives App.tick.
    tick = 1,
    /// Hides every thumbnail once no EVE window has had focus for hide_debounce_ms.
    hide_debounce = 2,

    /// Main thread; restarts the timer if it's running.
    pub fn start(self: Timer, mailbox: Mailbox, interval_ms: u32) !void {
        try mailbox.startTimer(@backingInt(self), interval_ms);
    }

    /// Main thread.
    pub fn stop(self: Timer, mailbox: Mailbox) void {
        mailbox.stopTimer(@backingInt(self));
    }

    /// Null for an ID no Timer has.
    pub fn fromId(id: usize) ?Timer {
        return std.enums.fromInt(Timer, id);
    }
};

pub const AppEvent = union(enum) {
    /// App.pending_profile names the profile to switch to.
    switch_profile,
    /// The prices wait in ore_prices.Fetcher.takeAll.
    ore_prices_fetched,
    /// The findings wait in chatlog.Monitor.drain.
    chatlog_findings,
    /// A dialog/knots/host.zig Command's backing integer.
    knots_command: usize,
    timer: Timer,

    const Kind = std.meta.Tag(AppEvent);

    /// Any thread.
    pub fn post(self: AppEvent, mailbox: Mailbox) !void {
        try mailbox.post(@backingInt(std.meta.activeTag(self)), self.payload());
    }

    /// Null for a kind no AppEvent has, since any process can post to the main loop.
    pub fn decode(kind: u32, event_payload: usize) ?AppEvent {
        const tag = std.enums.fromInt(Kind, kind) orelse return null;
        return switch (tag) {
            .switch_profile => .switch_profile,
            .ore_prices_fetched => .ore_prices_fetched,
            .chatlog_findings => .chatlog_findings,
            .knots_command => .{ .knots_command = event_payload },
            .timer => .{ .timer = Timer.fromId(event_payload) orelse return null },
        };
    }

    fn payload(self: AppEvent) usize {
        return switch (self) {
            .switch_profile, .ore_prices_fetched, .chatlog_findings => 0,
            .knots_command => |command| command,
            .timer => |timer| @backingInt(timer),
        };
    }
};

const testing = std.testing;

test "every event decodes back to itself" {
    const sent = [_]AppEvent{ .switch_profile, .ore_prices_fetched, .chatlog_findings, .{ .knots_command = 7 }, .{ .timer = .hide_debounce } };
    for (sent) |event| {
        try testing.expectEqual(event, AppEvent.decode(@backingInt(std.meta.activeTag(event)), event.payload()));
    }
}

test "a kind no event has decodes to null" {
    try testing.expectEqual(null, AppEvent.decode(1000, 0));
}

test "a timer ID no Timer has decodes to null" {
    try testing.expectEqual(null, Timer.fromId(0));
    try testing.expectEqual(null, AppEvent.decode(@backingInt(AppEvent.Kind.timer), 99));
}
