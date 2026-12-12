//! Copying text to the system clipboard and reading text from it: Win32's clipboard on Windows, the X CLIPBOARD selection on Linux.
const std = @import("std");
const builtin = @import("builtin");
const win32 = @import("win32.zig");
const x11_clipboard = @import("x11/clipboard.zig");

/// Whether the clipboard now holds `content`; doesn't log.
pub fn setText(content: []const u8) bool {
    if (builtin.os.tag != .windows) return x11_clipboard.setText(content);
    return win32.setClipboardText(content);
}

/// Owned by the caller; null if the clipboard holds no text. Main thread only on Linux, where it waits for the app that copied it.
pub fn readText(allocator: std.mem.Allocator) ?[]u8 {
    if (builtin.os.tag != .windows) return x11_clipboard.readText(allocator);
    return win32.getClipboardText(allocator);
}
