//! What keys type on the user's keyboard layout, for naming keys and reading typed ones: read from the OS on Windows and macOS; X11 names keys by the US layout.
const builtin = @import("builtin");

const impl = switch (builtin.target.os.tag) {
    .windows => @import("windows/keyboard_layout.zig"),
    .linux => @import("x11/keyboard_layout.zig"),
    .macos => @import("macos/keyboard_layout.zig"),
    else => @compileError("Unsupported OS"),
};

/// The character `vk_code` types on this thread's layout, without Shift; null where the layout isn't read.
pub fn typedCharacter(vk_code: u32) ?u32 {
    return impl.typedCharacter(vk_code);
}

/// The key typing `character` alone or with Shift; null for none, one needing Ctrl or Alt, or where the layout isn't read.
pub fn keyTyping(character: u21) ?u32 {
    return impl.keyTyping(character);
}
