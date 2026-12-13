//! Another app's top-level window as shared code holds it, an HWND on Windows and an X11 Window on Linux, and what shared code asks of it.
const std = @import("std");
const builtin = @import("builtin");
const win32 = @import("win32.zig");

const impl = switch (builtin.os.tag) {
    .windows => @import("windows/window_id.zig"),
    .linux => @import("x11/window_id.zig"),
    else => @compileError("Unsupported OS"),
};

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
        return impl.exists(self);
    }

    pub fn isMinimized(self: WindowId) bool {
        return impl.isMinimized(self);
    }

    pub fn isMaximized(self: WindowId) bool {
        return impl.isMaximized(self);
    }

    /// Where the whole window sits on screen, frame included; null if it can't be read.
    pub fn frameRect(self: WindowId) ?win32.RECT {
        return impl.frameRect(self);
    }

    /// Inside the frame, in pixels; null if it can't be read.
    pub fn clientSize(self: WindowId) ?win32.SIZE {
        return impl.clientSize(self);
    }

    /// Asks the window's app to close it, as its close button would; the app may still refuse.
    pub fn requestClose(self: WindowId) !void {
        return impl.requestClose(self);
    }

    /// Brings it forward with the keyboard.
    pub fn takeForeground(self: WindowId) !void {
        return impl.takeForeground(self);
    }

    /// One of the app's own windows.
    pub fn isOwn(self: WindowId) bool {
        return impl.isOwn(self);
    }

    /// The desktop, or on X11 a panel of the desktop's, which focus can land on without the user switching apps.
    pub fn isDesktopShell(self: WindowId) bool {
        return impl.isDesktopShell(self);
    }

    /// The window with focus, a client's or not; null when none has.
    pub fn foreground() ?WindowId {
        return impl.foreground();
    }
};

test "a window ID round-trips through its HWND" {
    const hwnd: win32.HWND = @ptrFromInt(0x1230);
    try std.testing.expectEqual(hwnd, WindowId.fromHwnd(hwnd).toHwnd());
    try std.testing.expectEqual(0x1230, WindowId.fromHwnd(hwnd).toInt());
    try std.testing.expectEqual(null, WindowId.fromOptionalHwnd(null));
}
