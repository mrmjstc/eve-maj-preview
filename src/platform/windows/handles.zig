//! The Win32 handles behind WindowId, OwnWindow and MonitorId, which shared code holds as plain values.
const std = @import("std");
const win32 = @import("win32.zig");
const monitor_id = @import("../monitor_id.zig");
const window_id = @import("../window_id.zig");

const MonitorId = monitor_id.MonitorId;
const OwnWindow = window_id.OwnWindow;
const WindowId = window_id.WindowId;

pub fn windowIdOf(hwnd: win32.HWND) WindowId {
    return .fromInt(@intFromPtr(hwnd));
}

pub fn optionalWindowIdOf(hwnd: ?win32.HWND) ?WindowId {
    return windowIdOf(hwnd orelse return null);
}

pub fn ownWindowOf(hwnd: win32.HWND) OwnWindow {
    return .fromInt(@intFromPtr(hwnd));
}

/// For an OwnWindow, pass its windowId().
pub fn hwndOf(window: WindowId) win32.HWND {
    return @ptrFromInt(window.toInt());
}

pub fn monitorIdOf(monitor: win32.HMONITOR) MonitorId {
    return .fromInt(@intFromPtr(monitor));
}

pub fn optionalMonitorIdOf(monitor: ?win32.HMONITOR) ?MonitorId {
    return monitorIdOf(monitor orelse return null);
}

pub fn hmonitorOf(monitor: MonitorId) win32.HMONITOR {
    return @ptrFromInt(monitor.toInt());
}

test "a window ID round-trips through its HWND" {
    const hwnd: win32.HWND = @ptrFromInt(0x1230);
    try std.testing.expectEqual(hwnd, hwndOf(windowIdOf(hwnd)));
    try std.testing.expectEqual(0x1230, windowIdOf(hwnd).toInt());
    try std.testing.expectEqual(null, optionalWindowIdOf(null));
}

test "an own window keeps its value as a WindowId" {
    const hwnd: win32.HWND = @ptrFromInt(0x4560);
    try std.testing.expectEqual(windowIdOf(hwnd), ownWindowOf(hwnd).windowId());
}

test "a monitor ID round-trips through its HMONITOR" {
    const monitor: win32.HMONITOR = @ptrFromInt(0x2340);
    try std.testing.expectEqual(monitor, hmonitorOf(monitorIdOf(monitor)));
    try std.testing.expectEqual(null, optionalMonitorIdOf(null));
}
