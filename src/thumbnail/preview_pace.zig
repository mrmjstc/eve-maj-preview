//! How often the live previews the app draws itself, as on X11, are read again; no I/O.
const std = @import("std");
const clock = @import("../platform/clock.zig");

const Ticks = clock.Ticks;

/// Hidden previews still update, so one shown again just as its client is minimized has a recent picture to keep.
const HIDDEN_INTERVAL_MS = 1000;

pub const PreviewPace = struct {
    last_shown_read: Ticks = .{},
    last_hidden_read: Ticks = .{},

    /// 0 once a read is due, and still 0 after noteRead with the same `now`, so stale previews are all read together.
    /// `frame_rate`: null for a hidden preview.
    pub fn msUntilDue(self: *const PreviewPace, frame_rate: ?u8, now: Ticks) u32 {
        const last_read = if (frame_rate == null) self.last_hidden_read else self.last_shown_read;
        if (last_read.ms == now.ms) return 0;
        const interval_ms: u32 = if (frame_rate) |rate| std.time.ms_per_s / @as(u32, @max(rate, 1)) else HIDDEN_INTERVAL_MS;
        return @intCast(interval_ms -| now.elapsedSince(last_read));
    }

    pub fn noteRead(self: *PreviewPace, is_shown: bool, now: Ticks) void {
        if (is_shown) self.last_shown_read = now else self.last_hidden_read = now;
    }
};

const testing = std.testing;

test "the first change after a quiet spell is read at once" {
    var pace: PreviewPace = .{};
    try testing.expectEqual(0, pace.msUntilDue(30, .{ .ms = 5000 }));
    pace.noteRead(true, .{ .ms = 5000 });
    try testing.expectEqual(0, pace.msUntilDue(30, .{ .ms = 9000 }));
}

test "a change soon after a read waits for the rest of the frame rate's interval" {
    var pace: PreviewPace = .{};
    pace.noteRead(true, .{ .ms = 5000 });
    try testing.expectEqual(23, pace.msUntilDue(30, .{ .ms = 5010 }));
    try testing.expectEqual(0, pace.msUntilDue(30, .{ .ms = 5033 }));
    try testing.expectEqual(990, pace.msUntilDue(1, .{ .ms = 5010 }));
}

test "at 60 frames a second a client drawing as fast is never held back" {
    var pace: PreviewPace = .{};
    pace.noteRead(true, .{ .ms = 5000 });
    try testing.expectEqual(0, pace.msUntilDue(60, .{ .ms = 5016 }));
}

test "previews asked about at the same moment are all read" {
    var pace: PreviewPace = .{};
    const now: Ticks = .{ .ms = 5000 };
    for (0..3) |_| {
        try testing.expectEqual(0, pace.msUntilDue(30, now));
        pace.noteRead(true, now);
    }
}

test "hidden previews are read less often, and don't hold up the shown ones" {
    var pace: PreviewPace = .{};
    pace.noteRead(false, .{ .ms = 5000 });
    try testing.expectEqual(0, pace.msUntilDue(30, .{ .ms = 5100 }));
    try testing.expectEqual(HIDDEN_INTERVAL_MS - 100, pace.msUntilDue(null, .{ .ms = 5100 }));
}
