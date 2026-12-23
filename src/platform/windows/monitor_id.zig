//! MonitorId's lookups, answered by Win32.
const std = @import("std");
const win32 = @import("win32.zig");
const handles = @import("handles.zig");
const monitor_id = @import("../monitor_id.zig");
const window_id = @import("../window_id.zig");
const geometry = @import("../../util/geometry.zig");
const log = @import("../../log.zig");

const MonitorId = monitor_id.MonitorId;
const WindowId = window_id.WindowId;
const slog = log.Scoped("monitor_id");

pub const VIRTUALIZES_DPI = true;
pub const PIXELS_PER_POINT = 1;
pub const LISTS_IN_EVE_ORDER = false;

const ListContext = struct {
    buffer: []MonitorId,
    count: usize = 0,
};

pub fn forWindow(window: WindowId) ?MonitorId {
    return handles.optionalMonitorIdOf(win32.MonitorFromWindow(handles.hwndOf(window), win32.MONITOR_DEFAULTTONEAREST));
}

pub fn nearestTo(point: geometry.Point) ?MonitorId {
    return handles.optionalMonitorIdOf(win32.nearestMonitor(point));
}

pub fn rect(monitor: MonitorId) ?geometry.Rect {
    return win32.monitorRect(handles.hmonitorOf(monitor));
}

pub fn pixelSize(monitor: MonitorId) ?geometry.Size {
    return (rect(monitor) orelse return null).size();
}

pub fn workRect(monitor: MonitorId) ?geometry.Rect {
    return win32.monitorWorkRect(handles.hmonitorOf(monitor));
}

/// From its EDID or driver; a laptop's own screen often has none.
pub fn name(monitor: MonitorId, buffer: *[monitor_id.NAME_CAPACITY]u8) ?[]const u8 {
    var device_buffer: [win32.CCHDEVICENAME]u16 = undefined;
    const device_name = win32.monitorDevice(handles.hmonitorOf(monitor), &device_buffer) orelse return null;
    var paths: [monitor_id.MAX_COUNT]win32.DISPLAYCONFIG_PATH_INFO = undefined;
    const active_paths = win32.activeDisplayPaths(&paths) catch |err| switch (err) {
        error.AccessDenied => return null,
        error.LookupFailed => return "",
    };
    for (active_paths) |path| {
        var source: [win32.CCHDEVICENAME]u16 = undefined;
        const source_name = win32.displaySourceDevice(path.sourceInfo, &source) orelse continue;
        if (!std.mem.eql(u16, source_name, device_name)) continue;
        var friendly: [win32.MONITOR_NAME_UNITS]u16 = undefined;
        const friendly_name = win32.displayTargetName(path.targetInfo, &friendly) orelse return "";
        const length = std.unicode.utf16LeToUtf8(buffer, friendly_name) catch return "";
        return buffer[0..length];
    }
    return "";
}

pub fn dpi(monitor: MonitorId) u32 {
    return win32.monitorDpi(handles.hmonitorOf(monitor));
}

pub fn list(buffer: *[monitor_id.MAX_COUNT]MonitorId) []MonitorId {
    var context: ListContext = .{ .buffer = buffer };
    if (!win32.toBool(win32.EnumDisplayMonitors(null, null, listProc, win32.ptrToLparam(&context)))) {
        slog.warn("Failed to enumerate monitors", .{});
    }
    return buffer[0..context.count];
}

pub fn primary() ?MonitorId {
    return handles.optionalMonitorIdOf(win32.MonitorFromPoint(.{ .x = 0, .y = 0 }, win32.MONITOR_DEFAULTTOPRIMARY));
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
    context.buffer[context.count] = handles.monitorIdOf(monitor);
    context.count += 1;
    return win32.TRUE;
}
