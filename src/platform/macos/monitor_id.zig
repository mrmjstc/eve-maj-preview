//! MonitorId's lookups, answered by AppKit's screens; the ID is the display's own.
const native = @import("native.zig");
const displays = @import("displays.zig");
const monitor_id = @import("../monitor_id.zig");
const window_id = @import("../window_id.zig");
const geometry = @import("../../util/geometry.zig");

const MonitorId = monitor_id.MonitorId;
const Screen = displays.Screen;
const WindowId = window_id.WindowId;

pub const VIRTUALIZES_DPI = false;
pub const PIXELS_PER_POINT = displays.PIXELS_PER_POINT;
pub const LISTS_IN_EVE_ORDER = true;

pub fn forWindow(window: WindowId) ?MonitorId {
    return idOf(displays.forRect(window.frameRect() orelse return null));
}

pub fn nearestTo(point: geometry.Point) ?MonitorId {
    return idOf(displays.forPoint(point));
}

pub fn rect(monitor: MonitorId) ?geometry.Rect {
    return (displays.find(monitor.toInt()) orelse return null).rect;
}

/// Without the menu bar and the Dock.
pub fn workRect(monitor: MonitorId) ?geometry.Rect {
    return (displays.find(monitor.toInt()) orelse return null).work;
}

/// With the scale the screen has itself, unlike every other size here.
pub fn pixelSize(monitor: MonitorId) ?geometry.Size {
    var size: geometry.Point = undefined;
    if (!native.maj_screen_pixels(@intCast(monitor.toInt()), &size)) return null;
    return .{ .width = size.x, .height = size.y };
}

/// The one System Settings shows.
pub fn name(monitor: MonitorId, buffer: *[monitor_id.NAME_CAPACITY]u8) ?[]const u8 {
    const length = native.maj_screen_name(@intCast(monitor.toInt()), buffer, buffer.len);
    // Every screen has one, so this one has just gone.
    return if (length > 0) buffer[0..length] else null;
}

pub fn dpi(_: MonitorId) u32 {
    return displays.DPI;
}

pub fn list(buffer: *[monitor_id.MAX_COUNT]MonitorId) []MonitorId {
    var screens: [monitor_id.MAX_COUNT]Screen = undefined;
    const found = displays.list(&screens);
    for (found, buffer[0..found.len]) |screen, *id| id.* = .fromInt(screen.id);
    return buffer[0..found.len];
}

pub fn primary() ?MonitorId {
    var screens: [monitor_id.MAX_COUNT]Screen = undefined;
    const found = displays.list(&screens);
    return if (found.len > 0) .fromInt(found[0].id) else null;
}

pub fn desktopRect() geometry.Rect {
    var screens: [monitor_id.MAX_COUNT]Screen = undefined;
    const found = displays.list(&screens);
    if (found.len == 0) return .{ .left = 0, .top = 0, .right = 0, .bottom = 0 };
    var desktop = found[0].rect;
    for (found[1..]) |screen| {
        desktop = .{
            .left = @min(desktop.left, screen.rect.left),
            .top = @min(desktop.top, screen.rect.top),
            .right = @max(desktop.right, screen.rect.right),
            .bottom = @max(desktop.bottom, screen.rect.bottom),
        };
    }
    return desktop;
}

pub fn systemDpi() u32 {
    return displays.DPI;
}

fn idOf(screen: ?Screen) ?MonitorId {
    return .fromInt((screen orelse return null).id);
}
