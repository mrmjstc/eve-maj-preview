//! Windows' side of the configuration window: knots' window subclassed so the host sees its messages first, placed as it's created, and styled, stacked and timed through Win32.
const win32 = @import("win32.zig");
const handles = @import("handles.zig");
const event_decoder = @import("event_decoder.zig");
const dialog_window = @import("../dialog_window.zig");
const focus_grant = @import("focus_grant.zig");
const gdi_overlay = @import("gdi_overlay.zig");
const panel_window = @import("panel_window.zig");
const screen_capture = @import("screen_capture.zig");
const key_capture = @import("../key_capture.zig");
const topmost = @import("topmost.zig");
const mailbox_mod = @import("../mailbox.zig");
const monitor_id = @import("../monitor_id.zig");
const vk = @import("../virtual_keys.zig");
const window_id = @import("../window_id.zig");
const geometry = @import("../../util/geometry.zig");
const log = @import("../../log.zig");

const CaptureInput = key_capture.CaptureInput;
const Route = dialog_window.Route;
const WindowId = window_id.WindowId;
const slog = log.Scoped("dialog_window");

pub const HOOKS_KNOTS_LOOP = false;
pub const REPORTS_MOVE_END = true;

pub const DialogWindow = struct {
    route: Route,
    hwnd: ?win32.HWND = null,
    /// knots' window procedure, which the subclass forwards to.
    knots_proc: isize = 0,
    /// The least client area in logical pixels, which WM_GETMINMAXINFO keeps a resize to.
    minimum: geometry.Size = .{ .width = 0, .height = 0 },
    /// Where placeWindowHook puts the window knots creates, while it's being created.
    spawn_position: ?geometry.Point = null,
    spawn_hook: ?win32.HHOOK = null,

    pub fn init(route: Route) DialogWindow {
        return .{ .route = route };
    }

    /// Through a CBT hook on the next top-level window this thread creates.
    pub fn beginPlacement(self: *DialogWindow, position: geometry.Point) bool {
        g_window = self;
        self.spawn_position = position;
        self.spawn_hook = win32.SetWindowsHookExA(win32.WH_CBT, placeWindowHook, null, win32.GetCurrentThreadId()) orelse {
            slog.warn("Failed to place the configuration window as it opens, it will move there once shown: error {d}", .{win32.GetLastError()});
            self.spawn_position = null;
            return false;
        };
        return true;
    }

    pub fn endPlacement(self: *DialogWindow) void {
        if (self.spawn_hook) |hook| _ = win32.UnhookWindowsHookEx(hook);
        self.spawn_hook = null;
        self.spawn_position = null;
    }

    /// `raw_window` is an HWND; `mailbox` is unused, as Windows times the window itself.
    pub fn attach(self: *DialogWindow, raw_window: usize, position: ?geometry.Point, mailbox: ?mailbox_mod.Mailbox) void {
        _ = mailbox;
        const hwnd: win32.HWND = @ptrFromInt(raw_window);
        g_window = self;
        self.hwnd = hwnd;
        screen_capture.follow(hwnd);
        self.knots_proc = win32.SetWindowLongPtrW(hwnd, win32.GWLP_WNDPROC, @bitCast(@intFromPtr(&windowProc)));
        if (self.knots_proc == 0) slog.err("Failed to subclass the configuration window, so it won't ask about unsaved changes on close or remember its position: error {d}", .{win32.GetLastError()});
        setIcon(hwnd);
        if (position) |point| _ = win32.SetWindowPos(hwnd, win32.HWND_NOTOPMOST, point.x, point.y, 0, 0, win32.SWP_NOSIZE | win32.SWP_NOZORDER | win32.SWP_NOACTIVATE);
    }

    /// Its timers went with the window.
    pub fn detach(self: *DialogWindow) void {
        topmost.setCeiling(null);
        self.hwnd = null;
    }

    /// Also darkens the system menu.
    pub fn styleFrame(self: *const DialogWindow, border_argb: u32) void {
        const hwnd = self.hwnd orelse return;
        setWindowAttribute(hwnd, win32.DWMWA_USE_IMMERSIVE_DARK_MODE, 1);
        setWindowAttribute(hwnd, win32.DWMWA_BORDER_COLOR, gdi_overlay.toColorRef(border_argb));
    }

    /// Never, as DWM frames it.
    pub fn drawsOwnFrame(self: *const DialogWindow) bool {
        _ = self;
        return false;
    }

    /// The window closes after the current message is handled.
    pub fn requestClose(self: *const DialogWindow) void {
        const hwnd = self.hwnd orelse return;
        if (!win32.toBool(win32.PostMessageA(hwnd, win32.WM_CLOSE, 0, 0))) {
            slog.warn("Failed to close the knots configuration window: error {d}", .{win32.GetLastError()});
        }
    }

    pub fn pickerOwner(self: *const DialogWindow) ?WindowId {
        return handles.optionalWindowIdOf(self.hwnd);
    }

    pub fn setAlwaysOnTop(self: *const DialogWindow, is_enabled: bool) void {
        const hwnd = self.hwnd orelse return;
        const insert_after = if (is_enabled) win32.HWND_TOPMOST else win32.HWND_NOTOPMOST;
        _ = win32.SetWindowPos(hwnd, insert_after, 0, 0, 0, 0, win32.SWP_NOMOVE | win32.SWP_NOSIZE | win32.SWP_NOACTIVATE);
        topmost.setCeiling(if (is_enabled) hwnd else null);
    }

    pub fn startTimer(self: *const DialogWindow, id: usize, interval_ms: u32) !void {
        const hwnd = self.hwnd orelse return error.MissingWindow;
        if (win32.SetTimer(hwnd, id, interval_ms, null) == 0) return error.SetTimerFailed;
    }

    pub fn stopTimer(self: *const DialogWindow, id: usize) void {
        const hwnd = self.hwnd orelse return;
        _ = win32.KillTimer(hwnd, id);
    }

    pub fn focus(self: *const DialogWindow) void {
        const hwnd = self.hwnd orelse return;
        if (win32.toBool(win32.IsIconic(hwnd))) _ = win32.ShowWindow(hwnd, win32.SW_RESTORE);
        _ = focus_grant.setForegroundWindow(hwnd);
    }

    pub fn setMinimumSize(self: *DialogWindow, minimum: geometry.Size) void {
        self.minimum = minimum;
    }

    /// With Windows' frame around it, and capped to the work area of the monitor it's on.
    fn minimumOuterSize(self: *const DialogWindow, hwnd: win32.HWND) geometry.Size {
        const dpi = win32.GetDpiForWindow(hwnd);
        const scale = geometry.dpiToScale(dpi);
        const outer = panel_window.outerSize(geometry.scalePixels(self.minimum.width, scale), geometry.scalePixels(self.minimum.height, scale), dpi);
        const monitor: ?monitor_id.MonitorId = .forWindow(handles.windowIdOf(hwnd));
        const work_area = (if (monitor) |found| found.workRect() else null) orelse return outer;
        return .{ .width = @min(outer.width, work_area.width()), .height = @min(outer.height, work_area.height()) };
    }

    pub fn widen(self: *const DialogWindow, change: i32) void {
        const hwnd = self.hwnd orelse return;
        var rect: geometry.Rect = undefined;
        if (!win32.toBool(win32.GetWindowRect(hwnd, &rect))) {
            slog.warn("Failed to read the configuration window's size: error {d}", .{win32.GetLastError()});
            return;
        }
        const dpi = win32.GetDpiForWindow(hwnd);
        const scale = geometry.dpiToScale(if (dpi == 0) geometry.DEFAULT_DPI else dpi);
        const width = rect.width() + geometry.scalePixels(change, scale);
        const monitor: ?monitor_id.MonitorId = .forWindow(handles.windowIdOf(hwnd));
        const bounds = (if (monitor) |found| found.rect() else null) orelse rect;
        const x = @max(bounds.left, @min(rect.left, bounds.right - width));
        _ = win32.SetWindowPos(hwnd, win32.HWND_NOTOPMOST, x, rect.top, width, rect.height(), win32.SWP_NOZORDER | win32.SWP_NOACTIVATE);
    }

    pub fn topLeft(self: *const DialogWindow) ?geometry.Point {
        const hwnd = self.hwnd orelse return null;
        var rect: geometry.Rect = undefined;
        if (!win32.toBool(win32.GetWindowRect(hwnd, &rect))) {
            slog.warn("Failed to read the configuration window's position: error {d}", .{win32.GetLastError()});
            return null;
        }
        return rect.topLeft();
    }
};

