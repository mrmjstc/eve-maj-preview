//! A display as shared code holds it, an HMONITOR on Windows and an X11 monitor on Linux, and what shared code asks of it.
const std = @import("std");
const win32 = @import("win32.zig");
const window_id = @import("window_id.zig");

const WindowId = window_id.WindowId;

/// A plain value, so it compares, hashes and copies like an integer.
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
        return fromOptionalHmonitor(win32.MonitorFromWindow(window.toHwnd(), win32.MONITOR_DEFAULTTONEAREST));
    }

    /// The monitor containing `point`, or the closest one if it's off every screen.
    pub fn nearestTo(point: win32.POINT) ?MonitorId {
        return fromOptionalHmonitor(win32.nearestMonitor(point));
    }

    /// Taskbar included; null if the lookup fails.
    pub fn rect(self: MonitorId) ?win32.RECT {
        return win32.monitorRect(self.toHmonitor());
    }

    /// Without the taskbar; null if the lookup fails.
    pub fn workRect(self: MonitorId) ?win32.RECT {
        return win32.monitorWorkRect(self.toHmonitor());
    }

    /// Effective DPI, or USER_DEFAULT_SCREEN_DPI if the query fails.
    pub fn dpi(self: MonitorId) u32 {
        return win32.monitorDpi(self.toHmonitor());
    }
};

test "a monitor ID round-trips through its HMONITOR" {
    const monitor: win32.HMONITOR = @ptrFromInt(0x2340);
    try std.testing.expectEqual(monitor, MonitorId.fromHmonitor(monitor).toHmonitor());
    try std.testing.expectEqual(null, MonitorId.fromOptionalHmonitor(null));
}
