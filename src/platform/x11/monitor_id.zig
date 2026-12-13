//! MonitorId's lookups, answered by XRandR's monitor list.
const win32 = @import("../win32.zig");
const monitor_id = @import("../monitor_id.zig");
const window_id = @import("../window_id.zig");
const displays = @import("displays.zig");

const MonitorId = monitor_id.MonitorId;
const WindowId = window_id.WindowId;

pub fn forWindow(window: WindowId) ?MonitorId {
    return .fromDisplay(displays.forRect(displays.windowRect(window.toInt()) orelse return null) orelse return null);
}

pub fn nearestTo(point: win32.POINT) ?MonitorId {
    return .fromDisplay(displays.forPoint(point) orelse return null);
}

pub fn rect(monitor: MonitorId) ?win32.RECT {
    return (displays.find(@backingInt(monitor)) orelse return null).rect;
}

pub fn workRect(monitor: MonitorId) ?win32.RECT {
    return displays.workArea(rect(monitor) orelse return null);
}

pub fn dpi(_: MonitorId) u32 {
    return displays.dpi();
}
