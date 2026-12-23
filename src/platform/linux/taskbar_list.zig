//! No taskbar list: a Linux desktop's panel decides its own stacking.
const window_id = @import("../window_id.zig");

const WindowId = window_id.WindowId;

pub const IS_SUPPORTED = false;

pub const TaskbarList = struct {
    pub fn init() !TaskbarList {
        return error.Unsupported;
    }

    pub fn deinit(_: *TaskbarList) void {}

    pub fn markFullscreen(_: *const TaskbarList, _: WindowId, _: bool) !void {
        return error.Unsupported;
    }
};

pub fn setPeekBlocked(_: WindowId, _: bool) !void {
    return error.Unsupported;
}
