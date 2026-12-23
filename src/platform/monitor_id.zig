//! A display as shared code holds it, an HMONITOR on Windows and an X11 monitor on Linux, and what shared code asks of it.
const builtin = @import("builtin");
const window_id = @import("window_id.zig");
const geometry = @import("../util/geometry.zig");

const WindowId = window_id.WindowId;

const impl = switch (builtin.target.os.tag) {
    .windows => @import("windows/monitor_id.zig"),
    .linux => @import("x11/monitor_id.zig"),
    .macos => @import("macos/monitor_id.zig"),
    else => @compileError("Unsupported OS"),
};

/// Far past any desk.
pub const MAX_COUNT = 16;
/// Bytes that hold any monitor's name; a longer one is cut.
pub const NAME_CAPACITY = 256;
/// The OS scales a DPI-unaware process's coordinates, so positions one saved need scaling into this app's.
pub const VIRTUALIZES_DPI: bool = impl.VIRTUALIZES_DPI;
/// MonitorId.list's order is known to be the one EVE numbers monitors in.
pub const LISTS_IN_EVE_ORDER: bool = impl.LISTS_IN_EVE_ORDER;

/// A plain value, so it compares, hashes and copies like an integer; on X11, XRandR's name atom for it.
pub const MonitorId = enum(usize) {
    _,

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

    /// Its size as its owner knows it, e.g. 1920x1200, rather than in this app's pixels; null if the lookup fails.
    pub fn resolution(self: MonitorId) ?geometry.Size {
        const size = (self.rect() orelse return null).size();
        return .{ .width = @divTrunc(size.width, impl.PIXELS_PER_POINT), .height = @divTrunc(size.height, impl.PIXELS_PER_POINT) };
    }

    /// The pixels it's drawn with, as games count them; null if the lookup fails.
    pub fn pixelSize(self: MonitorId) ?geometry.Size {
        return impl.pixelSize(self);
    }

    /// What its maker calls it, e.g. "NEC EA244WMi", the same whichever port it's on; empty if it doesn't say, and null if the OS won't tell now, as on Windows' lock screen. Slower than the other lookups.
    pub fn name(self: MonitorId, buffer: *[NAME_CAPACITY]u8) ?[]const u8 {
        return impl.name(self, buffer);
    }

    /// Effective DPI, or geometry.DEFAULT_DPI if the query fails; X11's is the desktop's, the same on every monitor.
    pub fn dpi(self: MonitorId) u32 {
        return impl.dpi(self);
    }
};
