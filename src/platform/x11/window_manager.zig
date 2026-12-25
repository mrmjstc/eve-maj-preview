//! What the app asks of the X11 window manager through EWMH: which window is active, whether one is minimized or maximized, and activating, minimizing, maximizing, moving, resizing or closing one.
const std = @import("std");
const xlib = @import("xlib.zig");
const connection_mod = @import("connection.zig");
const displays = @import("displays.zig");
const geometry = @import("../../util/geometry.zig");
const log = @import("../../log.zig");

const Connection = connection_mod.Connection;
const slog = log.Scoped("window_manager");

/// EWMH's source indication for a request from a pager, which window managers honour without focus-stealing checks.
const SOURCE_PAGER = 2;
/// _NET_MOVERESIZE_WINDOW's flags: the frame's top-left corner as the reference point, with x and y given, from a pager.
const MOVE_FLAGS = NORTH_WEST_GRAVITY | (1 << 8) | (1 << 9) | (SOURCE_PAGER << 12);
/// MOVE_FLAGS with the width and height given too.
const MOVE_RESIZE_FLAGS = MOVE_FLAGS | (1 << 10) | (1 << 11);
const NORTH_WEST_GRAVITY = 1;
/// _NET_WM_STATE's action to take a state off.
const STATE_REMOVE = 0;
const STATE_ADD = 1;
/// The button a resize handed to the window manager follows.
const RESIZE_BUTTON = 1;

/// Which edge or corner startResize drags, as _NET_WM_MOVERESIZE numbers them.
pub const ResizeEdge = enum(c_long) { top_left = 0, top = 1, top_right = 2, right = 3, bottom_right = 4, bottom = 5, bottom_left = 6, left = 7 };

/// _NET_ACTIVE_WINDOW as last read, which may name no window.
const Active = struct { window: ?xlib.Window };

/// How far the window manager's frame reaches past the client on each side.
const Extents = struct { left: i32 = 0, right: i32 = 0, top: i32 = 0, bottom: i32 = 0 };

/// A minimized window activate restored, to focus once the window manager shows it; main thread only.
var g_restoring: ?xlib.Window = null;
/// Kept until the root window reports _NET_ACTIVE_WINDOW changed, as several callers ask each tick; main thread only.
var g_active: ?Active = null;

/// Null when no window is active, or the window manager doesn't say.
pub fn activeWindow(connection: *const Connection) ?xlib.Window {
    if (g_active) |active| return active.window;
    const window = readActiveWindow(connection);
    g_active = .{ .window = window };
    return window;
}

/// The desktop or one of its panels, by EWMH's window type.
pub fn isDesktopShell(connection: *const Connection, window: xlib.Window) bool {
    var types = connection.property(window, connection.atoms.net_wm_window_type, xlib.XA_ATOM) orelse return false;
    defer types.deinit();
    for (types.longs()) |window_type| {
        if (window_type == connection.atoms.net_wm_window_type_desktop or window_type == connection.atoms.net_wm_window_type_dock) return true;
    }
    return false;
}

pub fn isMinimized(connection: *const Connection, window: xlib.Window) bool {
    return hasState(connection, window, connection.atoms.net_wm_state_hidden);
}

/// True if it's maximized across, down or both.
pub fn isMaximized(connection: *const Connection, window: xlib.Window) bool {
    return hasState(connection, window, connection.atoms.net_wm_state_maximized_horz) or hasState(connection, window, connection.atoms.net_wm_state_maximized_vert);
}

/// Through the ICCCM's iconify request, which every window manager takes.
pub fn minimize(connection: *const Connection, window: xlib.Window) !void {
    if (xlib.XIconifyWindow(connection.display, window, xlib.XDefaultScreen(connection.display)) == 0) return error.IconifyFailed;
}

