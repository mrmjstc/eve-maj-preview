//! WindowId's questions and requests, answered by the X server and the window manager.
const window_id = @import("../window_id.zig");
const connection_mod = @import("connection.zig");
const displays = @import("displays.zig");
const window_manager = @import("window_manager.zig");
const window_states = @import("window_states.zig");
const geometry = @import("../../util/geometry.zig");

const WindowId = window_id.WindowId;

pub fn exists(window: WindowId) bool {
    const connection = connection_mod.current() orelse return false;
    return window_states.exists(connection, window.toInt());
}

pub fn isMinimized(window: WindowId) bool {
    const connection = connection_mod.current() orelse return false;
    return window_states.isMinimized(connection, window.toInt());
}

pub fn isMaximized(window: WindowId) bool {
    const connection = connection_mod.current() orelse return false;
    return window_manager.isMaximized(connection, window.toInt());
}

pub fn frameRect(window: WindowId) ?geometry.Rect {
    const connection = connection_mod.current() orelse return null;
    return window_manager.frameRect(connection, window.toInt());
}

pub fn clientSize(window: WindowId) ?geometry.Size {
    const rect = displays.windowRect(window.toInt()) orelse return null;
    return rect.size();
}

pub fn requestClose(window: WindowId) !void {
    const connection = connection_mod.current() orelse return error.MissingConnection;
    try window_manager.requestClose(connection, window.toInt());
}

pub fn minimize(window: WindowId, _: window_id.Transition) !void {
    const connection = connection_mod.current() orelse return error.MissingConnection;
    try window_manager.minimize(connection, window.toInt());
}

pub fn restore(window: WindowId, _: window_id.Transition) !void {
    const connection = connection_mod.current() orelse return error.MissingConnection;
    try window_manager.restore(connection, window.toInt());
}

pub fn moveTo(window: WindowId, top_left: geometry.Point, frame_size: ?geometry.Size) !void {
    const connection = connection_mod.current() orelse return error.MissingConnection;
    if (frame_size) |size| return window_manager.moveResize(connection, window.toInt(), top_left.x, top_left.y, size);
    try window_manager.moveTo(connection, window.toInt(), top_left.x, top_left.y);
}

pub fn activate(window: WindowId, _: window_id.ActivateOptions) !void {
    const connection = connection_mod.current() orelse return error.MissingConnection;
    try window_manager.activate(connection, window.toInt());
}

pub fn restoreAnimation(_: WindowId) void {}

pub fn takeForeground(window: WindowId) !void {
    const connection = connection_mod.current() orelse return error.MissingConnection;
    try window_manager.activate(connection, window.toInt());
}

pub fn isOwn(window: WindowId) bool {
    const connection = connection_mod.current() orelse return false;
    return connection.isOwnWindow(window.toInt());
}

pub fn isDesktopShell(window: WindowId) bool {
    const connection = connection_mod.current() orelse return false;
    return window_manager.isDesktopShell(connection, window.toInt());
}

pub fn foreground() ?WindowId {
    const connection = connection_mod.current() orelse return null;
    return .fromInt(window_manager.activeWindow(connection) orelse return null);
}

pub fn isTopmostApp(_: WindowId) bool {
    return false;
}

pub fn unlockForeground() void {}

/// X reports every leave anyway, as the windows ask for LeaveNotify.
pub fn trackPointerLeave(_: window_id.OwnWindow) bool {
    return true;
}
