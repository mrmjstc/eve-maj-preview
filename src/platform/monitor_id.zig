//! A display as shared code holds it, an HMONITOR on Windows and an X11 monitor on Linux, and what shared code asks of it.
const std = @import("std");
const builtin = @import("builtin");
const win32 = @import("windows/win32.zig");
const window_id = @import("window_id.zig");
const geometry = @import("../util/geometry.zig");

const WindowId = window_id.WindowId;

const impl = switch (builtin.os.tag) {
    .windows => @import("windows/monitor_id.zig"),
    .linux => @import("x11/monitor_id.zig"),
    else => @compileError("Unsupported OS"),
};

/// Far past any desk.
pub const MAX_COUNT = 16;
/// The OS scales a DPI-unaware process's coordinates, so positions one saved need scaling into this app's.
pub const VIRTUALIZES_DPI: bool = impl.VIRTUALIZES_DPI;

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

    pub fn fromInt(value: usize) MonitorId {
        return @fromBackingInt(value);
    }

    pub fn toInt(self: MonitorId) usize {
        return @backingInt(self);
    }

    /// In the OS's order, the one Display.monitor_index counts in: enumeration order on Windows, the primary first on X11; empty if they can't be listed.
    pub fn list(buffer: *[MAX_COUNT]MonitorId) []MonitorId {
        return impl.list(buffer);
    }

    /// Null if the lookup fails.
    pub fn primary() ?MonitorId {
        return impl.primary();
    }

    /// Every monitor together, in screen coordinates.
    pub fn desktopRect() geometry.Rect {
        return impl.desktopRect();
    }

    /// The DPI for a window on no monitor in particular.
    pub fn systemDpi() u32 {
        return impl.systemDpi();
    }

    /// The monitor showing most of `window`, or the nearest; null if the lookup fails.
    pub fn forWindow(window: WindowId) ?MonitorId {
        return impl.forWindow(window);
    }

    /// The monitor containing `point`, or the closest one if it's off every screen.
    pub fn nearestTo(point: geometry.Point) ?MonitorId {
        return impl.nearestTo(point);
    }

    /// Taskbar included; null if the lookup fails.
    pub fn rect(self: MonitorId) ?geometry.Rect {
        return impl.rect(self);
    }

    /// Without the taskbar or panels; null if the lookup fails.
    pub fn workRect(self: MonitorId) ?geometry.Rect {
        return impl.workRect(self);
    }

    /// Effective DPI, or geometry.DEFAULT_DPI if the query fails; X11's is the desktop's, the same on every monitor.
    pub fn dpi(self: MonitorId) u32 {
        return impl.dpi(self);
    }
};

test "a monitor ID round-trips through its HMONITOR" {
    const monitor: win32.HMONITOR = @ptrFromInt(0x2340);
    try std.testing.expectEqual(monitor, MonitorId.fromHmonitor(monitor).toHmonitor());
    try std.testing.expectEqual(null, MonitorId.fromOptionalHmonitor(null));
}
