//! Copying text to the system clipboard and reading text from it: Win32's clipboard on Windows, the X CLIPBOARD selection on Linux, the general pasteboard on macOS.
const std = @import("std");
const builtin = @import("builtin");

const impl = switch (builtin.target.os.tag) {
    .windows => @import("windows/clipboard.zig"),
    .linux => @import("x11/clipboard.zig"),
    .macos => @import("macos/clipboard.zig"),
    else => @compileError("Unsupported OS"),
};

/// Whether the clipboard now holds `content`, which must be valid UTF-8; doesn't log.
pub fn setText(content: []const u8) bool {
    return impl.setText(content);
}

/// Owned by the caller, or null if the clipboard holds no text or can't be read; main thread only on Linux.
pub fn readText(allocator: std.mem.Allocator) ?[]u8 {
    return impl.readText(allocator);
}
