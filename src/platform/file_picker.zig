//! Folder and file pickers: Windows' own dialogs, or the desktop's on Linux (kdialog or zenity).
const std = @import("std");
const builtin = @import("builtin");
const window_id = @import("window_id.zig");

const impl = switch (builtin.target.os.tag) {
    .windows => @import("windows/file_picker.zig"),
    .linux => @import("linux/file_picker.zig"),
    else => @compileError("Unsupported OS"),
};

pub const Request = struct {
    /// Borrowed for the call.
    title: []const u8,
    /// Null picks a folder.
    filter: ?Filter = null,
    /// Where the picker opens, when it exists, borrowed for the call; null for the picker's own choice.
    start_folder: ?[]const u8 = null,
    /// The window the picker stays above, even when it's topmost, as DialogWindow.pickerOwner gives it.
    owner: ?window_id.WindowId = null,
};

pub const Filter = struct {
    /// Borrowed for the call.
    name: []const u8,
    /// e.g. "*.wav;*.mp3"; borrowed for the call.
    spec: []const u8,
};

/// Always on Windows; on Linux, once kdialog or zenity is installed.
pub fn isAvailable() bool {
    return impl.isAvailable();
}

/// Caller frees the result, null if cancelled; blocks until the picker closes and doesn't log.
pub fn show(allocator: std.mem.Allocator, io: std.Io, request: Request) !?[]const u8 {
    return impl.show(allocator, io, request);
}
