//! Monitor bounds and DPI lookups.
const std = @import("std");
const win32 = @import("../platform/win32.zig");
const monitor_id = @import("../platform/monitor_id.zig");
const window_id = @import("../platform/window_id.zig");
const geometry = @import("../util/geometry.zig");
const config = @import("../config.zig");
const log = @import("../log.zig");

const MonitorId = monitor_id.MonitorId;
const slog = log.Scoped("monitors");

pub const MonitorPlacement = struct {
    bounds: geometry.Rect,
    monitor: MonitorId,
};

pub const MonitorBounds = struct { bounds: geometry.Rect, monitor: ?MonitorId };

/// Falls back to the primary monitor's bounds, with a null monitor, if the lookup fails.
pub fn nearestMonitorBounds(window: window_id.OwnWindow) MonitorBounds {
    return monitorBounds(.forWindow(window.windowId()));
}

/// DPI of whichever monitor a window currently sits on; queried live, nothing to invalidate.
pub fn windowDpi(hwnd: win32.HWND) u32 {
    return win32.GetDpiForWindow(hwnd);
}

/// `monitor`'s DPI, or the system DPI when there isn't one.
pub fn dpiForMonitor(monitor: ?MonitorId) u32 {
    return if (monitor) |known| known.dpi() else MonitorId.systemDpi();
}

/// Every monitor's full bounds, up to `buffer.len` of them, primary first; borrows from `buffer`.
pub fn monitorRects(buffer: []geometry.Rect) []geometry.Rect {
    var found: [monitor_id.MAX_COUNT]MonitorId = undefined;
    const primary = MonitorId.primary();
    var count: usize = 0;
    for (MonitorId.list(&found)) |monitor| {
        if (count == buffer.len) break;
        buffer[count] = monitor.rect() orelse continue;
        if (monitor == primary) std.mem.rotate(geometry.Rect, buffer[0 .. count + 1], count);
        count += 1;
    }
    return buffer[0..count];
}

pub fn resolveMonitorPlacement(display: *const config.Display) ?MonitorPlacement {
    return if (display.monitor_index) |monitor_index| monitorPlacement(monitor_index, display.use_monitor_work_area) else null;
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
pub fn desktopRect() geometry.Rect {
    return MonitorId.desktopRect();
}

fn primaryRect() geometry.Rect {
    const primary = MonitorId.primary() orelse return desktopRect();
    return primary.rect() orelse desktopRect();
}

/// By 0-based index in MonitorId.list's order; null if it's out of range or can't be read.
fn monitorPlacement(monitor_index: u32, should_use_work_area: bool) ?MonitorPlacement {
    var found: [monitor_id.MAX_COUNT]MonitorId = undefined;
    const monitors = MonitorId.list(&found);
    if (monitor_index >= monitors.len) {
        slog.warn("Failed to find monitor {} ({} available)", .{ monitor_index, monitors.len });
        return null;
    }
    const monitor = monitors[monitor_index];
    const bounds = (if (should_use_work_area) monitor.workRect() else monitor.rect()) orelse {
        slog.warn("Failed to get monitor info for monitor index {}", .{monitor_index});
        return null;
    };
    return .{ .bounds = bounds, .monitor = monitor };
}
