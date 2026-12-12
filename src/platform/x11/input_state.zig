//! What the keyboard and pointer hold right now, as the X server reports it.
const xlib = @import("xlib.zig");
const keysyms = @import("keysyms.zig");
const pointer = @import("pointer.zig");
const vk = @import("../virtual_keys.zig");
const window_event = @import("../window_event.zig");

const Point = window_event.Point;

/// X11 has no system setting for it; GTK's default.
const DOUBLE_CLICK_MS = 400;

pub fn isKeyDown(virtual_key: u32) bool {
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

pub fn heldModifiers() u32 {
    const state = pointer.query() orelse return 0;
    var modifiers: u32 = 0;
    if (state.mask & xlib.ControlMask != 0) modifiers |= vk.MOD_CONTROL;
    if (state.mask & xlib.Mod1Mask != 0) modifiers |= vk.MOD_ALT;
    if (state.mask & xlib.ShiftMask != 0) modifiers |= vk.MOD_SHIFT;
    if (state.mask & xlib.Mod4Mask != 0) modifiers |= vk.MOD_WIN;
    return modifiers;
}

pub fn cursorPosition() ?Point {
    const state = pointer.query() orelse return null;
    return .{ .x = state.x, .y = state.y };
}

pub fn doubleClickMs() u32 {
    return DOUBLE_CLICK_MS;
}