/// Back from minimized, which activates it as Windows' restore does, and from maximized.
pub fn restore(connection: *const Connection, window: xlib.Window) !void {
    if (isMinimized(connection, window)) try activate(connection, window);
    if (!isMaximized(connection, window)) return;
    const atoms = connection.atoms;
    try sendToWindowManager(connection, window, atoms.net_wm_state, .{ STATE_REMOVE, @intCast(atoms.net_wm_state_maximized_horz), @intCast(atoms.net_wm_state_maximized_vert), SOURCE_PAGER, 0 });
}

/// Maximizes it both ways, or restores it from maximized either way.
pub fn toggleMaximized(connection: *const Connection, window: xlib.Window) !void {
    const atoms = connection.atoms;
    const action: c_long = if (isMaximized(connection, window)) STATE_REMOVE else STATE_ADD;
    try sendToWindowManager(connection, window, atoms.net_wm_state, .{ action, @intCast(atoms.net_wm_state_maximized_horz), @intCast(atoms.net_wm_state_maximized_vert), SOURCE_PAGER, 0 });
}

/// Keeps it above other windows, or stops keeping it there.
pub fn setAbove(connection: *const Connection, window: xlib.Window, is_above: bool) !void {
    var attributes: xlib.XWindowAttributes = undefined;
    if (xlib.XGetWindowAttributes(connection.display, window, &attributes) == 0) return error.GetAttributesFailed;
    // The window manager reads an unmapped window's states as it maps it, and ignores requests until then.
    if (attributes.map_state == xlib.IsUnmapped) {
        if (!is_above) {
            _ = xlib.XDeleteProperty(connection.display, window, connection.atoms.net_wm_state);
            return;
        }
        const states = [_]xlib.Atom{connection.atoms.net_wm_state_above};
        _ = xlib.XChangeProperty(connection.display, window, connection.atoms.net_wm_state, xlib.XA_ATOM, 32, xlib.PropModeReplace, std.mem.sliceAsBytes(&states).ptr, states.len);
        return;
    }
    const action: c_long = if (is_above) STATE_ADD else STATE_REMOVE;
    try sendToWindowManager(connection, window, connection.atoms.net_wm_state, .{ action, @intCast(connection.atoms.net_wm_state_above), 0, SOURCE_PAGER, 0 });
}

/// Hands the window manager a resize from `edge`, under the pointer held at `x`, `y` on the screen.
pub fn startResize(connection: *const Connection, window: xlib.Window, edge: ResizeEdge, x: i32, y: i32) !void {
    // The window manager grabs the pointer itself, which the press's implicit grab would refuse it.
    _ = xlib.XUngrabPointer(connection.display, xlib.CurrentTime);
    try sendToWindowManager(connection, window, connection.atoms.net_wm_moveresize, .{ x, y, @backingInt(edge), RESIZE_BUTTON, SOURCE_PAGER });
}

/// Places the window manager's frame, not the client inside it, with its top-left corner at `x`, `y`, as Windows places a window.
pub fn moveTo(connection: *const Connection, window: xlib.Window, x: i32, y: i32) !void {
    try sendToWindowManager(connection, window, connection.atoms.net_moveresize_window, .{ MOVE_FLAGS, x, y, 0, 0 });
}

/// moveTo, and sizes the frame to `frame_size`; the request sizes the client, so the frame's extents are taken off it.
pub fn moveResize(connection: *const Connection, window: xlib.Window, x: i32, y: i32, frame_size: geometry.Size) !void {
    const extents = frameExtents(connection, window);
    const width = frame_size.width - extents.left - extents.right;
    const height = frame_size.height - extents.top - extents.bottom;
    if (width < 1 or height < 1) return error.InvalidSize;
    try sendToWindowManager(connection, window, connection.atoms.net_moveresize_window, .{ MOVE_RESIZE_FLAGS, x, y, width, height });
}

