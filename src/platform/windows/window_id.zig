//! WindowId's questions and requests, answered by Win32.
const win32 = @import("win32.zig");
const handles = @import("handles.zig");
const window_id = @import("../window_id.zig");
const focus_grant = @import("focus_grant.zig");
const os_error = @import("os_error.zig");
const topmost = @import("topmost.zig");
const geometry = @import("../../util/geometry.zig");
const log = @import("../../log.zig");

const Transition = window_id.Transition;
const WindowId = window_id.WindowId;
const slog = log.Scoped("window_id");

/// What onMinimizeAnswer is handed back with the client's answer.
const MinimizeRequest = packed struct(u2) {
    is_instant: bool,
    had_focus: bool,
};

/// The window last switched to, unless it's been asked to minimize since; main thread only.
var g_activated: ?win32.HWND = null;

pub fn exists(window: WindowId) bool {
    return win32.isWindow(handles.hwndOf(window));
}

pub fn isMinimized(window: WindowId) bool {
    return win32.isWindowIconic(handles.hwndOf(window));
}

pub fn isMaximized(window: WindowId) bool {
    return win32.isWindowZoomed(handles.hwndOf(window));
}

pub fn frameRect(window: WindowId) ?geometry.Rect {
    var rect: geometry.Rect = undefined;
    if (!win32.toBool(win32.GetWindowRect(handles.hwndOf(window), &rect))) return null;
    return rect;
}

pub fn clientSize(window: WindowId) ?geometry.Size {
    var rect: geometry.Rect = undefined;
    if (!win32.toBool(win32.GetClientRect(handles.hwndOf(window), &rect))) return null;
    return rect.size();
}

pub fn requestClose(window: WindowId) !void {
    if (!win32.toBool(win32.PostMessageA(handles.hwndOf(window), win32.WM_CLOSE, 0, 0))) return os_error.last(.warn, error.CloseRequestFailed);
}

pub fn minimize(window: WindowId, transition: Transition) !void {
    const hwnd = handles.hwndOf(window);
    if (g_activated == hwnd) g_activated = null;
    const request: MinimizeRequest = .{ .is_instant = transition == .instant, .had_focus = win32.GetForegroundWindow() == hwnd };
    // Asked for an answer first, as a frozen client would queue the minimize and carry it out after the user has switched to it.
    if (win32.toBool(win32.SendMessageCallbackA(hwnd, win32.WM_NULL, 0, 0, onMinimizeAnswer, @as(u2, @bitCast(request))))) return;
    return os_error.last(.warn, error.MinimizeRequestFailed);
}

pub fn restore(window: WindowId, transition: Transition) !void {
    const hwnd = handles.hwndOf(window);
    const placement = try placementOf(hwnd);
    const is_minimized = placement.showCmd == win32.SW_SHOWMINIMIZED;
    if (is_minimized or placement.showCmd == win32.SW_SHOWMAXIMIZED) show(hwnd, win32.SW_RESTORE, transition);
    // Minimized from maximized, the first restore only brings it back maximized.
    if (is_minimized and placement.flags & win32.WPF_RESTORETOMAXIMIZED != 0) show(hwnd, win32.SW_RESTORE, transition);
}

pub fn moveTo(window: WindowId, top_left: geometry.Point, frame_size: ?geometry.Size) !void {
    const size: geometry.Size = frame_size orelse .{ .width = 0, .height = 0 };
    const sizing: win32.UINT = if (frame_size == null) win32.SWP_NOSIZE else 0;
    const flags = sizing | win32.SWP_NOZORDER | win32.SWP_NOACTIVATE | win32.SWP_ASYNCWINDOWPOS;
    if (!win32.toBool(win32.SetWindowPos(handles.hwndOf(window), win32.HWND_NOTOPMOST, top_left.x, top_left.y, size.width, size.height, flags))) return os_error.last(.warn, error.MoveFailed);
}

