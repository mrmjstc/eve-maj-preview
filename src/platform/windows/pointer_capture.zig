//! Windows' pointer capture, which sends a window the mouse's input until released.
const win32 = @import("win32.zig");
const handles = @import("handles.zig");
const window_id = @import("../window_id.zig");

/// SetCapture can't be refused, as it returns the previous capture rather than a result.
pub fn grab(window: window_id.OwnWindow) bool {
    _ = win32.SetCapture(handles.hwndOf(window.windowId()));
    return true;
}

pub fn ungrab() void {
    _ = win32.ReleaseCapture();
}