/// The window manager's frame around the client, or the client alone without _NET_FRAME_EXTENTS; null if it's gone.
pub fn frameRect(connection: *const Connection, window: xlib.Window) ?geometry.Rect {
    const client = displays.windowRect(window) orelse return null;
    const extents = frameExtents(connection, window);
    return .{ .left = client.left - extents.left, .right = client.right + extents.right, .top = client.top - extents.top, .bottom = client.bottom + extents.bottom };
}

/// Raises and focuses `window`, restoring it if it's minimized; a restored window is focused through handleEvent.
pub fn activate(connection: *const Connection, window: xlib.Window) !void {
    // Xfwm4 restores a minimized window without focusing it, so it's asked again once the window shows.
    g_restoring = if (isMinimized(connection, window)) window else null;
    try requestActive(connection, window);
}

/// Forgets the active window when it changes; focuses a window activate restored once it shows, with its events selected by ProcessWatch.
pub fn handleEvent(event: *const xlib.XEvent) void {
    const connection = connection_mod.current() orelse return;
    if (event.type == xlib.PropertyNotify and event.xproperty.window == connection.root and event.xproperty.atom == connection.atoms.net_active_window) g_active = null;
    const window = g_restoring orelse return;
    if (event.type != xlib.PropertyNotify or event.xproperty.window != window or event.xproperty.atom != connection.atoms.net_wm_state) return;
    if (isMinimized(connection, window)) return;
    g_restoring = null;
    requestActive(connection, window) catch |err| slog.warn("Failed to focus restored window {x}: {}", .{ window, err });
}

/// Asks the window's app to close it, as its close button would; the app may still refuse.
pub fn requestClose(connection: *const Connection, window: xlib.Window) !void {
    try sendToWindowManager(connection, window, connection.atoms.net_close_window, .{ xlib.CurrentTime, SOURCE_PAGER, 0, 0, 0 });
}

/// All zero without _NET_FRAME_EXTENTS.
fn frameExtents(connection: *const Connection, window: xlib.Window) Extents {
    var property = connection.property(window, connection.atoms.net_frame_extents, xlib.XA_CARDINAL) orelse return .{};
    defer property.deinit();
    const sides = property.longs();
    if (sides.len < 4) return .{};
    var widths: [4]i32 = undefined;
    for (sides[0..4], &widths) |side, *width| width.* = std.math.cast(i32, side) orelse return .{};
    // Left, right, top and bottom, in that order.
    return .{ .left = widths[0], .right = widths[1], .top = widths[2], .bottom = widths[3] };
}

fn requestActive(connection: *const Connection, window: xlib.Window) !void {
    try sendToWindowManager(connection, window, connection.atoms.net_active_window, .{ SOURCE_PAGER, xlib.CurrentTime, 0, 0, 0 });
}

fn sendToWindowManager(connection: *const Connection, window: xlib.Window, message_type: xlib.Atom, data: [5]c_long) !void {
    var event: xlib.XEvent = .{ .xclient = .{
        .type = xlib.ClientMessage,
        .serial = 0,
        .send_event = 1,
        .display = connection.display,
        .window = window,
        .message_type = message_type,
        .format = 32,
        .data = data,
    } };
    if (xlib.XSendEvent(connection.display, connection.root, 0, xlib.SubstructureRedirectMask | xlib.SubstructureNotifyMask, &event) == 0) return error.SendEventFailed;
    connection.flush();
}

fn readActiveWindow(connection: *const Connection) ?xlib.Window {
    var active = connection.property(connection.root, connection.atoms.net_active_window, xlib.XA_WINDOW) orelse return null;
    defer active.deinit();
    const window = active.longs()[0];
    return if (window == 0) null else window;
}

fn hasState(connection: *const Connection, window: xlib.Window, wanted: xlib.Atom) bool {
    var states = connection.property(window, connection.atoms.net_wm_state, xlib.XA_ATOM) orelse return false;
    defer states.deinit();
    for (states.longs()) |state| {
        if (state == wanted) return true;
    }
    return false;
}
