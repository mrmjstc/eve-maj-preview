//! Explorer's taskbar list, through win32.zig's COM wrapper, and DWM's say over peeking.
const win32 = @import("win32.zig");
const os_error = @import("os_error.zig");
const handles = @import("handles.zig");
const window_id = @import("../window_id.zig");

const WindowId = window_id.WindowId;

pub const IS_SUPPORTED = true;

pub const TaskbarList = struct {
    list: win32.TaskbarList,

    pub fn init() !TaskbarList {
        return .{ .list = try .init() };
    }

    pub fn deinit(self: *TaskbarList) void {
        self.list.deinit();
    }

    pub fn markFullscreen(self: *const TaskbarList, window: WindowId, is_fullscreen: bool) !void {
        try self.list.markFullscreen(handles.hwndOf(window), is_fullscreen);
    }
};

pub fn setPeekBlocked(window: WindowId, is_blocked: bool) !void {
    const value: win32.BOOL = if (is_blocked) win32.TRUE else win32.FALSE;
    try os_error.check(.err, win32.DwmSetWindowAttribute(handles.hwndOf(window), win32.DWMWA_DISALLOW_PEEK, &value, @sizeOf(win32.BOOL)), error.SetPeekFailed);
}
