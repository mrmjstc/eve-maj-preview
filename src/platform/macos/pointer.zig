//! macOS's pointer grab, which it needs none of: a drag's events keep coming to the window it started in.
const window_id = @import("../window_id.zig");

pub fn grab(_: window_id.OwnWindow) bool {
    return true;
}

pub fn ungrab() void {}
