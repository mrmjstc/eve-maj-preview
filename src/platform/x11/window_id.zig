//! WindowId's questions and requests, answered by the X server and the window manager.
const window_id = @import("../window_id.zig");
const connection_mod = @import("connection.zig");
const displays = @import("displays.zig");
const handles = @import("handles.zig");
const window_manager = @import("window_manager.zig");
const window_states = @import("window_states.zig");
const geometry = @import("../../util/geometry.zig");

const WindowId = window_id.WindowId;

pub fn exists(window: WindowId) bool {
    const connection = connection_mod.current() orelse return false;
    return window_states.exists(connection, handles.windowOf(window));
}

pub fn isMinimized(window: WindowId) bool {
    const connection = connection_mod.current() orelse return false;
    return window_states.isMinimized(connection, handles.windowOf(window));
}

pub fn isMaximized(window: WindowId) bool {
    const connection = connection_mod.current() orelse return false;
    return window_manager.isMaximized(connection, handles.windowOf(window));
}

pub fn frameRect(window: WindowId) ?geometry.Rect {
    const connection = connection_mod.current() orelse return null;
    return window_manager.frameRect(connection, handles.windowOf(window));
}

pub fn clientSize(window: WindowId) ?geometry.Size {
    const rect = displays.windowRect(handles.windowOf(window)) orelse return null;
    return rect.size();
}

pub fn requestClose(window: WindowId) !void {
    const connection = connection_mod.current() orelse return error.MissingConnection;
    try window_manager.requestClose(connection, handles.windowOf(window));
}

pub fn minimize(window: WindowId, _: window_id.Transition) !void {
    const connection = connection_mod.current() orelse return error.MissingConnection;
    try window_manager.minimize(connection, handles.windowOf(window));
}

pub fn restore(window: WindowId, _: window_id.Transition) !void {
    const connection = connection_mod.current() orelse return error.MissingConnection;
    try window_manager.restore(connection, handles.windowOf(window));
}

pub fn moveTo(window: WindowId, top_left: geometry.Point, frame_size: ?geometry.Size) !void {
    const connection = connection_mod.current() orelse return error.MissingConnection;
    if (frame_size) |size| return window_manager.moveResize(connection, handles.windowOf(window), top_left.x, top_left.y, size);
    try window_manager.moveTo(connection, handles.windowOf(window), top_left.x, top_left.y);
}

pub fn activate(window: WindowId, _: window_id.ActivateOptions) !void {
    const connection = connection_mod.current() orelse return error.MissingConnection;
    try window_manager.activate(connection, handles.windowOf(window));
}

pub fn restoreAnimation(_: WindowId) void {}

pub fn takeForeground(window: WindowId) !void {
    const connection = connection_mod.current() orelse return error.MissingConnection;
    try window_manager.activate(connection, handles.windowOf(window));
}

pub fn isOwn(window: WindowId) bool {
    const connection = connection_mod.current() orelse return false;
    return connection.isOwnWindow(handles.windowOf(window));
}

pub fn isDesktopShell(window: WindowId) bool {
    const connection = connection_mod.current() orelse return false;
    return window_manager.isDesktopShell(connection, handles.windowOf(window));
}

pub fn foreground() ?WindowId {
    const connection = connection_mod.current() orelse return null;
    return handles.windowIdOf(window_manager.activeWindow(connection) orelse return null);
}

pub fn isTopmostApp(_: WindowId) bool {
    return false;
}

pub fn raiseTaskbar(_: WindowId) void {}

pub fn putTaskbarBehind(_: WindowId) void {}

pub fn restoreTaskbar() void {}

pub fn unlockForeground() void {}

/// X reports every leave anyway, as the windows ask for LeaveNotify.
pub fn trackPointerLeave(_: window_id.OwnWindow) bool {
    return true;
}
