//! MonitorId's lookups, answered by XRandR's monitor list.
const std = @import("std");
const xlib = @import("xlib.zig");
const connection_mod = @import("connection.zig");
const edid = @import("edid.zig");
const monitor_id = @import("../monitor_id.zig");
const window_id = @import("../window_id.zig");
const displays = @import("displays.zig");
const geometry = @import("../../util/geometry.zig");

const MonitorId = monitor_id.MonitorId;
const WindowId = window_id.WindowId;

pub const VIRTUALIZES_DPI = false;
pub const PIXELS_PER_POINT = 1;
pub const LISTS_IN_EVE_ORDER = false;

pub fn forWindow(window: WindowId) ?MonitorId {
    return idOf(displays.forRect(displays.windowRect(window.toInt()) orelse return null) orelse return null);
}

pub fn nearestTo(point: geometry.Point) ?MonitorId {
    return idOf(displays.forPoint(point) orelse return null);
}

pub fn rect(monitor: MonitorId) ?geometry.Rect {
    return (displays.find(monitor.toInt()) orelse return null).rect;
}

pub fn pixelSize(monitor: MonitorId) ?geometry.Size {
    return (rect(monitor) orelse return null).size();
}

pub fn workRect(monitor: MonitorId) ?geometry.Rect {
    return displays.workArea(rect(monitor) orelse return null);
}

/// From its EDID, else XRandR's name for it, usually the port's.
pub fn name(monitor: MonitorId, buffer: *[monitor_id.NAME_CAPACITY]u8) ?[]const u8 {
    const connection = connection_mod.current() orelse return "";
    const found = displays.find(monitor.toInt()) orelse return null;
    if (found.output) |output| {
        if (connection.outputProperty(output, connection.atoms.edid)) |property| {
            defer property.free();
            if (edid.monitorName(property.bytes())) |monitor_name| return copyInto(buffer, monitor_name);
        }
    }
    const atom_name = xlib.XGetAtomName(connection.display, found.name) orelse return "";
    defer _ = xlib.XFree(atom_name);
    return copyInto(buffer, std.mem.span(atom_name));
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

pub fn desktopRect() geometry.Rect {
    return displays.screenRect();
}

pub fn systemDpi() u32 {
    return displays.dpi();
}

fn copyInto(buffer: *[monitor_id.NAME_CAPACITY]u8, monitor_name: []const u8) []const u8 {
    const length = @min(monitor_name.len, buffer.len);
    @memcpy(buffer[0..length], monitor_name[0..length]);
    return buffer[0..length];
}

fn idOf(monitor: displays.Monitor) MonitorId {
    return .fromInt(monitor.name);
}
