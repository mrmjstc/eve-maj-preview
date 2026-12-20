//! Windows' side of hiding the app's windows from screen capture, through their display affinity.
const win32 = @import("win32.zig");
const log = @import("../../log.zig");

const slog = log.Scoped("screen_capture");

pub const IS_SUPPORTED = true;

/// Main thread only, where the app makes all its windows.
var g_is_hidden = false;
/// So a Windows too old for it warns once, not for every window.
var g_has_warned = false;

pub fn setHidden(is_hidden: bool) void {
    if (is_hidden == g_is_hidden) return;
    g_is_hidden = is_hidden;
    slog.info("Screen capture {s} the app's windows", .{if (is_hidden) "now leaves out" else "shows"});
    _ = win32.EnumThreadWindows(win32.GetCurrentThreadId(), applyToWindow, 0);
}

/// For each backend that makes a top-level window, before it's shown.
pub fn follow(hwnd: win32.HWND) void {
    if (g_is_hidden) apply(hwnd);
}

fn applyToWindow(hwnd: win32.HWND, lParam: win32.LPARAM) callconv(.c) win32.BOOL {
    _ = lParam;
    apply(hwnd);
    return win32.TRUE;
}

fn apply(hwnd: win32.HWND) void {
    const affinity = if (g_is_hidden) win32.WDA_EXCLUDEFROMCAPTURE else win32.WDA_NONE;
    if (win32.SetWindowDisplayAffinity(hwnd, affinity) != 0 or g_has_warned) return;
    g_has_warned = true;
    slog.warn("Failed to hide a window from screen capture, which needs Windows 10 version 2004 or later: error {d}", .{win32.GetLastError()});
}
