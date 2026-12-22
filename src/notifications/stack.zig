//! The notifications currently shown on a thumbnail.
const std = @import("std");
const clock = @import("../platform/clock.zig");
const notification = @import("notification.zig");
const config = @import("../config.zig");

/// Kept small since the overlay is drawn onto a small thumbnail bitmap.
pub const CAPACITY: usize = 3;

const FLASH_PHASE_MS: u64 = 150;
const FLASH_CYCLES: u64 = 6;
const FLASH_TOTAL_MS: u64 = FLASH_PHASE_MS * FLASH_CYCLES * 2;

pub const ActiveNotification = struct {
    /// Owned by the NotificationStack holding it.
    text: []const u8,
    notification_type: notification.Kind,
    start_time: clock.Ticks,
    duration_ms: u32,
    suppresses_when_focused: bool,
    suppresses_when_clicked: bool,
    reveals_thumbnail: bool = false,
    shows_text: bool = true,
    border_color_override: ?u32 = null,
    text_color_override: ?u32 = null,
    chip_color_override: ?u32 = null,
    lead: ?notification.Lead = null,
    shows_border: bool = true,
    flashes_border: bool = false,

    /// `owned_text` must come from the allocator later passed to the stack, which frees it on removal.
    pub fn fromConfig(owned_text: []const u8, notification_type: notification.Kind, type_config: config.Alert, now: clock.Ticks, duration_ms: u32) ActiveNotification {
        return .{
            .text = owned_text,
            .notification_type = notification_type,
            .start_time = now,
            .duration_ms = duration_ms,
            .suppresses_when_focused = type_config.suppress_when_focused,
            .suppresses_when_clicked = type_config.suppress_when_clicked,
            .reveals_thumbnail = type_config.show_hidden_thumbnail,
            .shows_text = type_config.show_text,
            .border_color_override = type_config.border_color,
            .text_color_override = type_config.text_color,
            .chip_color_override = type_config.chip_color,
            .shows_border = type_config.show_border,
            .flashes_border = type_config.flash_border,
        };
    }

    pub fn isFlashing(self: ActiveNotification, now: clock.Ticks) bool {
        return self.shows_border and self.flashes_border and now.elapsedSince(self.start_time) < FLASH_TOTAL_MS;
    }

    /// Whether the border is in an off phase; false once flashing ends and the border settles steady-on.
    pub fn isFlashOff(self: ActiveNotification, now: clock.Ticks) bool {
        if (!self.isFlashing(now)) return false;
        return (now.elapsedSince(self.start_time) / FLASH_PHASE_MS) % 2 == 1;
    }
};

