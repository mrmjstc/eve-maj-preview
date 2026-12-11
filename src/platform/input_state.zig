//! What the keyboard and pointer hold right now, read from the OS rather than from a window's events.
const win32 = @import("win32.zig");
const vk = @import("virtual_keys.zig");
const window_event = @import("window_event.zig");

const Point = window_event.Point;

/// `virtual_key` is a `virtual_keys.zig` code, mouse buttons included.
pub fn isKeyDown(virtual_key: u32) bool {
    return win32.isKeyDown(@intCast(virtual_key));
}

pub fn isCtrlDown() bool {
    return isKeyDown(vk.VK_CONTROL);
}

pub fn isShiftDown() bool {
    return isKeyDown(vk.VK_SHIFT);
}

/// MOD_* flags (`virtual_keys.zig`) for the modifiers held now.
pub fn heldModifiers() u32 {
    var modifiers: u32 = 0;
    if (win32.isCtrlPressed()) modifiers |= vk.MOD_CONTROL;
    if (win32.isAltPressed()) modifiers |= vk.MOD_ALT;
    if (win32.isShiftPressed()) modifiers |= vk.MOD_SHIFT;
    if (win32.isWinPressed()) modifiers |= vk.MOD_WIN;
    return modifiers;
}

/// On the screen; null if the OS couldn't say.
pub fn cursorPosition() ?Point {
    var point: win32.POINT = undefined;
    if (!win32.toBool(win32.GetCursorPos(&point))) return null;
    return .{ .x = point.x, .y = point.y };
}

/// The longest gap between a double click's two presses.
pub fn doubleClickMs() u32 {
    return win32.GetDoubleClickTime();
}
