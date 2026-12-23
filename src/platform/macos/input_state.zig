//! What the keyboard and pointer hold right now, as the window server reports it.
const key_codes = @import("key_codes.zig");
const native = @import("native.zig");
const vk = @import("../virtual_keys.zig");
const geometry = @import("../../util/geometry.zig");

pub fn isKeyDown(virtual_key: u32) bool {
    return switch (virtual_key) {
        vk.VK_LBUTTON => native.maj_button_is_down(0),
        vk.VK_RBUTTON => native.maj_button_is_down(1),
        vk.VK_MBUTTON => native.maj_button_is_down(2),
        vk.VK_XBUTTON1 => native.maj_button_is_down(3),
        vk.VK_XBUTTON2 => native.maj_button_is_down(4),
        vk.VK_SHIFT => heldModifiers() & vk.MOD_SHIFT != 0,
        vk.VK_CONTROL => heldModifiers() & vk.MOD_CONTROL != 0,
        vk.VK_MENU => heldModifiers() & vk.MOD_ALT != 0,
        else => native.maj_key_is_down(key_codes.codeFor(virtual_key) orelse return false),
    };
}

pub fn heldModifiers() u32 {
    return native.maj_held_modifiers();
}

pub fn cursorPosition() ?geometry.Point {
    var point: geometry.Point = undefined;
    return if (native.maj_cursor_position(&point)) point else null;
}

pub fn doubleClickMs() u32 {
    return native.maj_double_click_ms();
}
