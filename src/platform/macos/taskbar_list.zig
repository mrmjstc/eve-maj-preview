//! No taskbar list: macOS's Dock has no fullscreen marking or window peeking.
const taskbar_list = @import("../linux/taskbar_list.zig");

pub const IS_SUPPORTED = taskbar_list.IS_SUPPORTED;
pub const TaskbarList = taskbar_list.TaskbarList;
pub const setPeekBlocked = taskbar_list.setPeekBlocked;
