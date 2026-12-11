//! What other threads wake the main thread for, posted through a platform Mailbox.
const std = @import("std");
const mailbox_mod = @import("platform/mailbox.zig");

const Mailbox = mailbox_mod.Mailbox;

pub const AppEvent = union(enum) {
    /// App.pending_profile names the profile to switch to.
    switch_profile,
    /// The prices wait in ore_prices.Fetcher.takeAll.
    ore_prices_fetched,
    /// The findings wait in chatlog.Monitor.drain.
    chatlog_findings,
    /// A dialog/knots/host.zig Command's backing integer.
    knots_command: usize,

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
        };
    }

    fn payload(self: AppEvent) usize {
        return switch (self) {
            .switch_profile, .ore_prices_fetched, .chatlog_findings => 0,
            .knots_command => |command| command,
        };
    }
};

const testing = std.testing;

test "every event decodes back to itself" {
    const sent = [_]AppEvent{ .switch_profile, .ore_prices_fetched, .chatlog_findings, .{ .knots_command = 7 } };
    for (sent) |event| {
        try testing.expectEqual(event, AppEvent.decode(@backingInt(std.meta.activeTag(event)), event.payload()));
    }
}

test "a kind no event has decodes to null" {
    try testing.expectEqual(null, AppEvent.decode(1000, 0));
}
