//! Windows' pointer capture, which sends a window the mouse's input until released.
const win32 = @import("../win32.zig");

/// SetCapture can't be refused, as it returns the previous capture rather than a result.
pub fn grab(window: win32.HWND) bool {
    _ = win32.SetCapture(window);
    return true;
}

pub fn ungrab() void {
    _ = win32.ReleaseCapture();
}
