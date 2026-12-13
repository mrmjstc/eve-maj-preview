//! MonitorId's lookups, answered by Win32.
const win32 = @import("../win32.zig");
const monitor_id = @import("../monitor_id.zig");
const window_id = @import("../window_id.zig");
const geometry = @import("../../util/geometry.zig");
const log = @import("../../log.zig");

const MonitorId = monitor_id.MonitorId;
const WindowId = window_id.WindowId;
const slog = log.Scoped("monitor_id");

pub const VIRTUALIZES_DPI = true;

const ListContext = struct {
    buffer: []MonitorId,
    count: usize = 0,
};

pub fn forWindow(window: WindowId) ?MonitorId {
    return .fromOptionalHmonitor(win32.MonitorFromWindow(window.toHwnd(), win32.MONITOR_DEFAULTTONEAREST));
}

pub fn nearestTo(point: geometry.Point) ?MonitorId {
    return .fromOptionalHmonitor(win32.nearestMonitor(point));
}

pub fn rect(monitor: MonitorId) ?geometry.Rect {
    return win32.monitorRect(monitor.toHmonitor());
}

pub fn workRect(monitor: MonitorId) ?geometry.Rect {
    return win32.monitorWorkRect(monitor.toHmonitor());
}

pub fn dpi(monitor: MonitorId) u32 {
    return win32.monitorDpi(monitor.toHmonitor());
}

pub fn list(buffer: *[monitor_id.MAX_COUNT]MonitorId) []MonitorId {
    var context: ListContext = .{ .buffer = buffer };
    if (!win32.toBool(win32.EnumDisplayMonitors(null, null, listProc, win32.ptrToLparam(&context)))) {
        slog.warn("Failed to enumerate monitors", .{});
    }
    return buffer[0..context.count];
}

pub fn primary() ?MonitorId {
    return .fromOptionalHmonitor(win32.MonitorFromPoint(.{ .x = 0, .y = 0 }, win32.MONITOR_DEFAULTTOPRIMARY));
}

pub fn desktopRect() geometry.Rect {
    return win32.virtualScreenRect();
}

pub fn systemDpi() u32 {
    return win32.GetDpiForSystem();
}

fn listProc(monitor: win32.HMONITOR, _: ?win32.HDC, _: ?*geometry.Rect, lParam: win32.LPARAM) callconv(.c) win32.BOOL {
    const context = win32.lparamToPtr(ListContext, lParam);
    if (context.count == context.buffer.len) return win32.TRUE;
    context.buffer[context.count] = .fromHmonitor(monitor);
    context.count += 1;
    return win32.TRUE;
}
