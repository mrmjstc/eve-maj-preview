//! What wakes the main thread: other threads' posts through a platform Mailbox, and its timers.
const std = @import("std");
const mailbox_mod = @import("platform/mailbox.zig");
const command_mod = @import("dialog/command.zig");

const Command = command_mod.Command;
const Delivery = mailbox_mod.Delivery;
const Mailbox = mailbox_mod.Mailbox;

/// The main loop's repeating timers; each value is the timer's ID with the OS.
pub const Timer = enum(u8) {
    /// Drives App.tick.
    tick = 1,
    /// Hides the thumbnails once no EVE window has had focus for their hide_debounce_ms.
    hide_debounce = 2,
    /// Hides the client list once no EVE window has had focus for its own hide_debounce_ms.
    list_hide_debounce = 3,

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

/// A press of a bound hotkey, matched by Windows' hook thread or by X11's grabs on the main thread.
pub const HotkeyPress = struct {
    id: c_int,
    /// A held key's auto-repeat rather than its first press.
    is_repeat: bool,
};

pub const AppEvent = union(enum) {
    /// App.pending_profile names the profile to switch to.
    switch_profile,
    /// The prices wait in ore_prices.Fetcher.takeAll.
    ore_prices_fetched,
    /// The result waits in update.Checker.takeResult.
    update_checked,
    /// The findings wait in chatlog.Monitor.drain.
    chatlog_findings,
    knots_command: Command,
    timer: Timer,
    hotkey: HotkeyPress,
    /// A combo Windows would act on before the recording config dialog sees it, combined as virtual_keys.combineKey makes it.
    key_captured: u32,
    hotkeys_state_changed,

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
            .update_checked => .update_checked,
            .chatlog_findings => .chatlog_findings,
            .knots_command => .{ .knots_command = std.enums.fromInt(Command, event_payload) orelse return null },
            .timer => .{ .timer = Timer.fromId(event_payload) orelse return null },
            .hotkey => .{ .hotkey = .{ .id = @bitCast(@as(u32, @truncate(event_payload >> 1))), .is_repeat = event_payload & 1 != 0 } },
            .key_captured => .{ .key_captured = std.math.cast(u32, event_payload) orelse return null },
            .hotkeys_state_changed => .hotkeys_state_changed,
        };
    }

    /// Null for a post or timer that isn't one of ours.
    pub fn fromDelivery(delivery: Delivery) ?AppEvent {
        return switch (delivery) {
            .posted => |posted| decode(posted.kind, posted.payload),
            .timer => |id| .{ .timer = Timer.fromId(id) orelse return null },
        };
    }

    fn payload(self: AppEvent) usize {
        return switch (self) {
            .switch_profile, .ore_prices_fetched, .update_checked, .chatlog_findings, .hotkeys_state_changed => 0,
            .knots_command => |command| @backingInt(command),
            .timer => |timer| @backingInt(timer),
            // The ID is stored as unsigned bits above the repeat bit, so a negative one decodes back to itself.
            .hotkey => |press| (@as(usize, @as(u32, @bitCast(press.id))) << 1) | @intFromBool(press.is_repeat),
            .key_captured => |combo| combo,
        };
    }
};

const testing = std.testing;

test "every event decodes back to itself" {
    const sent = [_]AppEvent{
        .switch_profile,
        .ore_prices_fetched,
        .update_checked,
        .chatlog_findings,
        .{ .knots_command = .portrait_loaded },
        .{ .timer = .hide_debounce },
        .{ .hotkey = .{ .id = 42, .is_repeat = true } },
        .{ .hotkey = .{ .id = -1, .is_repeat = false } },
        .{ .key_captured = 0x8041 },
        .hotkeys_state_changed,
    };
    for (sent) |event| {
        try testing.expectEqual(event, AppEvent.decode(@backingInt(std.meta.activeTag(event)), event.payload()));
    }
}

test "a kind no event has decodes to null" {
    try testing.expectEqual(null, AppEvent.decode(1000, 0));
}

test "a command the configuration window doesn't have decodes to null" {
    try testing.expectEqual(null, AppEvent.decode(@backingInt(AppEvent.Kind.knots_command), 1000));
}

test "a timer ID no Timer has decodes to null" {
    try testing.expectEqual(null, Timer.fromId(0));
    try testing.expectEqual(null, AppEvent.decode(@backingInt(AppEvent.Kind.timer), 99));
}

test "a fired timer becomes its timer event" {
    try testing.expectEqual(AppEvent{ .timer = .tick }, AppEvent.fromDelivery(.{ .timer = 1 }));
    try testing.expectEqual(null, AppEvent.fromDelivery(.{ .timer = 99 }));
}
