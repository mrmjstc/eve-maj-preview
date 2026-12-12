//! Folder and file pickers: Windows' own dialogs, or the desktop's on Linux (kdialog or zenity).
const std = @import("std");
const builtin = @import("builtin");
const win32 = @import("win32.zig");
const xlib = @import("x11/xlib.zig");
const linux_picker = @import("linux/file_picker.zig");

/// The window a picker stays above, even when it's topmost.
pub const Owner = if (builtin.os.tag == .windows) ?win32.HWND else ?xlib.Window;

/// Whether a picker can be shown: always on Windows, and on Linux once kdialog or zenity is installed.
pub fn isAvailable() bool {
    if (builtin.os.tag != .windows) return linux_picker.isAvailable();
    return true;
}

/// Caller frees the result, null if cancelled; blocks until the picker closes and doesn't log.
pub fn showFolder(allocator: std.mem.Allocator, io: std.Io, title: []const u8, owner: Owner) !?[]const u8 {
    if (builtin.os.tag != .windows) return linux_picker.show(allocator, io, .{ .title = title, .owner = owner });
    return win32.showFolderPicker(allocator, title, owner);
}

/// As showFolder, restricted to `filter_spec` (e.g. "*.wav;*.mp3") and opened in `start_folder` when it exists.
pub fn showFile(allocator: std.mem.Allocator, io: std.Io, title: []const u8, filter_name: []const u8, filter_spec: []const u8, start_folder: ?[]const u8, owner: Owner) !?[]const u8 {
    if (builtin.os.tag != .windows) return linux_picker.show(allocator, io, .{
        .title = title,
        .filter = .{ .name = filter_name, .spec = filter_spec },
        .start_folder = start_folder,
        .owner = owner,
    });
    return win32.showFilePicker(allocator, title, filter_name, filter_spec, start_folder, owner);
}
