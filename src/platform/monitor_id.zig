//! A display as shared code holds it, an HMONITOR on Windows and an X11 monitor on Linux, and what shared code asks of it.
const std = @import("std");
const builtin = @import("builtin");
const win32 = @import("win32.zig");
const window_id = @import("window_id.zig");
const displays = @import("x11/displays.zig");

const WindowId = window_id.WindowId;

/// A plain value, so it compares, hashes and copies like an integer; on X11, XRandR's name atom for it.
pub const MonitorId = enum(usize) {
    _,

    pub fn fromHmonitor(monitor: win32.HMONITOR) MonitorId {
        return @fromBackingInt(@intFromPtr(monitor));
    }

    pub fn fromOptionalHmonitor(monitor: ?win32.HMONITOR) ?MonitorId {
        return fromHmonitor(monitor orelse return null);
    }

    /// `self` must have come from fromHmonitor.
    pub fn toHmonitor(self: MonitorId) win32.HMONITOR {
        return @ptrFromInt(@backingInt(self));
    }

    /// The monitor showing most of `window`, or the nearest; null if the lookup fails.
    pub fn forWindow(window: WindowId) ?MonitorId {
        if (builtin.os.tag == .windows) return fromOptionalHmonitor(win32.MonitorFromWindow(window.toHwnd(), win32.MONITOR_DEFAULTTONEAREST));
        return fromDisplay(displays.forRect(displays.windowRect(window.toInt()) orelse return null) orelse return null);
    }

    /// The monitor containing `point`, or the closest one if it's off every screen.
    pub fn nearestTo(point: win32.POINT) ?MonitorId {
        if (builtin.os.tag == .windows) return fromOptionalHmonitor(win32.nearestMonitor(point));
        return fromDisplay(displays.forPoint(point) orelse return null);
    }

    /// Taskbar included; null if the lookup fails.
    pub fn rect(self: MonitorId) ?win32.RECT {
        if (builtin.os.tag == .windows) return win32.monitorRect(self.toHmonitor());
        return (displays.find(@backingInt(self)) orelse return null).rect;
    }

    /// Without the taskbar or panels; null if the lookup fails.
    pub fn workRect(self: MonitorId) ?win32.RECT {
        if (builtin.os.tag == .windows) return win32.monitorWorkRect(self.toHmonitor());
        return displays.workArea(self.rect() orelse return null);
    }

    /// Effective DPI, or USER_DEFAULT_SCREEN_DPI if the query fails; X11's is the desktop's, the same on every monitor.
    pub fn dpi(self: MonitorId) u32 {
        if (builtin.os.tag == .windows) return win32.monitorDpi(self.toHmonitor());
        return displays.dpi();
    }

    pub fn fromDisplay(monitor: displays.Monitor) MonitorId {
        return @fromBackingInt(monitor.name);
    }
};

test "a monitor ID round-trips through its HMONITOR" {
    const monitor: win32.HMONITOR = @ptrFromInt(0x2340);
    try std.testing.expectEqual(monitor, MonitorId.fromHmonitor(monitor).toHmonitor());
    try std.testing.expectEqual(null, MonitorId.fromOptionalHmonitor(null));
}
