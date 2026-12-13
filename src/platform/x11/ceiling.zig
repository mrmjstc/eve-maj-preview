//! Keeps the settings window clear of the app's own override-redirect windows while it's open with Always on Top, as Windows' topmost ceiling does.
const xlib = @import("xlib.zig");
const connection_mod = @import("connection.zig");
const cut_out = @import("cut_out.zig");
const displays = @import("displays.zig");
const geometry = @import("../../util/geometry.zig");
const log = @import("../../log.zig");

const Connection = connection_mod.Connection;
const slog = log.Scoped("ceiling");

/// The settings window while it's open and Always on Top; main thread only, as is every global here.
var g_window: ?xlib.Window = null;
/// Set when a window on the root moved, resized, showed or hid, so settle cuts the windows again once per turn.
var g_is_unsettled: bool = false;
/// Marks the app's windows kept clear of the ceiling; 0 until the first keepClear.
var g_context: xlib.XContext = 0;

/// One of the app's override-redirect windows, which then shows nothing over the ceiling; the tray menu isn't, as it opens over everything.
pub fn keepClear(connection: *const Connection, window: xlib.Window) void {
    if (g_context == 0) g_context = xlib.XrmUniqueQuark();
    // The data is only checked for, never read.
    if (xlib.XSaveContext(connection.display, window, g_context, connection) != 0) slog.warn("Failed to keep window {x} under the settings window", .{window});
}

/// Before `window` is destroyed.
pub fn forget(connection: *const Connection, window: xlib.Window) void {
    if (g_context == 0) return;
    _ = xlib.XDeleteContext(connection.display, window, g_context);
}

/// Null once the window closes or Always on Top is turned off; while set, the root reports every window that moves.
pub fn set(window: ?xlib.Window) void {
    const connection = connection_mod.current() orelse return;
    g_window = window;
    // Also when it's cleared, so the next settle takes the cuts away.
    g_is_unsettled = true;
    const mask = connection_mod.ROOT_EVENT_MASK | if (window != null) xlib.SubstructureNotifyMask else xlib.NoEventMask;
    _ = xlib.XSelectInput(connection.display, connection.root, mask);
}

/// Whether `event` was the root's report of a child changing, which only this module asks for.
pub fn handleEvent(event: *const xlib.XEvent) bool {
    const connection = connection_mod.current() orelse return false;
    if (event.xany.window != connection.root) return false;
    switch (event.type) {
        xlib.ConfigureNotify, xlib.MapNotify, xlib.UnmapNotify => g_is_unsettled = true,
        xlib.CreateNotify, xlib.DestroyNotify, xlib.ReparentNotify => {},
        else => return false,
    }
    return true;
}

/// Cuts the ceiling's rectangle out of each of the app's windows, or takes the cuts away without one; the main loop calls it before each wait.
pub fn settle(connection: *const Connection) void {
    if (!g_is_unsettled) return;
    g_is_unsettled = false;
    // Being lower in X's stack isn't enough, as KWin on Wayland draws override-redirect windows above every managed one.
    const cover = coverRect(connection);

    var root: xlib.Window = 0;
    var parent: xlib.Window = 0;
    var children: ?[*]xlib.Window = null;
    var child_count: c_uint = 0;
    if (xlib.XQueryTree(connection.display, connection.root, &root, &parent, &children, &child_count) == 0) {
        slog.debug("Failed to list the windows to keep clear of the settings window", .{});
        return;
    }
    const listed = children orelse return;
    defer _ = xlib.XFree(listed);
    for (listed[0..child_count]) |window| {
        if (isKeptClear(connection, window)) cutOut(connection, window, cover);
    }
}

/// The ceiling's place on the screen while it's shown; null without one.
fn coverRect(connection: *const Connection) ?geometry.Rect {
    const window = g_window orelse return null;
    var attributes: xlib.XWindowAttributes = undefined;
    if (xlib.XGetWindowAttributes(connection.display, window, &attributes) == 0 or attributes.map_state != xlib.IsViewable) return null;
    return displays.windowRect(window);
}

/// Shapes `window` to what `cover` leaves showing, or to its whole self without a cover over it.
fn cutOut(connection: *const Connection, window: xlib.Window, cover: ?geometry.Rect) void {
    var strips_buffer: [4]geometry.Rect = undefined;
    const strips = if (cover) |rect| uncoveredStrips(window, rect, &strips_buffer) else null;
    const shown = strips orelse {
        xlib.XFixesSetWindowShapeRegion(connection.display, window, xlib.ShapeBounding, 0, 0, xlib.None);
        return;
    };
    var rectangles: [4]xlib.XRectangle = undefined;
    for (shown, rectangles[0..shown.len]) |strip, *rectangle| {
        rectangle.* = .{ .x = @intCast(strip.left), .y = @intCast(strip.top), .width = @intCast(strip.right - strip.left), .height = @intCast(strip.bottom - strip.top) };
    }
    const region = xlib.XFixesCreateRegion(connection.display, &rectangles, @intCast(shown.len));
    defer xlib.XFixesDestroyRegion(connection.display, region);
    xlib.XFixesSetWindowShapeRegion(connection.display, window, xlib.ShapeBounding, 0, 0, region);
}

/// Null when `cover` misses the window, or its place can't be read.
fn uncoveredStrips(window: xlib.Window, cover: geometry.Rect, buffer: *[4]geometry.Rect) ?[]geometry.Rect {
    const rect = displays.windowRect(window) orelse return null;
    return cut_out.uncovered(rect, cover, buffer);
}

fn isKeptClear(connection: *const Connection, window: xlib.Window) bool {
    if (g_context == 0) return false;
    var data: ?*anyopaque = null;
    return xlib.XFindContext(connection.display, window, g_context, &data) == 0;
}
