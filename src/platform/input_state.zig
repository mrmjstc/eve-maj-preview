//! What the keyboard and pointer hold right now, read from the OS rather than from a window's events.
const builtin = @import("builtin");
const win32 = @import("win32.zig");
const vk = @import("virtual_keys.zig");
const window_event = @import("window_event.zig");
const keysyms = @import("x11/keysyms.zig");
const pointer = @import("x11/pointer.zig");
const xlib = @import("x11/xlib.zig");

const Point = window_event.Point;

/// X11 has no system setting for it; GTK's default.
const X11_DOUBLE_CLICK_MS = 400;

/// `virtual_key` is a `virtual_keys.zig` code, mouse buttons included.
pub fn isKeyDown(virtual_key: u32) bool {
    if (builtin.os.tag == .windows) return win32.isKeyDown(@intCast(virtual_key));
    const mask: c_uint = switch (virtual_key) {
        vk.VK_LBUTTON => xlib.Button1Mask,
        vk.VK_MBUTTON => xlib.Button2Mask,
        vk.VK_RBUTTON => xlib.Button3Mask,
        vk.VK_SHIFT => xlib.ShiftMask,
        vk.VK_CONTROL => xlib.ControlMask,
        vk.VK_MENU => xlib.Mod1Mask,
        vk.VK_LWIN, vk.VK_RWIN => xlib.Mod4Mask,
        else => return pointer.isKeysymDown(keysyms.forVk(virtual_key) orelse return false),
    };
    const state = pointer.query() orelse return false;
    return state.mask & mask != 0;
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
    if (builtin.os.tag != .windows) {
        const state = pointer.query() orelse return 0;
        if (state.mask & xlib.ControlMask != 0) modifiers |= vk.MOD_CONTROL;
        if (state.mask & xlib.Mod1Mask != 0) modifiers |= vk.MOD_ALT;
        if (state.mask & xlib.ShiftMask != 0) modifiers |= vk.MOD_SHIFT;
        if (state.mask & xlib.Mod4Mask != 0) modifiers |= vk.MOD_WIN;
        return modifiers;
    }
    if (win32.isCtrlPressed()) modifiers |= vk.MOD_CONTROL;
    if (win32.isAltPressed()) modifiers |= vk.MOD_ALT;
    if (win32.isShiftPressed()) modifiers |= vk.MOD_SHIFT;
    if (win32.isWinPressed()) modifiers |= vk.MOD_WIN;
    return modifiers;
}

/// On the screen; null if the OS couldn't say.
pub fn cursorPosition() ?Point {
    if (builtin.os.tag != .windows) {
        const state = pointer.query() orelse return null;
        return .{ .x = state.x, .y = state.y };
    }
    var point: win32.POINT = undefined;
    if (!win32.toBool(win32.GetCursorPos(&point))) return null;
    return .{ .x = point.x, .y = point.y };
}

/// The longest gap between a double click's two presses.
pub fn doubleClickMs() u32 {
    if (builtin.os.tag != .windows) return X11_DOUBLE_CLICK_MS;
    return win32.GetDoubleClickTime();
}
