//! Another app's top-level window as shared code holds it, an HWND on Windows and an X11 Window on Linux, and what shared code asks of it.
const std = @import("std");
const builtin = @import("builtin");
const win32 = @import("win32.zig");
const focus_grant = @import("windows/focus_grant.zig");
const x11_connection = @import("x11/connection.zig");
const window_manager = @import("x11/window_manager.zig");
const displays = @import("x11/displays.zig");

/// A plain value, so it compares, hashes and copies like an integer; never 0 for a real window.
pub const WindowId = enum(usize) {
    _,

    pub fn fromHwnd(hwnd: win32.HWND) WindowId {
        return @fromBackingInt(@intFromPtr(hwnd));
    }

    pub fn fromOptionalHwnd(hwnd: ?win32.HWND) ?WindowId {
        return fromHwnd(hwnd orelse return null);
    }

    /// `self` must have come from fromHwnd.
    pub fn toHwnd(self: WindowId) win32.HWND {
        return @ptrFromInt(@backingInt(self));
    }

    pub fn fromInt(value: usize) WindowId {
        return @fromBackingInt(value);
    }

    pub fn toInt(self: WindowId) usize {
        return @backingInt(self);
    }

    /// False once the window has closed.
    pub fn exists(self: WindowId) bool {
        if (builtin.os.tag == .windows) return win32.isWindow(self.toHwnd());
        const connection = x11_connection.current() orelse return false;
        return connection.windowExists(self.toInt());
    }

    pub fn isMinimized(self: WindowId) bool {
        if (builtin.os.tag == .windows) return win32.isWindowIconic(self.toHwnd());
        const connection = x11_connection.current() orelse return false;
        return window_manager.isMinimized(connection, self.toInt());
    }

    pub fn isMaximized(self: WindowId) bool {
        if (builtin.os.tag == .windows) return win32.isWindowZoomed(self.toHwnd());
        const connection = x11_connection.current() orelse return false;
        return window_manager.isMaximized(connection, self.toInt());
    }

    /// Where the whole window sits on screen, frame included; null if it can't be read.
    pub fn frameRect(self: WindowId) ?win32.RECT {
        if (builtin.os.tag == .windows) {
            var rect: win32.RECT = undefined;
            if (!win32.toBool(win32.GetWindowRect(self.toHwnd(), &rect))) return null;
            return rect;
        }
        const connection = x11_connection.current() orelse return null;
        return window_manager.frameRect(connection, self.toInt());
    }

    /// Inside the frame, in pixels; null if it can't be read.
    pub fn clientSize(self: WindowId) ?win32.SIZE {
        if (builtin.os.tag == .windows) {
            var rect: win32.RECT = undefined;
            if (!win32.toBool(win32.GetClientRect(self.toHwnd(), &rect))) return null;
            return .{ .cx = win32.rectWidth(rect), .cy = win32.rectHeight(rect) };
        }
        const rect = displays.windowRect(self.toInt()) orelse return null;
        return .{ .cx = win32.rectWidth(rect), .cy = win32.rectHeight(rect) };
    }

    /// Asks the window's app to close it, as its close button would; the app may still refuse.
    pub fn requestClose(self: WindowId) !void {
        if (builtin.os.tag == .windows) {
            if (!win32.toBool(win32.PostMessageA(self.toHwnd(), win32.WM_CLOSE, 0, 0))) return error.CloseRequestFailed;
            return;
        }
        const connection = x11_connection.current() orelse return error.MissingConnection;
        try window_manager.requestClose(connection, self.toInt());
    }

    /// Brings it forward with the keyboard.
    pub fn takeForeground(self: WindowId) !void {
        if (builtin.os.tag == .windows) {
            if (!focus_grant.setForegroundWindow(self.toHwnd())) return error.ForegroundRefused;
            return;
        }
        const connection = x11_connection.current() orelse return error.MissingConnection;
        try window_manager.activate(connection, self.toInt());
    }

    /// One of the app's own windows.
    pub fn isOwn(self: WindowId) bool {
        if (builtin.os.tag == .windows) return win32.isOwnProcessWindow(self.toHwnd());
        const connection = x11_connection.current() orelse return false;
        return connection.isOwnWindow(self.toInt());
    }

    /// The desktop, or on X11 a panel of the desktop's, which focus can land on without the user switching apps.
    pub fn isDesktopShell(self: WindowId) bool {
        if (builtin.os.tag == .windows) return win32.isDesktopShellWindow(self.toHwnd());
        const connection = x11_connection.current() orelse return false;
        return window_manager.isDesktopShell(connection, self.toInt());
    }

    /// The window with focus, a client's or not; null when none has.
    pub fn foreground() ?WindowId {
        if (builtin.os.tag == .windows) return fromOptionalHwnd(win32.GetForegroundWindow());
        const connection = x11_connection.current() orelse return null;
        return fromInt(window_manager.activeWindow(connection) orelse return null);
    }
};

test "a window ID round-trips through its HWND" {
    const hwnd: win32.HWND = @ptrFromInt(0x1230);
    try std.testing.expectEqual(hwnd, WindowId.fromHwnd(hwnd).toHwnd());
    try std.testing.expectEqual(0x1230, WindowId.fromHwnd(hwnd).toInt());
    try std.testing.expectEqual(null, WindowId.fromOptionalHwnd(null));
}
