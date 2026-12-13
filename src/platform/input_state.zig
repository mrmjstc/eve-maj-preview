//! What the keyboard and pointer hold right now, read from the OS rather than from a window's events.
const builtin = @import("builtin");
const vk = @import("virtual_keys.zig");

const impl = switch (builtin.os.tag) {
    .windows => @import("windows/input_state.zig"),
    .linux => @import("x11/input_state.zig"),
    else => @compileError("Unsupported OS"),
};

/// `virtual_key` is a `virtual_keys.zig` code, mouse buttons included.
pub const isKeyDown = impl.isKeyDown;

/// MOD_* flags (`virtual_keys.zig`) for the modifiers held now.
pub const heldModifiers = impl.heldModifiers;

/// On the screen; null if the OS couldn't say.
pub const cursorPosition = impl.cursorPosition;

/// The longest gap between a double click's two presses.
pub const doubleClickMs = impl.doubleClickMs;

pub fn isCtrlDown() bool {
    return isKeyDown(vk.VK_CONTROL);
}

pub fn isShiftDown() bool {
    return isKeyDown(vk.VK_SHIFT);
}
