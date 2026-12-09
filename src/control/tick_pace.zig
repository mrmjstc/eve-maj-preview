//! When the tick runs at the scan interval and when it idles: what counts as activity, and how long it keeps the tick fast; no I/O.
const std = @import("std");
const win32 = @import("../platform/win32.zig");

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

/// Input, hotkeys and the app's own posted messages; never the tick's timer, or what a tick's own drawing posts.
pub fn isWakingMessage(msg: win32.UINT) bool {
    return switch (msg) {
        win32.WM_NCMOUSEMOVE...win32.WM_NCXBUTTONDBLCLK,
        win32.WM_KEYDOWN...win32.WM_KEYLAST,
        win32.WM_MOUSEMOVE...win32.WM_MOUSELAST,
        win32.WM_MOUSEHOVER...win32.WM_MOUSELEAVE,
        win32.WM_HOTKEY,
        win32.WM_COMMAND,
        win32.WM_USER...win32.WM_APP_LAST,
        => true,
        else => false,
    };
}

/// The cursor moving, entering or leaving, as opposed to a click or key.
pub fn isPointerMove(msg: win32.UINT) bool {
    return switch (msg) {
        win32.WM_NCMOUSEMOVE,
        win32.WM_MOUSEMOVE,
        win32.WM_MOUSEHOVER...win32.WM_MOUSELEAVE,
        => true,
        else => false,
    };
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

test "input and app messages wake the tick, but timers and paints don't" {
    try testing.expect(isWakingMessage(win32.WM_MOUSEMOVE));
    try testing.expect(isWakingMessage(win32.WM_MOUSELEAVE));
    try testing.expect(isWakingMessage(win32.WM_HOTKEY));
    try testing.expect(isWakingMessage(win32.WM_APP + 23));
    try testing.expect(!isWakingMessage(win32.WM_TIMER));
    try testing.expect(!isWakingMessage(win32.WM_PAINT));
    try testing.expect(!isWakingMessage(win32.WM_APP_LAST + 1));
}

test "moves and hovers are pointer moves, but clicks and keys aren't" {
    try testing.expect(isPointerMove(win32.WM_MOUSEMOVE));
    try testing.expect(isPointerMove(win32.WM_NCMOUSEMOVE));
    try testing.expect(isPointerMove(win32.WM_MOUSELEAVE));
    try testing.expect(!isPointerMove(win32.WM_LBUTTONDOWN));
    try testing.expect(!isPointerMove(win32.WM_KEYDOWN));
}
