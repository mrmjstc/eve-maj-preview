//! WindowId's questions and requests, answered by Win32.
const win32 = @import("../win32.zig");
const window_id = @import("../window_id.zig");
const focus_grant = @import("focus_grant.zig");

const WindowId = window_id.WindowId;

pub fn exists(window: WindowId) bool {
    return win32.isWindow(window.toHwnd());
}

pub fn isMinimized(window: WindowId) bool {
    return win32.isWindowIconic(window.toHwnd());
}

pub fn isMaximized(window: WindowId) bool {
    return win32.isWindowZoomed(window.toHwnd());
}

pub fn frameRect(window: WindowId) ?win32.RECT {
    var rect: win32.RECT = undefined;
    if (!win32.toBool(win32.GetWindowRect(window.toHwnd(), &rect))) return null;
    return rect;
}

pub fn clientSize(window: WindowId) ?win32.SIZE {
    var rect: win32.RECT = undefined;
    if (!win32.toBool(win32.GetClientRect(window.toHwnd(), &rect))) return null;
    return .{ .cx = win32.rectWidth(rect), .cy = win32.rectHeight(rect) };
}

pub fn requestClose(window: WindowId) !void {
    if (!win32.toBool(win32.PostMessageA(window.toHwnd(), win32.WM_CLOSE, 0, 0))) return error.CloseRequestFailed;
}

pub fn takeForeground(window: WindowId) !void {
    if (!focus_grant.setForegroundWindow(window.toHwnd())) return error.ForegroundRefused;
}

pub fn isOwn(window: WindowId) bool {
    return win32.isOwnProcessWindow(window.toHwnd());
}

pub fn isDesktopShell(window: WindowId) bool {
    return win32.isDesktopShellWindow(window.toHwnd());
}

pub fn foreground() ?WindowId {
    return .fromOptionalHwnd(win32.GetForegroundWindow());
}
