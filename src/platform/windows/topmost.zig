//! Keeps the settings window above the app's own topmost windows while it's open with Always on Top, and a panel set to stay above the thumbnails and other panels above those, as they raise themselves.
const win32 = @import("win32.zig");

/// The settings window while it's open and Always on Top; main thread only.
var g_ceiling: ?win32.HWND = null;
/// The panel kept above the thumbnails and other panels while it's on top; main thread only.
var g_front: ?win32.HWND = null;

/// Null once the window closes or Always on Top is turned off.
pub fn setCeiling(hwnd: ?win32.HWND) void {
    g_ceiling = hwnd;
}

pub fn setFront(hwnd: win32.HWND) void {
    g_front = hwnd;
}

/// Once the panel closes or stops being kept there; nothing if another has taken its place.
pub fn dropFront(hwnd: win32.HWND) void {
    if (g_front == hwnd) g_front = null;
}

/// Call after a window meant to be seen over everything but the settings window, such as a menu, went to the top of the topmost band.
pub fn restoreCeiling() void {
    raise(g_ceiling orelse return);
}

/// Call after a thumbnail or panel went to the top of the topmost band; the order among them stays as it was.
pub fn restoreFront() void {
    if (g_front) |hwnd| raise(hwnd);
    restoreCeiling();
}

/// ShowWindow for a hidden panel, which Windows shows at the top of the band.
pub fn show(hwnd: win32.HWND, show_command: c_int) void {
    _ = win32.ShowWindow(hwnd, show_command);
    if (show_command != win32.SW_HIDE) restoreFront();
}

fn raise(hwnd: win32.HWND) void {
    _ = win32.SetWindowPos(hwnd, win32.HWND_TOPMOST, 0, 0, 0, 0, win32.SWP_NOMOVE | win32.SWP_NOSIZE | win32.SWP_NOACTIVATE);
}
