//! The monitors XRandR reports, the desktop's area without panels, and the DPI the desktop scales text to.
const std = @import("std");
const xlib = @import("xlib.zig");
const connection_mod = @import("connection.zig");
const resources = @import("resources.zig");
const geometry = @import("../../util/geometry.zig");

/// Far past any desk.
pub const MAX_MONITORS = 16;
/// What X11 assumes without an `Xft.dpi` setting.
pub const DEFAULT_DPI = 96;

pub const Monitor = struct {
    /// XRandR's name for it, stable while it stays connected.
    name: xlib.Atom,
    rect: geometry.Rect,
};

/// Every active monitor, the primary first; borrows from `buffer`, and empty without a connection or XRandR.
pub fn list(buffer: *[MAX_MONITORS]Monitor) []Monitor {
    const connection = connection_mod.current() orelse return buffer[0..0];
    var monitor_count: c_int = 0;
    const monitors = xlib.XRRGetMonitors(connection.display, connection.root, 1, &monitor_count) orelse return buffer[0..0];
    defer xlib.XRRFreeMonitors(monitors);
    var count: usize = 0;
    for (monitors[0..@intCast(monitor_count)]) |info| {
        if (count == buffer.len) break;
        buffer[count] = .{ .name = info.name, .rect = .{ .left = info.x, .top = info.y, .right = info.x + info.width, .bottom = info.y + info.height } };
        if (info.primary != 0) std.mem.swap(Monitor, &buffer[0], &buffer[count]);
        count += 1;
    }
    return buffer[0..count];
}

/// Null once it's disconnected.
pub fn find(name: xlib.Atom) ?Monitor {
    var buffer: [MAX_MONITORS]Monitor = undefined;
    for (list(&buffer)) |monitor| {
        if (monitor.name == name) return monitor;
    }
    return null;
}

/// The monitor with most of `rect` on it, else the one nearest its centre.
pub fn forRect(rect: geometry.Rect) ?Monitor {
    var buffer: [MAX_MONITORS]Monitor = undefined;
    const monitors = list(&buffer);
    var best: ?Monitor = null;
    var best_area: i64 = 0;
    for (monitors) |monitor| {
        const area = overlapArea(rect, monitor.rect);
        if (area > best_area) {
            best = monitor;
            best_area = area;
        }
    }
    return best orelse nearestTo(monitors, rect.center());
}

/// The monitor containing `point`, else the nearest.
pub fn forPoint(point: geometry.Point) ?Monitor {
    var buffer: [MAX_MONITORS]Monitor = undefined;
    return nearestTo(list(&buffer), point);
}

/// The current desktop's _NET_WORKAREA within `rect`, which EWMH gives for the whole screen rather than each monitor; `rect` itself without one.
pub fn workArea(rect: geometry.Rect) geometry.Rect {
    const connection = connection_mod.current() orelse return rect;
    const property = connection.property(connection.root, connection.atoms.net_workarea, xlib.XA_CARDINAL) orelse return rect;
    defer property.free();
    const values = property.longs();
    if (values.len < 4) return rect;
    const left: i32 = @intCast(values[0]);
    const top: i32 = @intCast(values[1]);
    const area: geometry.Rect = .{ .left = left, .top = top, .right = left + @as(i32, @intCast(values[2])), .bottom = top + @as(i32, @intCast(values[3])) };
    return .{ .left = @max(rect.left, area.left), .top = @max(rect.top, area.top), .right = @min(rect.right, area.right), .bottom = @min(rect.bottom, area.bottom) };
}

/// The whole screen, every monitor included.
pub fn screenRect() geometry.Rect {
    const connection = connection_mod.current() orelse return .{ .left = 0, .top = 0, .right = 0, .bottom = 0 };
    const screen = xlib.XDefaultScreen(connection.display);
    return .{ .left = 0, .top = 0, .right = xlib.XDisplayWidth(connection.display, screen), .bottom = xlib.XDisplayHeight(connection.display, screen) };
}

/// The desktop's scaling, the same on every monitor, as X11 has no per-monitor DPI.
pub fn dpi() u32 {
    const connection = connection_mod.current() orelse return DEFAULT_DPI;
    const database = xlib.XResourceManagerString(connection.display) orelse return DEFAULT_DPI;
    return resources.xftDpi(std.mem.span(database)) orelse DEFAULT_DPI;
}

/// Where `window`, another app's window, sits on screen; null if it's gone.
pub fn windowRect(window: xlib.Window) ?geometry.Rect {
    const connection = connection_mod.current() orelse return null;
    var root: xlib.Window = undefined;
    var x: c_int = 0;
    var y: c_int = 0;
    var width: c_uint = 0;
    var height: c_uint = 0;
    var border_width: c_uint = 0;
    var depth: c_uint = 0;
    if (xlib.XGetGeometry(connection.display, window, &root, &x, &y, &width, &height, &border_width, &depth) == 0) return null;
    // Its geometry is relative to the window manager's frame, so it's translated to the root's.
    var screen_x: c_int = 0;
    var screen_y: c_int = 0;
    var child: xlib.Window = undefined;
    if (xlib.XTranslateCoordinates(connection.display, window, connection.root, 0, 0, &screen_x, &screen_y, &child) == 0) return null;
    return .{ .left = screen_x, .top = screen_y, .right = screen_x + @as(i32, @intCast(width)), .bottom = screen_y + @as(i32, @intCast(height)) };
}

fn nearestTo(monitors: []const Monitor, point: geometry.Point) ?Monitor {
    var nearest: ?Monitor = null;
    var nearest_distance: i64 = std.math.maxInt(i64);
    for (monitors) |monitor| {
        const delta_x: i64 = point.x - std.math.clamp(point.x, monitor.rect.left, monitor.rect.right - 1);
        const delta_y: i64 = point.y - std.math.clamp(point.y, monitor.rect.top, monitor.rect.bottom - 1);
        const distance = delta_x * delta_x + delta_y * delta_y;
        if (distance < nearest_distance) {
            nearest = monitor;
            nearest_distance = distance;
        }
    }
    return nearest;
}

fn overlapArea(first: geometry.Rect, second: geometry.Rect) i64 {
    const width = @min(first.right, second.right) - @max(first.left, second.left);
    const height = @min(first.bottom, second.bottom) - @max(first.top, second.top);
    if (width <= 0 or height <= 0) return 0;
    return @as(i64, width) * height;
}
