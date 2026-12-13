//! MonitorId's lookups, answered by XRandR's monitor list.
const win32 = @import("../win32.zig");
const monitor_id = @import("../monitor_id.zig");
const window_id = @import("../window_id.zig");
const displays = @import("displays.zig");

const MonitorId = monitor_id.MonitorId;
const WindowId = window_id.WindowId;

pub const VIRTUALIZES_DPI = false;

pub fn forWindow(window: WindowId) ?MonitorId {
    return idOf(displays.forRect(displays.windowRect(window.toInt()) orelse return null) orelse return null);
}

pub fn nearestTo(point: win32.POINT) ?MonitorId {
    return idOf(displays.forPoint(point) orelse return null);
}

pub fn rect(monitor: MonitorId) ?win32.RECT {
    return (displays.find(monitor.toInt()) orelse return null).rect;
}

pub fn workRect(monitor: MonitorId) ?win32.RECT {
    return displays.workArea(rect(monitor) orelse return null);
}

pub fn dpi(_: MonitorId) u32 {
    return displays.dpi();
}

pub fn list(buffer: *[monitor_id.MAX_COUNT]MonitorId) []MonitorId {
    var found: [displays.MAX_MONITORS]displays.Monitor = undefined;
    const monitors = displays.list(&found);
    const count = @min(monitors.len, buffer.len);
    for (monitors[0..count], buffer[0..count]) |monitor, *id| id.* = idOf(monitor);
    return buffer[0..count];
}

pub fn primary() ?MonitorId {
    var found: [displays.MAX_MONITORS]displays.Monitor = undefined;
    const monitors = displays.list(&found);
    return if (monitors.len > 0) idOf(monitors[0]) else null;
}

pub fn desktopRect() win32.RECT {
    return displays.screenRect();
}

pub fn systemDpi() u32 {
    return displays.dpi();
}

fn idOf(monitor: displays.Monitor) MonitorId {
    return .fromInt(monitor.name);
}
