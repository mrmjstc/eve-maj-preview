//! What the keyboard and pointer hold right now, as Win32 reports it.
const win32 = @import("../win32.zig");
const vk = @import("../virtual_keys.zig");
const window_event = @import("../window_event.zig");

const Point = window_event.Point;

pub fn isKeyDown(virtual_key: u32) bool {
    return win32.isKeyDown(@intCast(virtual_key));
}

pub fn heldModifiers() u32 {
    var modifiers: u32 = 0;
    if (win32.isCtrlPressed()) modifiers |= vk.MOD_CONTROL;
    if (win32.isAltPressed()) modifiers |= vk.MOD_ALT;
    if (win32.isShiftPressed()) modifiers |= vk.MOD_SHIFT;
    if (win32.isWinPressed()) modifiers |= vk.MOD_WIN;
    return modifiers;
}

pub fn cursorPosition() ?Point {
    var point: win32.POINT = undefined;
    if (!win32.toBool(win32.GetCursorPos(&point))) return null;
    return .{ .x = point.x, .y = point.y };
}

pub fn doubleClickMs() u32 {
    return win32.GetDoubleClickTime();
}
