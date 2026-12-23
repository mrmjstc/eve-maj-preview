//! Tells a lasting change of monitors from the moments between: a dock coming up one monitor at a time, a lid closed, displays asleep.
const std = @import("std");
const clock = @import("../platform/clock.zig");
const monitor_setups = @import("../config/monitor_setups.zig");

const SetupId = monitor_setups.SetupId;
const Ticks = clock.Ticks;

/// How long the same monitors must stay before they count.
const SETTLE_MS = 2000;
/// Not looking for longer than this, far past any slow tick, means the PC slept.
const MAX_GAP_MS = 10_000;

pub const Watch = struct {
    /// Connected, but not yet in use.
    candidate: ?SetupId = null,
    first_seen: Ticks = .{},
    last_seen: Ticks = .{},

    /// `seen` is null with no monitors; returns whether to switch to it now, and again on each later call until it's `in_use`.
    pub fn observe(self: *Watch, seen: ?SetupId, in_use: ?SetupId, now: Ticks) bool {
        const setup = seen orelse {
            self.candidate = null;
            return false;
        };
        if (in_use != null and in_use.?.eql(setup)) {
            self.candidate = null;
            return false;
        }
        const is_same = self.candidate != null and self.candidate.?.eql(setup);
        const has_slept = now.elapsedSince(self.last_seen) > MAX_GAP_MS;
        if (!is_same or has_slept) {
            self.candidate = setup;
            self.first_seen = now;
        }
        self.last_seen = now;
        return now.elapsedSince(self.first_seen) >= SETTLE_MS;
    }

    pub fn isPending(self: *const Watch) bool {
        return self.candidate != null;
    }
};

const testing = std.testing;

const DESK: SetupId = .{ .value = 1 };
const LAPTOP: SetupId = .{ .value = 2 };
const HALF_DOCKED: SetupId = .{ .value = 3 };

fn ticksAt(ms: u64) Ticks {
    return .{ .ms = 100_000 + ms };
}

test "other monitors count once they've stayed" {
    var watch: Watch = .{};
    try testing.expect(!watch.observe(LAPTOP, DESK, ticksAt(0)));
    try testing.expect(watch.isPending());
    try testing.expect(!watch.observe(LAPTOP, DESK, ticksAt(1000)));
    try testing.expect(watch.observe(LAPTOP, DESK, ticksAt(2000)));
    // Put off by a drag, it's still due.
    try testing.expect(watch.observe(LAPTOP, DESK, ticksAt(3000)));
    try testing.expect(!watch.observe(LAPTOP, LAPTOP, ticksAt(4000)));
    try testing.expect(!watch.isPending());
}

test "a dock coming up one monitor at a time switches once" {
    var watch: Watch = .{};
    try testing.expect(!watch.observe(HALF_DOCKED, LAPTOP, ticksAt(0)));
    try testing.expect(!watch.observe(HALF_DOCKED, LAPTOP, ticksAt(1000)));
    try testing.expect(!watch.observe(DESK, LAPTOP, ticksAt(2000)));
    try testing.expect(!watch.observe(DESK, LAPTOP, ticksAt(3000)));
    try testing.expect(watch.observe(DESK, LAPTOP, ticksAt(4000)));
}

test "a moment without monitors, or back on the old ones, starts the wait over" {
    var watch: Watch = .{};
    try testing.expect(!watch.observe(LAPTOP, DESK, ticksAt(0)));
    try testing.expect(!watch.observe(null, DESK, ticksAt(1000)));
    try testing.expect(!watch.isPending());
    try testing.expect(!watch.observe(LAPTOP, DESK, ticksAt(2000)));
    try testing.expect(!watch.observe(DESK, DESK, ticksAt(3000)));
    try testing.expect(!watch.observe(LAPTOP, DESK, ticksAt(4000)));
    try testing.expect(watch.observe(LAPTOP, DESK, ticksAt(6000)));
}

test "time asleep isn't time stayed" {
    var watch: Watch = .{};
    try testing.expect(!watch.observe(LAPTOP, DESK, ticksAt(0)));
    try testing.expect(!watch.observe(LAPTOP, DESK, ticksAt(60_000)));
    try testing.expect(watch.observe(LAPTOP, DESK, ticksAt(62_000)));
}

test "with no setup in use yet, the first monitors to stay are taken" {
    var watch: Watch = .{};
    try testing.expect(!watch.observe(null, null, ticksAt(0)));
    try testing.expect(!watch.observe(LAPTOP, null, ticksAt(1000)));
    try testing.expect(watch.observe(LAPTOP, null, ticksAt(3000)));
}