/// The one window subclassed, which its procedure finds through this; main thread only.
var g_window: ?*DialogWindow = null;

pub fn showError(message: [*:0]const u8) void {
    _ = win32.MessageBoxA(null, message, "EVE-Maj Preview", win32.MB_OK | win32.MB_ICONERROR);
}

/// One message whatever the error, since a graphics driver update is Windows' fix for each.
pub fn showStartError(_: anyerror) void {
    showError("The settings window couldn't start. It needs a graphics driver with Vulkan 1.3 support; updating the graphics driver usually fixes this.");
}

/// Places the first top-level window created while installed, which is knots' own, then stands aside.
fn placeWindowHook(nCode: c_int, wParam: win32.WPARAM, lParam: win32.LPARAM) callconv(.c) win32.LRESULT {
    const window = g_window orelse return win32.CallNextHookEx(null, nCode, wParam, lParam);
    if (nCode == win32.HCBT_CREATEWND) {
        if (window.spawn_position) |position| {
            const create: *win32.CBT_CREATEWND = win32.lparamToPointer(win32.CBT_CREATEWND, lParam);
            if (create.lpcs.hwndParent == null) {
                create.lpcs.x = position.x;
                create.lpcs.y = position.y;
                window.spawn_position = null;
            }
        }
    }
    return win32.CallNextHookEx(window.spawn_hook, nCode, wParam, lParam);
}

