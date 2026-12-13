//! The pointer's shape, set at once as WM_SETCURSOR asks.
const std = @import("std");
const win32 = @import("../win32.zig");
const cursor = @import("../cursor.zig");
const window_id = @import("../window_id.zig");

const Shape = cursor.Shape;
const WindowId = window_id.WindowId;

const CURSOR_IDS: std.EnumArray(Shape, win32.LPCSTR) = .init(.{
    .hand = win32.IDC_HAND,
    .crosshair = win32.IDC_CROSS,
    .move = win32.IDC_SIZEALL,
    .help = win32.IDC_HELP,
});

pub fn show(_: WindowId, shape: Shape) bool {
    // SetCursor(null) hides the cursor, so a failed load must fall back to the class cursor.
    const handle = win32.LoadCursorA(null, CURSOR_IDS.get(shape)) orelse return false;
    _ = win32.SetCursor(handle);
    return true;
}

pub fn reset(_: WindowId) void {}
