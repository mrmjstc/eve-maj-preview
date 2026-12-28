//! The monitors XRandR reports, the desktop's area without panels, and the DPI the desktop scales text to.
const std = @import("std");
const xlib = @import("xlib.zig");
const connection_mod = @import("connection.zig");
const resources = @import("resources.zig");
const clock = @import("../clock.zig");
const geometry = @import("../../util/geometry.zig");

/// Far past any desk.
pub const MAX_MONITORS = 16;
/// How long a kept list is trusted, as virtual monitors that xrandr adds send no XRandR event.
const LISTED_LIFETIME_MS = 1000;
/// Any of these can change the monitors.
const RANDR_CHANGE_MASK = xlib.RRScreenChangeNotifyMask | xlib.RRCrtcChangeNotifyMask | xlib.RROutputChangeNotifyMask | xlib.RRResourceChangeNotifyMask;

pub const Monitor = struct {
    /// XRandR's name for it, stable while it stays connected.
    name: xlib.Atom,
    /// The first of the outputs it spans; null for a virtual monitor without any.
    output: ?xlib.RROutput,
    rect: geometry.Rect,
};

const Listed = struct {
    monitors: [MAX_MONITORS]Monitor,
    count: usize,
    /// Ticks ms when it was read.
    listed_ms: u64,
};

/// XRandR's first event number, once its changes are selected; main thread only.
var g_randr_event_base: ?c_int = null;
/// The monitors as last listed, kept until XRandR reports a change or LISTED_LIFETIME_MS passes; main thread only.
var g_listed: ?Listed = null;

/// Every active monitor, the primary first; borrows from `buffer`, and empty without a connection or XRandR.
pub fn list(buffer: *[MAX_MONITORS]Monitor) []Monitor {
    const now_ms = clock.Ticks.now().ms;
    if (g_listed) |*listed| {
        if (now_ms -| listed.listed_ms < LISTED_LIFETIME_MS) {
            @memcpy(buffer[0..listed.count], listed.monitors[0..listed.count]);
            return buffer[0..listed.count];
        }
    }
    const connection = connection_mod.current() orelse return buffer[0..0];
    // Selected before reading, so a change in between still clears what's kept.
    const hears_changes = selectChanges(connection);
    const monitors = read(connection, buffer);
    if (hears_changes and monitors.len > 0) g_listed = .{ .monitors = buffer.*, .count = monitors.len, .listed_ms = now_ms };
    return monitors;
}

/// Forgets the monitors once XRandR reports a change; the main loop hands it every X event.
pub fn handleEvent(event: *const xlib.XEvent) void {
    const event_base = g_randr_event_base orelse return;
    const randr_event = event.type - event_base;
    if (randr_event == xlib.RRScreenChangeNotify or randr_event == xlib.RRNotify) g_listed = null;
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
    var property = connection.property(connection.root, connection.atoms.net_workarea, xlib.XA_CARDINAL) orelse return rect;
    defer property.deinit();
    const values = property.longs();
    if (values.len < 4) return rect;
    var sides: [4]i32 = undefined;
    for (values[0..4], &sides) |value, *side| side.* = std.math.cast(i32, value) orelse return rect;
    // Left, top, width and height, in that order.
    return rect.clampTo(.fromSized(.{ .left = sides[0], .top = sides[1], .width = sides[2], .height = sides[3] }));
}

/// The whole screen, every monitor included.
pub fn screenRect() geometry.Rect {
    const connection = connection_mod.current() orelse return .{ .left = 0, .top = 0, .right = 0, .bottom = 0 };
    const screen = xlib.XDefaultScreen(connection.display);
    return .{ .left = 0, .top = 0, .right = xlib.XDisplayWidth(connection.display, screen), .bottom = xlib.XDisplayHeight(connection.display, screen) };
}

/// The desktop's scaling, the same on every monitor, as X11 has no per-monitor DPI.
pub fn dpi() u32 {
    const connection = connection_mod.current() orelse return geometry.DEFAULT_DPI;
    const database = xlib.XResourceManagerString(connection.display) orelse return geometry.DEFAULT_DPI;
    return resources.xftDpi(std.mem.span(database)) orelse geometry.DEFAULT_DPI;
}

/// Where `window`, the app's own or another's, sits on screen; null if it's gone.
pub fn windowRect(window: xlib.Window) ?geometry.Rect {
    const connection = connection_mod.current() orelse return null;
    var root: xlib.Window = undefined;
    var x: c_int = 0;
    var y: c_int = 0;
    var width: c_uint = 0;
    var height: c_uint = 0;
    var border_width: c_uint = 0;
    var depth: c_uint = 0;
    if (xlib.XGetGeometry(connection.display, window.drawable(), &root, &x, &y, &width, &height, &border_width, &depth) == 0) return null;
    // Its geometry is relative to the window manager's frame, so it's translated to the root's.
    var screen_x: c_int = 0;
    var screen_y: c_int = 0;
    var child: xlib.Window = undefined;
    if (xlib.XTranslateCoordinates(connection.display, window, connection.root, 0, 0, &screen_x, &screen_y, &child) == 0) return null;
    return .fromSized(.{ .left = screen_x, .top = screen_y, .width = @intCast(width), .height = @intCast(height) });
}

fn read(connection: *const connection_mod.Connection, buffer: *[MAX_MONITORS]Monitor) []Monitor {
    var monitor_count: c_int = 0;
    const monitors = xlib.XRRGetMonitors(connection.display, connection.root, 1, &monitor_count) orelse return buffer[0..0];
    defer xlib.XRRFreeMonitors(monitors);
    var count: usize = 0;
    for (monitors[0..@intCast(monitor_count)]) |info| {
        if (count == buffer.len) break;
        const output = if (info.outputs) |outputs| if (info.noutput > 0) outputs[0] else null else null;
        buffer[count] = .{ .name = info.name, .output = output, .rect = .fromSized(.{ .left = info.x, .top = info.y, .width = info.width, .height = info.height }) };
        if (info.primary != 0) std.mem.swap(Monitor, &buffer[0], &buffer[count]);
        count += 1;
    }
    return buffer[0..count];
}

/// Whether XRandR's changes reach handleEvent, selecting them the first time.
fn selectChanges(connection: *const connection_mod.Connection) bool {
    if (g_randr_event_base != null) return true;
    var event_base: c_int = 0;
    var error_base: c_int = 0;
    if (xlib.XRRQueryExtension(connection.display, &event_base, &error_base) == 0) return false;
    xlib.XRRSelectInput(connection.display, connection.root, RANDR_CHANGE_MASK);
    g_randr_event_base = event_base;
    return true;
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
