//! Which window messages wake the tick on Windows; no I/O.
const std = @import("std");
const win32 = @import("../../platform/windows/win32.zig");

/// Input, hotkeys and the app's own posted messages; never the tick's timer, or what a tick's own drawing posts.
pub fn isWaking(msg: win32.UINT) bool {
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

test "input and app messages wake the tick, but timers and paints don't" {
    try testing.expect(isWaking(win32.WM_MOUSEMOVE));
    try testing.expect(isWaking(win32.WM_MOUSELEAVE));
    try testing.expect(isWaking(win32.WM_HOTKEY));
    try testing.expect(isWaking(win32.WM_APP + 23));
    try testing.expect(!isWaking(win32.WM_TIMER));
    try testing.expect(!isWaking(win32.WM_PAINT));
    try testing.expect(!isWaking(win32.WM_APP_LAST + 1));
}

test "every pointer move also wakes the tick, as main_windows.zig's message loop relies on" {
    for (0..win32.WM_APP_LAST + 1) |msg| {
        if (isPointerMove(@intCast(msg))) try testing.expect(isWaking(@intCast(msg)));
    }
}

test "moves and hovers are pointer moves, but clicks and keys aren't" {
    try testing.expect(isPointerMove(win32.WM_MOUSEMOVE));
    try testing.expect(isPointerMove(win32.WM_NCMOUSEMOVE));
    try testing.expect(isPointerMove(win32.WM_MOUSELEAVE));
    try testing.expect(!isPointerMove(win32.WM_LBUTTONDOWN));
    try testing.expect(!isPointerMove(win32.WM_KEYDOWN));
}