/// One thumbnail's on-screen notifications, newest first; owns each entry's text.
pub const NotificationStack = struct {
    entries: [CAPACITY]ActiveNotification = undefined,
    entry_count: usize = 0,
    /// Bumped on every change, so a render can tell the entries changed without reading text that may since have been freed.
    revision: u32 = 0,
    /// Suppressed attempts don't update this, so throttle_ms anchors to the last one actually displayed.
    last_shown_by_type: std.enums.EnumArray(notification.Kind, clock.Ticks) = .initFill(.{}),
    /// Only followFlash writes it.
    was_flashing: bool = false,

    pub fn items(self: *const NotificationStack) []const ActiveNotification {
        return self.entries[0..self.entry_count];
    }

    pub fn isEmpty(self: *const NotificationStack) bool {
        return self.entry_count == 0;
    }

    /// Governs the thumbnail's Alert border; older entries only add text lines.
    pub fn newest(self: *const NotificationStack) ?ActiveNotification {
        return if (self.entry_count > 0) self.entries[0] else null;
    }

    /// Can be older than newest(), whose border still leads.
    pub fn newestWithText(self: *const NotificationStack) ?ActiveNotification {
        for (self.items()) |entry| {
            if (entry.shows_text) return entry;
        }
        return null;
    }

    pub fn revealsThumbnail(self: *const NotificationStack) bool {
        for (self.items()) |entry| {
            if (entry.reveals_thumbnail) return true;
        }
        return false;
    }

    pub fn isThrottled(self: *const NotificationStack, notification_type: notification.Kind, throttle_ms: u32, now: clock.Ticks) bool {
        if (throttle_ms == 0) return false;
        const last = self.last_shown_by_type.get(notification_type);
        return !last.isZero() and now.elapsedSince(last) < throttle_ms;
    }

    pub fn markShown(self: *NotificationStack, notification_type: notification.Kind, now: clock.Ticks) void {
        self.last_shown_by_type.set(notification_type, now);
    }

    /// Inserts at the front, replacing any entry of the same type (bump-to-top) and evicting the oldest once full.
    pub fn push(self: *NotificationStack, allocator: std.mem.Allocator, entry: ActiveNotification) void {
        for (self.entries[0..self.entry_count], 0..) |existing, i| {
            if (existing.notification_type == entry.notification_type) {
                self.removeAt(allocator, i);
                break;
            }
        }
        if (self.entry_count == CAPACITY) self.removeAt(allocator, CAPACITY - 1);

        @memmove(self.entries[1 .. self.entry_count + 1], self.entries[0..self.entry_count]);
        self.entries[0] = entry;
        self.entry_count += 1;
        self.revision +%= 1;
    }

    /// Returns whether anything was removed.
    pub fn dismissClickSuppressed(self: *NotificationStack, allocator: std.mem.Allocator) bool {
        const Context = struct {
            fn shouldRemove(_: @This(), entry: ActiveNotification) bool {
                return entry.suppresses_when_clicked;
            }
        };
        return self.removeIf(allocator, Context{});
    }

    /// Removes the ones read from the logs, keeping feedback for the user's own actions; returns whether anything was removed.
    pub fn dismissLogDriven(self: *NotificationStack, allocator: std.mem.Allocator) bool {
        const Context = struct {
            fn shouldRemove(_: @This(), entry: ActiveNotification) bool {
                return !notification.isUserAction(entry.notification_type);
            }
        };
        return self.removeIf(allocator, Context{});
    }

    /// Whether a flash or an expiry changes how it's drawn within `window_ms`.
    pub fn changesWithin(self: *const NotificationStack, now: clock.Ticks, window_ms: u64) bool {
        for (self.items()) |entry| {
            if (entry.isFlashing(now)) return true;
            if (entry.duration_ms > 0 and now.elapsedSince(entry.start_time) + window_ms >= entry.duration_ms) return true;
        }
        return false;
    }

    /// Per tick: true while the newest entry flashes and once more as it stops, since a flash can end on an off phase.
    pub fn followFlash(self: *NotificationStack, now: clock.Ticks) bool {
        const is_flashing = if (self.newest()) |entry| entry.isFlashing(now) else false;
        defer self.was_flashing = is_flashing;
        return is_flashing or self.was_flashing;
    }

    /// Returns whether anything expired; duration_ms == 0 means permanent.
    pub fn expire(self: *NotificationStack, allocator: std.mem.Allocator, now: clock.Ticks) bool {
        const Context = struct {
            now: clock.Ticks,
            fn shouldRemove(context: @This(), entry: ActiveNotification) bool {
                return entry.duration_ms > 0 and context.now.elapsedSince(entry.start_time) >= entry.duration_ms;
            }
        };
        return self.removeIf(allocator, Context{ .now = now });
    }

    /// Frees every entry's text without resetting the stack; for teardown, where the owning thumbnail is discarded.
    pub fn deinit(self: *NotificationStack, allocator: std.mem.Allocator) void {
        for (self.items()) |entry| allocator.free(entry.text);
    }

    /// Returns whether anything was removed.
    pub fn clear(self: *NotificationStack, allocator: std.mem.Allocator) bool {
        self.deinit(allocator);
        const had_any = self.entry_count > 0;
        self.entry_count = 0;
        if (had_any) self.revision +%= 1;
        return had_any;
    }

    fn removeAt(self: *NotificationStack, allocator: std.mem.Allocator, index: usize) void {
        allocator.free(self.entries[index].text);
        @memmove(self.entries[index .. self.entry_count - 1], self.entries[index + 1 .. self.entry_count]);
        self.entry_count -= 1;
    }

    /// `context` has `fn shouldRemove(context, ActiveNotification) bool`.
    fn removeIf(self: *NotificationStack, allocator: std.mem.Allocator, context: anytype) bool {
        var write_index: usize = 0;
        for (0..self.entry_count) |read_index| {
            const entry = self.entries[read_index];
            if (context.shouldRemove(entry)) {
                allocator.free(entry.text);
                continue;
            }
            self.entries[write_index] = entry;
            write_index += 1;
        }
        const removed_any = write_index < self.entry_count;
        self.entry_count = write_index;
        if (removed_any) self.revision +%= 1;
        return removed_any;
    }
};

const testing = std.testing;

fn testEntry(notification_type: notification.Kind, reveals_thumbnail: bool, duration_ms: u32) !ActiveNotification {
    return .{
        .text = try testing.allocator.dupe(u8, "alert"),
        .notification_type = notification_type,
        .start_time = .{ .ms = 1000 },
        .duration_ms = duration_ms,
        .suppresses_when_focused = false,
        .suppresses_when_clicked = false,
        .reveals_thumbnail = reveals_thumbnail,
    };
}

