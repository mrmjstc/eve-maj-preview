//! Telling the taskbar which windows are fullscreen, so it goes behind them: Explorer's ITaskbarList2; Linux desktops have no counterpart.
const builtin = @import("builtin");
const window_id = @import("window_id.zig");

const WindowId = window_id.WindowId;

const impl = switch (builtin.target.os.tag) {
    .windows => @import("windows/taskbar_list.zig"),
    .linux => @import("linux/taskbar_list.zig"),
    else => @compileError("Unsupported OS"),
};

/// Whether TaskbarList.init can succeed; the setting is hidden where it can't.
pub const IS_SUPPORTED: bool = impl.IS_SUPPORTED;

pub const TaskbarList = struct {
    impl: impl.TaskbarList,

    /// Doesn't log.
    pub fn init() !TaskbarList {
        return .{ .impl = try .init() };
    }

    pub fn deinit(self: *TaskbarList) void {
        self.impl.deinit();
    }

    /// While a marked window is active, the taskbar goes behind it, whatever its size; doesn't log.
    pub fn markFullscreen(self: *const TaskbarList, window: WindowId, is_fullscreen: bool) !void {
        try self.impl.markFullscreen(window, is_fullscreen);
    }
};
