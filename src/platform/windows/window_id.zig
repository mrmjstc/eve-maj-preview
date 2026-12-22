//! WindowId's questions and requests, answered by Win32.
const win32 = @import("win32.zig");
const handles = @import("handles.zig");
const window_id = @import("../window_id.zig");
const focus_grant = @import("focus_grant.zig");
const geometry = @import("../../util/geometry.zig");
const log = @import("../../log.zig");

const Transition = window_id.Transition;
const WindowId = window_id.WindowId;
const slog = log.Scoped("window_id");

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
    if (!win32.toBool(win32.PostMessageA(handles.hwndOf(window), win32.WM_CLOSE, 0, 0))) return error.CloseRequestFailed;
}

pub fn minimize(window: WindowId, transition: Transition) !void {
    show(handles.hwndOf(window), win32.SW_FORCEMINIMIZE, transition);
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
    if (!win32.toBool(win32.SetWindowPos(handles.hwndOf(window), win32.HWND_NOTOPMOST, top_left.x, top_left.y, size.width, size.height, flags))) return error.MoveFailed;
}

pub fn activate(window: WindowId, options: window_id.ActivateOptions) !void {
    const hwnd = handles.hwndOf(window);
    if (!win32.isWindow(hwnd)) return error.MissingWindow;
    const was_minimized = (try placementOf(hwnd)).showCmd == win32.SW_SHOWMINIMIZED;
    focus_grant.forceSetForegroundWindow(hwnd, .{ .locks = options.locks });
    // SW_RESTORE returns a maximized window to maximized.
    if (was_minimized) show(hwnd, win32.SW_RESTORE, options.transition);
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
    const ex_style = win32.GetWindowLongPtrA(hwnd, win32.GWL_EXSTYLE);
    return ex_style & win32.WS_EX_TOPMOST != 0 and !win32.isExplorerOwned(hwnd);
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
    if (!win32.toBool(win32.GetWindowPlacement(hwnd, &placement))) return error.PlacementFailed;
    return placement;
}

/// With `.instant`, turns the Windows minimize animation off around the call and puts the user's value back.
fn show(hwnd: win32.HWND, show_command: c_int, transition: Transition) void {
    switch (transition) {
        .system => _ = win32.ShowWindowAsync(hwnd, show_command),
        .instant => {
            const restore_to = turnOffAnimation();
            _ = win32.ShowWindowAsync(hwnd, show_command);
            if (restore_to) |user_setting| restoreAnimation(user_setting);
        },
    }
}

/// The user's setting to put back afterwards, or null if animation was already off or couldn't be turned off.
fn turnOffAnimation() ?i32 {
    const user_setting = minimizeAnimation() orelse {
        slog.warn("Failed to read the Windows minimize animation setting", .{});
        return null;
    };
    if (user_setting == 0) return null;
    if (!setMinimizeAnimation(0)) {
        slog.warn("Failed to turn off the Windows minimize animation", .{});
        return null;
    }
    return user_setting;
}

fn restoreAnimation(user_setting: i32) void {
    if (!setMinimizeAnimation(user_setting)) slog.err("Failed to restore the Windows minimize animation setting to {}", .{user_setting});
}

fn minimizeAnimation() ?i32 {
    var animation_info: win32.ANIMATIONINFO = .{ .cbSize = @sizeOf(win32.ANIMATIONINFO), .iMinAnimate = 0 };
    if (!win32.toBool(win32.SystemParametersInfoA(win32.SPI_GETANIMATION, @sizeOf(win32.ANIMATIONINFO), &animation_info, 0))) return null;
    return animation_info.iMinAnimate;
}

fn setMinimizeAnimation(value: i32) bool {
    var animation_info: win32.ANIMATIONINFO = .{ .cbSize = @sizeOf(win32.ANIMATIONINFO), .iMinAnimate = value };
    return win32.toBool(win32.SystemParametersInfoA(win32.SPI_SETANIMATION, @sizeOf(win32.ANIMATIONINFO), &animation_info, 0));
}
