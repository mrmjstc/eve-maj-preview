//! The X11 handles behind WindowId, OwnWindow and MonitorId, which shared code holds as plain values.
const std = @import("std");
const xlib = @import("xlib.zig");
const monitor_id = @import("../monitor_id.zig");
const window_id = @import("../window_id.zig");

const MonitorId = monitor_id.MonitorId;
const OwnWindow = window_id.OwnWindow;
const WindowId = window_id.WindowId;

pub fn windowIdOf(window: xlib.Window) WindowId {
    return .fromInt(@backingInt(window));
}

pub fn ownWindowOf(window: xlib.Window) OwnWindow {
    return .fromInt(@backingInt(window));
}

/// For an OwnWindow, pass its windowId().
pub fn windowOf(window: WindowId) xlib.Window {
    return @fromBackingInt(window.toInt());
}

/// `name` is XRandR's name for the monitor.
pub fn monitorIdOf(name: xlib.Atom) MonitorId {
    return .fromInt(@backingInt(name));
}

/// XRandR's name for the monitor.
pub fn monitorNameOf(monitor: MonitorId) xlib.Atom {
    return @fromBackingInt(monitor.toInt());
}

test "a window ID round-trips through its X window" {
    const window: xlib.Window = @fromBackingInt(0x1230);
    try std.testing.expectEqual(window, windowOf(windowIdOf(window)));
    try std.testing.expectEqual(0x1230, windowIdOf(window).toInt());
}

test "an own window keeps its value as a WindowId" {
    const window: xlib.Window = @fromBackingInt(0x4560);
    try std.testing.expectEqual(windowIdOf(window), ownWindowOf(window).windowId());
}

test "a monitor ID round-trips through its name" {
    const name: xlib.Atom = @fromBackingInt(0x2340);
    try std.testing.expectEqual(name, monitorNameOf(monitorIdOf(name)));
}
