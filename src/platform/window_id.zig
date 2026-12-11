//! Another app's top-level window as shared code holds it, an HWND on Windows and an X11 Window on Linux, and what shared code asks of it.
const std = @import("std");
const builtin = @import("builtin");
const win32 = @import("win32.zig");
const x11_connection = @import("x11/connection.zig");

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
        return win32.isWindowIconic(self.toHwnd());
    }

    /// Asks the window's app to close it, as its close button would; the app may still refuse.
    pub fn requestClose(self: WindowId) !void {
        if (!win32.toBool(win32.PostMessageA(self.toHwnd(), win32.WM_CLOSE, 0, 0))) return error.CloseRequestFailed;
    }

    /// The window with focus, a client's or not; null when none has.
    pub fn foreground() ?WindowId {
        return fromOptionalHwnd(win32.GetForegroundWindow());
    }
};

test "a window ID round-trips through its HWND" {
    const hwnd: win32.HWND = @ptrFromInt(0x1230);
    try std.testing.expectEqual(hwnd, WindowId.fromHwnd(hwnd).toHwnd());
    try std.testing.expectEqual(0x1230, WindowId.fromHwnd(hwnd).toInt());
    try std.testing.expectEqual(null, WindowId.fromOptionalHwnd(null));
}
