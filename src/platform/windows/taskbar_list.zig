//! Explorer's taskbar list, through win32.zig's COM wrapper.
const win32 = @import("win32.zig");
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