/// Hands the route what a hotkey field records, then the window's events, before knots sees them.
fn windowProc(hwnd: win32.HWND, msg: win32.UINT, wParam: win32.WPARAM, lParam: win32.LPARAM) callconv(.c) win32.LRESULT {
    // attach installs it, so there's always a window; without one there's no knots procedure to forward to either.
    const window = g_window orelse return win32.DefWindowProcA(hwnd, msg, wParam, lParam);
    if (msg == win32.WM_GETMINMAXINFO) {
        const minimum = window.minimumOuterSize(hwnd);
        win32.lparamToPointer(win32.MINMAXINFO, lParam).ptMinTrackSize = .{ .x = minimum.width, .y = minimum.height };
        return 0;
    }
    const route = window.route;
    if (captureInput(msg, wParam, lParam)) |input| {
        if (route.handle(route.context, .{ .capture = input })) return 0;
    }
    if (event_decoder.fromMessage(msg, wParam, lParam)) |event| {
        if (route.handle(route.context, .{ .event = event })) return event_decoder.handledResult(event);
    }
    return win32.CallWindowProcW(window.knots_proc, hwnd, msg, wParam, lParam);
}

/// Null for a message recording doesn't take; Alt combos and F10 are included.
fn captureInput(msg: win32.UINT, wParam: win32.WPARAM, lParam: win32.LPARAM) ?CaptureInput {
    return switch (msg) {
        win32.WM_KEYDOWN, win32.WM_SYSKEYDOWN => .{ .key_down = .{ .key = @truncate(wParam), .is_extended = lParam & win32.KEY_EXTENDED_BIT != 0 } },
        win32.WM_KEYUP, win32.WM_SYSKEYUP => {
            const key: u32 = @truncate(wParam);
            return .{ .key_up = .{ .key = key, .is_fake_shift = key == vk.VK_SHIFT and isFakeShiftRelease(lParam) } };
        },
        win32.WM_MBUTTONUP => .{ .button_up = vk.VK_MBUTTON },
        win32.WM_XBUTTONUP => .{ .button_up = if (@as(u16, @truncate(wParam >> 16)) == win32.XBUTTON1) vk.VK_XBUTTON1 else vk.VK_XBUTTON2 },
        win32.WM_MOUSEWHEEL => .{ .wheel = win32.wheelDelta(@truncate(wParam)) },
        else => null,
    };
}

/// Marked extended, or followed by a queued numpad navigation key-down.
fn isFakeShiftRelease(lParam: win32.LPARAM) bool {
    if (lParam & win32.KEY_EXTENDED_BIT != 0) return true;
    var next: win32.MSG = undefined;
    if (!win32.toBool(win32.PeekMessageA(&next, null, win32.WM_KEYDOWN, win32.WM_KEYDOWN, win32.PM_NOREMOVE))) return false;
    return next.lParam & win32.KEY_EXTENDED_BIT == 0 and vk.numpadForNavigation(@truncate(next.wParam)) != null;
}

fn setIcon(hwnd: win32.HWND) void {
    const instance = win32.GetModuleHandleA(null) orelse {
        slog.warn("Failed to load the app icon for the configuration window: error {d}", .{win32.GetLastError()});
        return;
    };
    const icon = win32.LoadIconA(instance, @ptrFromInt(win32.APP_ICON_ID)) orelse {
        slog.warn("Failed to load the app icon for the configuration window", .{});
        return;
    };
    _ = win32.SendMessageA(hwnd, win32.WM_SETICON, win32.ICON_BIG, win32.pointerToLparam(icon));
    _ = win32.SendMessageA(hwnd, win32.WM_SETICON, win32.ICON_SMALL, win32.pointerToLparam(icon));
}

/// Every attribute set here is a DWORD-sized BOOL or COLORREF.
fn setWindowAttribute(hwnd: win32.HWND, attribute: win32.DWORD, value: win32.DWORD) void {
    const result = win32.DwmSetWindowAttribute(hwnd, attribute, &value, @sizeOf(win32.DWORD));
    // Debug only: Windows 10 rejects the border colour and keeps its own frame.
    if (result < 0) slog.debug("Failed to set window attribute {d}: HRESULT 0x{x}", .{ attribute, @as(u32, @bitCast(result)) });
}
