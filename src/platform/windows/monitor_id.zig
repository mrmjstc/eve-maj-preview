//! MonitorId's lookups, answered by Win32.
const win32 = @import("../win32.zig");
const monitor_id = @import("../monitor_id.zig");
const window_id = @import("../window_id.zig");

const MonitorId = monitor_id.MonitorId;
const WindowId = window_id.WindowId;

pub fn forWindow(window: WindowId) ?MonitorId {
    return .fromOptionalHmonitor(win32.MonitorFromWindow(window.toHwnd(), win32.MONITOR_DEFAULTTONEAREST));
}

pub fn nearestTo(point: win32.POINT) ?MonitorId {
    return .fromOptionalHmonitor(win32.nearestMonitor(point));
}

pub fn rect(monitor: MonitorId) ?win32.RECT {
    return win32.monitorRect(monitor.toHmonitor());
}

pub fn workRect(monitor: MonitorId) ?win32.RECT {
    return win32.monitorWorkRect(monitor.toHmonitor());
}

pub fn dpi(monitor: MonitorId) u32 {
    return win32.monitorDpi(monitor.toHmonitor());
}
