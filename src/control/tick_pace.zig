//! When the tick runs at the scan interval and when it idles, and how long activity keeps it fast; no I/O.
const std = @import("std");

/// Long enough to catch a lagging client's minimize event, measured arriving up to 220 ms late, and CPU Priority's settle.
pub const AWAKE_MS: u64 = 2000;

pub const Activity = struct {
    has_windows: bool,
    /// Something keeps changing without an event to say so, such as a flashing alert or the open configuration window.
    is_busy: bool,
    /// Woken less than AWAKE_MS ago.
    is_awake: bool,
};

pub fn intervalFor(activity: Activity, fast_ms: u32, idle_ms: u32) u32 {
    if (activity.is_busy) return fast_ms;
    if (activity.has_windows and activity.is_awake) return fast_ms;
    return idle_ms;
}

const testing = std.testing;

const FAST_MS = 50;
const IDLE_MS = 1000;

test "the tick idles once nothing has happened for a while" {
    try testing.expectEqual(IDLE_MS, intervalFor(.{ .has_windows = true, .is_busy = false, .is_awake = false }, FAST_MS, IDLE_MS));
    try testing.expectEqual(FAST_MS, intervalFor(.{ .has_windows = true, .is_busy = false, .is_awake = true }, FAST_MS, IDLE_MS));
}

test "with no windows only a busy app ticks fast" {
    try testing.expectEqual(IDLE_MS, intervalFor(.{ .has_windows = false, .is_busy = false, .is_awake = true }, FAST_MS, IDLE_MS));
    try testing.expectEqual(FAST_MS, intervalFor(.{ .has_windows = false, .is_busy = true, .is_awake = false }, FAST_MS, IDLE_MS));
}
