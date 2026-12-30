//! Tracks the app's own override-redirect windows, and keeps the settings window clear of them while it's open with Always on Top, as Windows' topmost ceiling does.
const xlib = @import("xlib.zig");
const connection_mod = @import("connection.zig");
const cut_out = @import("cut_out.zig");
const displays = @import("displays.zig");
const clock = @import("../clock.zig");
const geometry = @import("../../util/geometry.zig");
const log = @import("../../log.zig");

const Connection = connection_mod.Connection;
const slog = log.Scoped("ceiling");

/// Long enough to show every window whole first, as GNOME keeps its last cut of a window that loses its shape.
const RELEASE_DELAY_MS = 500;
/// The shape of a wholly covered window: outside it, as GNOME takes a shape without a rectangle for no shape at all.
const NOWHERE: geometry.Rect = .{ .left = -1, .top = -1, .right = 0, .bottom = 0 };

/// The settings window while it's open and Always on Top; main thread only.
var g_window: ?xlib.Window = null;
/// Set when the ceiling or a window on the root changed, so settle cuts the windows again once per turn; main thread only.
var g_is_unsettled: bool = false;
/// When settle last showed the windows whole, until release drops their shapes; null otherwise, main thread only.
var g_whole_since: ?clock.Ticks = null;
/// Marks the app's windows kept clear of the ceiling, 0 until the first keepClear; main thread only.
var g_context: xlib.XContext = 0;

/// Keeps one of the app's override-redirect windows from showing over the ceiling; not for the tray menu, which opens over everything.
pub fn keepClear(connection: *const Connection, window: xlib.Window) void {
    if (g_context == 0) g_context = xlib.XrmUniqueQuark();
    // The data is only checked for, never read.
    if (xlib.XSaveContext(connection.display, @backingInt(window), g_context, connection) != 0) slog.warn("Failed to keep window {x} under the settings window", .{window});
}

/// Before `window` is destroyed.
pub fn forget(connection: *const Connection, window: xlib.Window) void {
    if (g_context == 0) return;
    _ = xlib.XDeleteContext(connection.display, @backingInt(window), g_context);
}

/// The bottom window on screen of those kept clear, leaving out `except`; null if there's no other.
pub fn lowestShown(connection: *const Connection, except: xlib.Window) ?xlib.Window {
    const listed = rootChildren(connection) orelse return null;
    defer _ = xlib.XFree(listed.ptr);
    for (listed) |window| {
        if (window != except and isKeptClear(connection, window) and isViewable(connection, window)) return window;
    }
    return null;
}

/// Null once the window closes or Always on Top is turned off.
pub fn set(window: ?xlib.Window) void {
    const connection = connection_mod.current() orelse return;
    g_window = window;
    // Also when it's cleared, so the next settle takes the cuts away.
    g_is_unsettled = true;
    // The root reports every window that moves, until release turns that off.
    _ = xlib.XSelectInput(connection.display, connection.root, connection_mod.ROOT_EVENT_MASK | xlib.SubstructureNotifyMask);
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

/// Cuts the ceiling's rectangle out of each window kept clear of it, or shows them whole without one; the main loop calls it before each wait.
pub fn settle(connection: *const Connection) void {
    if (!g_is_unsettled) return release(connection);
    g_is_unsettled = false;
    // Being lower in X's stack isn't enough, as KWin and GNOME draw override-redirect windows above every managed one.
    const cover = coverRect(connection);
    g_whole_since = if (cover == null) clock.Ticks.now() else null;
    const listed = rootChildren(connection) orelse return;
    defer _ = xlib.XFree(listed.ptr);
    var corner = [_]xlib.XRectangle{.{ .x = 0, .y = 0, .width = 1, .height = 1 }};
    const drawn = xlib.XFixesCreateRegion(connection.display, &corner, corner.len);
    defer xlib.XFixesDestroyRegion(connection.display, drawn);
    for (listed) |window| {
        if (!isKeptClear(connection, window)) continue;
        cutOut(connection, window, cover);
        // GNOME keeps showing a window's old shape until the window is drawn in, so it's told that it was.
        xlib.XDamageAdd(connection.display, window.drawable(), drawn);
    }
}

/// Drops the shapes settle showed the windows whole with, as they would cut a window off once it grows.
fn release(connection: *const Connection) void {
    const whole_since = g_whole_since orelse return;
    if (clock.Ticks.now().elapsedSince(whole_since) < RELEASE_DELAY_MS) return;
    // One of them may just have changed size, and its new size must show whole first.
    _ = xlib.XSync(connection.display, 0);
    if (connection.hasEvents()) return;
    g_whole_since = null;
    if (g_window == null) _ = xlib.XSelectInput(connection.display, connection.root, connection_mod.ROOT_EVENT_MASK);
    const listed = rootChildren(connection) orelse return;
    defer _ = xlib.XFree(listed.ptr);
    for (listed) |window| {
        if (isKeptClear(connection, window)) xlib.XFixesSetWindowShapeRegion(connection.display, window, xlib.ShapeBounding, 0, 0, .none);
    }
}

/// Every window on the root, the bottom one first, for the caller to XFree; null if there are none or they can't be listed.
fn rootChildren(connection: *const Connection) ?[]xlib.Window {
    var root: xlib.Window = .none;
    var parent: xlib.Window = .none;
    var children: ?[*]xlib.Window = null;
    var child_count: c_uint = 0;
    if (xlib.XQueryTree(connection.display, connection.root, &root, &parent, &children, &child_count) == 0) {
        slog.debug("Failed to list the windows on the root", .{});
        return null;
    }
    const listed = children orelse return null;
    return listed[0..child_count];
}

/// The ceiling's place on the screen while it's shown; null without one.
fn coverRect(connection: *const Connection) ?geometry.Rect {
    const window = g_window orelse return null;
    if (!isViewable(connection, window)) return null;
    return displays.windowRect(window);
}

fn isViewable(connection: *const Connection, window: xlib.Window) bool {
    var attributes: xlib.XWindowAttributes = undefined;
    return xlib.XGetWindowAttributes(connection.display, window, &attributes) != 0 and attributes.map_state == xlib.IsViewable;
}

/// Shapes `window` to what `cover` leaves showing, or to its whole self without a cover over it.
fn cutOut(connection: *const Connection, window: xlib.Window, cover: ?geometry.Rect) void {
    const rect = displays.windowRect(window) orelse return;
    var strips_buffer: [4]geometry.Rect = undefined;
    const strips = if (cover) |covered| cut_out.uncovered(rect, covered, &strips_buffer) else null;
    const whole = [_]geometry.Rect{rect.relativeTo(rect.topLeft())};
    var shown: []const geometry.Rect = strips orelse &whole;
    if (shown.len == 0) shown = &.{NOWHERE};
    var rectangles: [4]xlib.XRectangle = undefined;
    for (shown, rectangles[0..shown.len]) |strip, *rectangle| {
        rectangle.* = .{ .x = @intCast(strip.left), .y = @intCast(strip.top), .width = @intCast(strip.width()), .height = @intCast(strip.height()) };
    }
    const region = xlib.XFixesCreateRegion(connection.display, &rectangles, @intCast(shown.len));
    defer xlib.XFixesDestroyRegion(connection.display, region);
    xlib.XFixesSetWindowShapeRegion(connection.display, window, xlib.ShapeBounding, 0, 0, region);
}

fn isKeptClear(connection: *const Connection, window: xlib.Window) bool {
    if (g_context == 0) return false;
    var data: ?*anyopaque = null;
    return xlib.XFindContext(connection.display, @backingInt(window), g_context, &data) == 0;
}
