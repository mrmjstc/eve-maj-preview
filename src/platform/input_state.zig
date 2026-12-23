//! What the keyboard and pointer hold right now, read from the OS rather than from a window's events.
const builtin = @import("builtin");
const vk = @import("virtual_keys.zig");
const geometry = @import("../util/geometry.zig");

const impl = switch (builtin.target.os.tag) {
    .windows => @import("windows/input_state.zig"),
    .linux => @import("x11/input_state.zig"),
    .macos => @import("macos/input_state.zig"),
    else => @compileError("Unsupported OS"),
};

/// `virtual_key` is a `virtual_keys.zig` code, mouse buttons included.
pub fn isKeyDown(virtual_key: u32) bool {
    return impl.isKeyDown(virtual_key);
}

/// MOD_* flags (`virtual_keys.zig`) for the modifiers held now.
pub fn heldModifiers() u32 {
    return impl.heldModifiers();
}

/// On the screen; null if the OS couldn't say.
pub fn cursorPosition() ?geometry.Point {
    return impl.cursorPosition();
}

/// The longest gap between a double click's two presses.
pub fn doubleClickMs() u32 {
    return impl.doubleClickMs();
}

pub fn isCtrlDown() bool {
    return isKeyDown(vk.VK_CONTROL);
}

pub fn isShiftDown() bool {
    return isKeyDown(vk.VK_SHIFT);
}