pub fn activate(window: WindowId, options: window_id.ActivateOptions) !void {
    const hwnd = handles.hwndOf(window);
    if (!win32.isWindow(hwnd)) return error.MissingWindow;
    const was_minimized = (try placementOf(hwnd)).showCmd == win32.SW_SHOWMINIMIZED;
    g_activated = hwnd;
    focus_grant.forceSetForegroundWindow(hwnd, .{ .locks = options.locks });
    // SW_RESTORE returns a maximized window to maximized.
    if (was_minimized) show(hwnd, win32.SW_RESTORE, options.transition);
}

pub fn restoreAnimation(window: WindowId) void {
    setAnimation(handles.hwndOf(window), .system);
}

pub fn takeForeground(window: WindowId) !void {
    if (!focus_grant.setForegroundWindow(handles.hwndOf(window))) return error.ForegroundRefused;
}

pub fn isOwn(window: WindowId) bool {
    return win32.isOwnProcessWindow(handles.hwndOf(window));
}

pub fn isDesktopShell(window: WindowId) bool {
    return win32.isDesktopShellWindow(handles.hwndOf(window));
}

pub fn foreground() ?WindowId {
    return handles.optionalWindowIdOf(win32.GetForegroundWindow());
}

pub fn isTopmostApp(window: WindowId) bool {
    const hwnd = handles.hwndOf(window);
    return win32.isWindowTopmost(hwnd) and !win32.isExplorerOwned(hwnd);
}

pub fn raiseTaskbar(window: WindowId) void {
    topmost.raiseTaskbar(handles.hwndOf(window));
}

pub fn putTaskbarBehind(window: WindowId) void {
    topmost.lowerTaskbar(handles.hwndOf(window));
}

pub fn restoreTaskbar() void {
    topmost.lowerTaskbar(win32.HWND_NOTOPMOST);
}

pub fn unlockForeground() void {
    focus_grant.unlock();
}

pub fn trackPointerLeave(own: window_id.OwnWindow) bool {
    return win32.trackMouseLeave(handles.hwndOf(own.windowId()));
}

fn placementOf(hwnd: win32.HWND) !win32.WINDOWPLACEMENT {
    var placement: win32.WINDOWPLACEMENT = undefined;
    placement.length = @sizeOf(win32.WINDOWPLACEMENT);
    if (!win32.toBool(win32.GetWindowPlacement(hwnd, &placement))) return os_error.last(.err, error.PlacementFailed);
    return placement;
}

/// Minimizes the client now that it answers, unless the user has switched to it since.
fn onMinimizeAnswer(hwnd: win32.HWND, _: win32.UINT, data: usize, _: win32.LRESULT) callconv(.c) void {
    // Called for a client that closed without answering too.
    if (!win32.isWindow(hwnd)) return;
    const request: MinimizeRequest = @bitCast(@as(u2, @truncate(data)));
    const has_gained_focus = !request.had_focus and win32.GetForegroundWindow() == hwnd;
    if (g_activated == hwnd or has_gained_focus) {
        slog.debug("Dropping a minimize of window {x}, switched to since", .{@intFromPtr(hwnd)});
        return;
    }
    show(hwnd, win32.SW_FORCEMINIMIZE, if (request.is_instant) .instant else .system);
}

/// The animation is set first and left that way, since the client carries out the show later, on its own thread.
fn show(hwnd: win32.HWND, show_command: c_int, transition: Transition) void {
    setAnimation(hwnd, transition);
    _ = win32.ShowWindowAsync(hwnd, show_command);
}

fn setAnimation(hwnd: win32.HWND, transition: Transition) void {
    const is_disabled: win32.BOOL = switch (transition) {
        .system => win32.FALSE,
        .instant => win32.TRUE,
    };
    const result = win32.DwmSetWindowAttribute(hwnd, win32.DWMWA_TRANSITIONS_FORCEDISABLED, &is_disabled, @sizeOf(win32.BOOL));
    if (result < 0) slog.warn("Failed to turn a client's window animation {s}: HRESULT 0x{x}", .{ if (transition == .instant) "off" else "on", @as(u32, @bitCast(result)) });
}
