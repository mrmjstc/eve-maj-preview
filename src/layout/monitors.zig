//! Monitor bounds and DPI lookups.
const std = @import("std");
const builtin = @import("builtin");
const win32 = @import("../platform/win32.zig");
const monitor_id = @import("../platform/monitor_id.zig");
const window_id = @import("../platform/window_id.zig");
const displays = @import("../platform/x11/displays.zig");
const config = @import("../config.zig");
const log = @import("../log.zig");

const MonitorId = monitor_id.MonitorId;
const slog = log.Scoped("monitors");

const MonitorEnumData = struct {
    target_index: u32,
    current_index: u32,
    found_monitor: ?win32.HMONITOR,
};

pub const MonitorPlacement = struct {
    bounds: win32.RECT,
    monitor: MonitorId,
};

pub const MonitorBounds = struct { bounds: win32.RECT, monitor: ?MonitorId };

const RectList = struct {
    /// Borrows monitorRects' caller's buffer.
    buffer: []win32.RECT,
    count: usize = 0,
};

/// Falls back to the primary monitor's bounds, with a null monitor, if the lookup fails.
pub fn nearestMonitorBounds(window: window_id.OwnWindow) MonitorBounds {
    return monitorBounds(.fromOptionalHmonitor(win32.MonitorFromWindow(window.toHwnd(), win32.MONITOR_DEFAULTTONEAREST)));
}

/// DPI of whichever monitor a window currently sits on; queried live, nothing to invalidate.
pub fn getWindowDpi(hwnd: win32.HWND) u32 {
    return win32.GetDpiForWindow(hwnd);
}

/// `monitor`'s DPI, or the system DPI when there isn't one.
pub fn dpiForMonitor(monitor: ?MonitorId) u32 {
    return if (monitor) |known| known.dpi() else defaultDpi();
}

/// Every monitor's full bounds, up to `buffer.len` of them, primary first; borrows from `buffer`.
pub fn monitorRects(buffer: []win32.RECT) []win32.RECT {
    if (builtin.os.tag != .windows) {
        var found: [displays.MAX_MONITORS]displays.Monitor = undefined;
        const monitors = displays.list(&found);
        const count = @min(monitors.len, buffer.len);
        for (monitors[0..count], buffer[0..count]) |monitor, *rect| rect.* = monitor.rect;
        return buffer[0..count];
    }
    var list: RectList = .{ .buffer = buffer };
    if (!win32.toBool(win32.EnumDisplayMonitors(null, null, rectEnumProc, win32.ptrToLparam(&list)))) {
        slog.warn("Failed to enumerate monitors", .{});
    }
    const rects = buffer[0..list.count];
    // The primary monitor is the one at the desktop's origin.
    for (rects, 0..) |rect, index| {
        if (rect.left != 0 or rect.top != 0) continue;
        std.mem.rotate(win32.RECT, rects[0 .. index + 1], index);
        break;
    }
    return rects;
}

pub fn resolveMonitorPlacement(display: *const config.Display) ?MonitorPlacement {
    return if (display.monitor_index) |monitor_index| getMonitorPlacement(monitor_index, display.use_monitor_work_area) else null;
}

/// `nearest`'s bounds, or the primary monitor's, with a null monitor, when there's none or its lookup fails.
pub fn monitorBounds(nearest: ?MonitorId) MonitorBounds {
    var bounds = primaryRect();
    var monitor: ?MonitorId = null;
    if (nearest) |candidate| {
        if (candidate.rect()) |rect| {
            bounds = rect;
            monitor = candidate;
        }
    }
    return .{ .bounds = bounds, .monitor = monitor };
}

/// The whole desktop, every monitor included, in screen coordinates.
pub fn desktopRect() win32.RECT {
    if (builtin.os.tag == .windows) return win32.virtualScreenRect();
    return displays.screenRect();
}

fn defaultDpi() u32 {
    if (builtin.os.tag == .windows) return win32.GetDpiForSystem();
    return displays.dpi();
}

fn primaryRect() win32.RECT {
    if (builtin.os.tag == .windows) return .{ .left = 0, .top = 0, .right = win32.GetSystemMetrics(win32.SM_CXSCREEN), .bottom = win32.GetSystemMetrics(win32.SM_CYSCREEN) };
    var found: [displays.MAX_MONITORS]displays.Monitor = undefined;
    const monitors = displays.list(&found);
    return if (monitors.len > 0) monitors[0].rect else displays.screenRect();
}

/// By 0-based index; null if out of range.
fn getMonitorPlacement(monitor_index: u32, should_use_work_area: bool) ?MonitorPlacement {
    if (builtin.os.tag != .windows) {
        var found: [displays.MAX_MONITORS]displays.Monitor = undefined;
        const monitors = displays.list(&found);
        if (monitor_index >= monitors.len) {
            slog.warn("Failed to find monitor {} ({} available)", .{ monitor_index, monitors.len });
            return null;
        }
        const monitor = monitors[monitor_index];
        return .{ .bounds = if (should_use_work_area) displays.workArea(monitor.rect) else monitor.rect, .monitor = .fromDisplay(monitor) };
    }
    var enum_data: MonitorEnumData = .{
        .target_index = monitor_index,
        .current_index = 0,
        .found_monitor = null,
    };

    // Returns FALSE when the callback stops it early on a match, so the result says nothing about errors.
    _ = win32.EnumDisplayMonitors(null, null, monitorEnumProc, win32.ptrToLparam(&enum_data));

    const monitor = enum_data.found_monitor orelse {
        slog.warn("Failed to find monitor {} ({} available)", .{ monitor_index, enum_data.current_index });
        return null;
    };

    var monitor_info: win32.MONITORINFO = .{
        .cbSize = @sizeOf(win32.MONITORINFO),
        .rcMonitor = undefined,
        .rcWork = undefined,
        .dwFlags = 0,
    };

    if (!win32.toBool(win32.GetMonitorInfoA(monitor, &monitor_info))) {
        slog.warn("Failed to get monitor info for monitor index {}", .{monitor_index});
        return null;
    }

    return .{
        .bounds = if (should_use_work_area) monitor_info.rcWork else monitor_info.rcMonitor,
        .monitor = .fromHmonitor(monitor),
    };
}

fn rectEnumProc(_: win32.HMONITOR, _: ?win32.HDC, rect: ?*win32.RECT, lParam: win32.LPARAM) callconv(.c) win32.BOOL {
    const list: *RectList = win32.lparamToPtr(RectList, lParam);
    const bounds = rect orelse return win32.TRUE;
    if (list.count == list.buffer.len) return win32.TRUE;
    list.buffer[list.count] = bounds.*;
    list.count += 1;
    return win32.TRUE;
}

fn monitorEnumProc(monitor: win32.HMONITOR, _: ?win32.HDC, _: ?*win32.RECT, lParam: win32.LPARAM) callconv(.c) win32.BOOL {
    const data: *MonitorEnumData = win32.lparamToPtr(MonitorEnumData, lParam);
    if (data.current_index == data.target_index) {
        data.found_monitor = monitor;
        return win32.FALSE;
    }
    data.current_index += 1;
    return win32.TRUE;
}
