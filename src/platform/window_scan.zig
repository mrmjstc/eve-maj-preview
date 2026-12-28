//! Finding client windows on either OS: walking the top-level windows, what each one is, and hearing when one is renamed, minimized or closed.
const std = @import("std");
const builtin = @import("builtin");
const window_id = @import("window_id.zig");

const WindowId = window_id.WindowId;

const impl = switch (builtin.target.os.tag) {
    .windows => @import("windows/window_scan.zig"),
    .linux => @import("x11/window_scan.zig"),
    .macos => @import("macos/window_scan.zig"),
    else => @compileError("Unsupported OS"),
};

/// Whether windows have a class name to match filters by; X11 shows a Wine window's program, not its Windows class.
pub const HAS_CLASS_NAMES = impl.HAS_CLASS_NAMES;
/// How the EVE client's executable path ends; on Linux it's the Windows client, run by Wine.
pub const EVE_EXECUTABLE_NAME: []const u8 = impl.EVE_EXECUTABLE_NAME;
pub const MAX_CLASS_NAME_LENGTH = impl.MAX_CLASS_NAME_LENGTH;
pub const MAX_PATH_LENGTH = impl.MAX_PATH_LENGTH;
pub const MAX_DISPLAY_TITLE_LENGTH = impl.MAX_DISPLAY_TITLE_LENGTH;

/// Hears one process's windows being renamed, minimized or closed, through setReports' functions.
pub const ProcessWatch = struct {
    impl: impl.ProcessWatch,

    pub fn open(window: WindowId, process_id: u32) ProcessWatch {
        return .{ .impl = .open(window, process_id) };
    }

    pub fn close(self: ProcessWatch) void {
        self.impl.close();
    }

    /// False leaves the caller to re-read titles itself.
    pub fn hearsRenames(self: ProcessWatch) bool {
        return self.impl.hearsRenames();
    }

    pub fn hearsDestroys(self: ProcessWatch) bool {
        return self.impl.hearsDestroys();
    }

    pub fn hearsMinimizes(self: ProcessWatch) bool {
        return self.impl.hearsMinimizes();
    }
};

/// Where a ProcessWatch reports, each with the window it's about.
pub const Reports = struct {
    renamed: *const fn (WindowId) void,
    minimized: *const fn (WindowId) void,
    destroyed: *const fn (WindowId) void,
};

/// Null stops reporting; main thread only.
pub fn setReports(reports: ?Reports) void {
    impl.setReports(reports);
}

/// Each top-level window, front to back where the OS can say; `visit` gets `context` and the window.
pub fn forEachTopLevel(context: *anyopaque, visit: *const fn (*anyopaque, WindowId) void) !void {
    return impl.forEachTopLevel(context, visit);
}

pub fn isShown(window: WindowId) bool {
    return impl.isShown(window);
}

/// Null if it couldn't be read.
pub fn className(window: WindowId, buffer: *[MAX_CLASS_NAME_LENGTH:0]u8) ?[]const u8 {
    return impl.className(window, buffer);
}

/// 0 if it can't be told.
pub fn processId(window: WindowId) u32 {
    return impl.processId(window);
}

/// Null if the process can't be queried.
pub fn executablePath(process_id: u32, buffer: *[MAX_PATH_LENGTH:0]u8) ?[]const u8 {
    return impl.executablePath(process_id, buffer);
}

/// Null for a window without one.
pub fn title(window: WindowId, buffer: []u8) ?[]const u8 {
    return impl.title(window, buffer);
}

/// The title as UTF-8, for the user to read; null if there's none or it can't be read as UTF-8.
pub fn displayTitle(window: WindowId, buffer: *[MAX_DISPLAY_TITLE_LENGTH]u8) ?[]const u8 {
    return impl.displayTitle(window, buffer);
}

/// UTC Unix seconds; null if the process can't be queried.
pub fn processStartSeconds(process_id: u32) ?i64 {
    return impl.processStartSeconds(process_id);
}

/// The program's file name without its folder, borrowing from `buffer`; null if the process can't be queried.
pub fn executableName(window: WindowId, buffer: *[MAX_PATH_LENGTH:0]u8) ?[]const u8 {
    const process_id = processId(window);
    if (process_id == 0) return null;
    const path = executablePath(process_id, buffer) orelse return null;
    // A Wine program's is a Windows path, with backslashes even on Linux.
    const name_start = if (std.mem.findLastAny(u8, path, "/\\")) |separator_index| separator_index + 1 else 0;
    return path[name_start..];
}