test "an empty stack reveals nothing" {
    const notifications: NotificationStack = .{};
    try testing.expect(!notifications.revealsThumbnail());
}

test "one revealing entry among others reveals the thumbnail" {
    var notifications: NotificationStack = .{};
    defer notifications.deinit(testing.allocator);
    notifications.push(testing.allocator, try testEntry(.fleet_invite, false, 0));
    try testing.expect(!notifications.revealsThumbnail());
    notifications.push(testing.allocator, try testEntry(.fleet_follow, true, 0));
    try testing.expect(notifications.revealsThumbnail());
}

test "the thumbnail stops being revealed once the revealing entry expires" {
    var notifications: NotificationStack = .{};
    defer notifications.deinit(testing.allocator);
    notifications.push(testing.allocator, try testEntry(.fleet_invite, false, 0));
    notifications.push(testing.allocator, try testEntry(.fleet_follow, true, 500));
    try testing.expect(notifications.expire(testing.allocator, .{ .ms = 1500 }));
    try testing.expect(!notifications.revealsThumbnail());
    try testing.expectEqual(1, notifications.entry_count);
}

test "a timed entry changes the stack once it's about to expire, a permanent one never" {
    var notifications: NotificationStack = .{};
    defer notifications.deinit(testing.allocator);
    notifications.push(testing.allocator, try testEntry(.fleet_invite, false, 0));
    try testing.expect(!notifications.changesWithin(.{ .ms = 100_000 }, 1000));
    notifications.push(testing.allocator, try testEntry(.fleet_follow, false, 5000));
    try testing.expect(!notifications.changesWithin(.{ .ms = 4999 }, 1000));
    try testing.expect(notifications.changesWithin(.{ .ms = 5000 }, 1000));
}

test "a flash asks for one more draw on the tick it stops" {
    var notifications: NotificationStack = .{};
    defer notifications.deinit(testing.allocator);
    var entry = try testEntry(.fleet_invite, false, 0);
    entry.flashes_border = true;
    notifications.push(testing.allocator, entry);
    const flash_end_ms = 1000 + FLASH_TOTAL_MS;
    try testing.expect(notifications.followFlash(.{ .ms = flash_end_ms - 1 }));
    try testing.expect(notifications.followFlash(.{ .ms = flash_end_ms }));
    try testing.expect(!notifications.followFlash(.{ .ms = flash_end_ms + 100 }));
}

test "dismissing log-driven entries keeps the user's own actions" {
    var notifications: NotificationStack = .{};
    defer notifications.deinit(testing.allocator);
    notifications.push(testing.allocator, try testEntry(.fleet_invite, false, 0));
    notifications.push(testing.allocator, try testEntry(.profile_switch, false, 0));
    notifications.push(testing.allocator, try testEntry(.taking_damage, false, 0));
    try testing.expect(notifications.dismissLogDriven(testing.allocator));
    try testing.expectEqual(1, notifications.entry_count);
    try testing.expectEqual(notification.Kind.profile_switch, notifications.entries[0].notification_type);
    try testing.expect(!notifications.dismissLogDriven(testing.allocator));
}

test "newestWithText skips entries without text, which newest still returns" {
    var notifications: NotificationStack = .{};
    defer notifications.deinit(testing.allocator);
    try testing.expect(notifications.newestWithText() == null);
    notifications.push(testing.allocator, try testEntry(.fleet_invite, false, 0));
    var silent = try testEntry(.fleet_follow, false, 0);
    silent.shows_text = false;
    notifications.push(testing.allocator, silent);
    try testing.expectEqual(notification.Kind.fleet_follow, notifications.newest().?.notification_type);
    try testing.expectEqual(notification.Kind.fleet_invite, notifications.newestWithText().?.notification_type);
}

test "pushing a type already shown replaces its entry" {
    var notifications: NotificationStack = .{};
    defer notifications.deinit(testing.allocator);
    notifications.push(testing.allocator, try testEntry(.fleet_invite, true, 0));
    notifications.push(testing.allocator, try testEntry(.fleet_invite, false, 0));
    try testing.expectEqual(1, notifications.entry_count);
    try testing.expect(!notifications.revealsThumbnail());
}

test "a full stack evicts its oldest entry" {
    var notifications: NotificationStack = .{};
    defer notifications.deinit(testing.allocator);
    notifications.push(testing.allocator, try testEntry(.fleet_invite, true, 0));
    notifications.push(testing.allocator, try testEntry(.fleet_follow, false, 0));
    notifications.push(testing.allocator, try testEntry(.fleet_regroup, false, 0));
    notifications.push(testing.allocator, try testEntry(.fleet_disband, false, 0));
    try testing.expectEqual(CAPACITY, notifications.entry_count);
    try testing.expect(!notifications.revealsThumbnail());
}
