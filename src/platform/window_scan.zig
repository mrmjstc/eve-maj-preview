//! Finding client windows on either OS: walking the top-level windows, what each one is, and hearing when one is renamed, minimized or closed.
const std = @import("std");
const builtin = @import("builtin");
const window_id = @import("window_id.zig");

const WindowId = window_id.WindowId;

const impl = switch (builtin.os.tag) {
    .windows => @import("windows/window_scan.zig"),
    .linux => @import("x11/window_scan.zig"),
    else => @compileError("Unsupported OS"),
};

/// Whether windows have a class name to match filters by; X11 shows a Wine window's program, not its Windows class.
pub const HAS_CLASS_NAMES = impl.HAS_CLASS_NAMES;
pub const MAX_CLASS_NAME_LENGTH = impl.MAX_CLASS_NAME_LENGTH;
pub const MAX_PATH_LENGTH = impl.MAX_PATH_LENGTH;
pub const MAX_DISPLAY_TITLE_LENGTH = impl.MAX_DISPLAY_TITLE_LENGTH;

/// Null stops reporting; main thread only.
pub const setReports = impl.setReports;
/// Each top-level window, front to back where the OS can say; `visit` gets `context` and the window.
pub const forEachTopLevel = impl.forEachTopLevel;
pub const isShown = impl.isShown;
/// Null if it couldn't be read.
pub const className = impl.className;
pub const processId = impl.processId;
/// Null if the process can't be queried.
pub const executablePath = impl.executablePath;
/// error.MissingWindowTitle for a window without one.
pub const title = impl.title;
/// The title as UTF-8, for the user to read; null if there's none or it can't be read as UTF-8.
pub const displayTitle = impl.displayTitle;
/// UTC Unix seconds; null if the process can't be queried.
pub const processStartSeconds = impl.processStartSeconds;

/// Hears one process's windows being renamed, minimized or closed, through setReports' functions.
pub const ProcessWatch = impl.ProcessWatch;

/// Where a ProcessWatch reports, each with the window it's about.
pub const Reports = struct {
    renamed: *const fn (WindowId) void,
    minimized: *const fn (WindowId) void,
    destroyed: *const fn (WindowId) void,
};

/// The program's file name without its folder, borrowing from `buffer`; null if the process can't be queried.
pub fn executableName(window: WindowId, buffer: *[MAX_PATH_LENGTH:0]u8) ?[]const u8 {
    const process_id = processId(window);
    if (process_id == 0) return null;
    const path = executablePath(process_id, buffer) orelse return null;
    // A Wine program's is a Windows path, with backslashes even on Linux.
    const name_start = if (std.mem.findLastAny(u8, path, "/\\")) |separator_index| separator_index + 1 else 0;
    return path[name_start..];
}
