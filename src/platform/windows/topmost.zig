//! Keeps the settings window above the app's own topmost windows while it's open with Always on Top, as they raise themselves.
const win32 = @import("../win32.zig");

/// The settings window while it's open and Always on Top; main thread only.
var g_ceiling: ?win32.HWND = null;

/// Null once the window closes or Always on Top is turned off.
pub fn setCeiling(hwnd: ?win32.HWND) void {
    g_ceiling = hwnd;
}

/// Call after one of the app's windows went to the top of the topmost band; the order among them stays as it was.
pub fn restoreCeiling() void {
    const ceiling = g_ceiling orelse return;
    _ = win32.SetWindowPos(ceiling, win32.HWND_TOPMOST, 0, 0, 0, 0, win32.SWP_NOMOVE | win32.SWP_NOSIZE | win32.SWP_NOACTIVATE);
}

/// ShowWindow for one of the app's hidden topmost windows, which Windows shows at the top of the band.
pub fn show(hwnd: win32.HWND, show_command: c_int) void {
    _ = win32.ShowWindow(hwnd, show_command);
    if (show_command != win32.SW_HIDE) restoreCeiling();
}
