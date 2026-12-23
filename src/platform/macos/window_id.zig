//! WindowId's questions and requests, answered by the window server and Accessibility; the ID is the window server's number.
const native = @import("native.zig");
const window_id = @import("../window_id.zig");
const geometry = @import("../../util/geometry.zig");

const WindowId = window_id.WindowId;

pub fn exists(window: WindowId) bool {
    return find(window) != null or isOwn(window);
}

pub fn isMinimized(window: WindowId) bool {
    return native.maj_client_is_minimized(window.toInt());
}

/// A client in a full-screen space, which can't be moved; a zoomed one is only a large window.
pub fn isMaximized(window: WindowId) bool {
    return native.maj_client_is_full_screen(window.toInt());
}

pub fn frameRect(window: WindowId) ?geometry.Rect {
    var rect: geometry.Rect = undefined;
    if (native.maj_window_rect(window.toInt(), &rect)) return rect;
    return (find(window) orelse return null).rect;
}

/// The title bar included, as the window server doesn't tell them apart.
pub fn clientSize(window: WindowId) ?geometry.Size {
    return (frameRect(window) orelse return null).size();
}

pub fn requestClose(window: WindowId) !void {
    if (!native.maj_client_close(window.toInt())) return error.CloseFailed;
}

pub fn minimize(window: WindowId, _: window_id.Transition) !void {
    if (!native.maj_client_set_minimized(window.toInt(), true)) return error.MinimizeFailed;
}

pub fn restore(window: WindowId, _: window_id.Transition) !void {
    if (isMinimized(window)) {
        if (!native.maj_client_set_minimized(window.toInt(), false)) return error.RestoreFailed;
    } else if (isMaximized(window)) {
        if (!native.maj_client_leave_full_screen(window.toInt())) return error.RestoreFailed;
    }
}

pub fn moveTo(window: WindowId, top_left: geometry.Point, frame_size: ?geometry.Size) !void {
    const size: ?*const geometry.Size = if (frame_size) |*size| size else null;
    if (!native.maj_client_set_rect(window.toInt(), top_left, size)) return error.MoveFailed;
}

pub fn activate(window: WindowId, _: window_id.ActivateOptions) !void {
    if (!native.maj_client_activate(window.toInt())) return error.ActivateFailed;
}

pub fn restoreAnimation(_: WindowId) void {}

pub fn takeForeground(window: WindowId) !void {
    if (!isOwn(window)) return activate(window, .{});
    native.maj_window_take_keyboard(window.toInt());
}

pub fn isOwn(window: WindowId) bool {
    return native.maj_window_is_own(window.toInt());
}

pub fn isDesktopShell(_: WindowId) bool {
    return false;
}

pub fn foreground() ?WindowId {
    const window = native.maj_foreground_window();
    return if (window == 0) null else .fromInt(window);
}

pub fn isTopmostApp(_: WindowId) bool {
    return false;
}

pub fn unlockForeground() void {}

/// Every leave is reported anyway.
pub fn trackPointerLeave(_: window_id.OwnWindow) bool {
    return true;
}

fn find(window: WindowId) ?native.ClientWindow {
    var found: native.ClientWindow = undefined;
    return if (native.maj_client_window(window.toInt(), &found)) found else null;
}
