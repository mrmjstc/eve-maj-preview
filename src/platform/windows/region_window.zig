//! Windows' side of the region select's window: a topmost layered popup that takes the foreground, with the system's cursors.
const std = @import("std");
const win32 = @import("win32.zig");
const event_decoder = @import("event_decoder.zig");
const focus_grant = @import("focus_grant.zig");
const gdi_overlay = @import("gdi_overlay.zig");
const os_error = @import("os_error.zig");
const screen_capture = @import("screen_capture.zig");
const overlay_bitmap = @import("../overlay_bitmap.zig");
const region_window = @import("../region_window.zig");
const geometry = @import("../../util/geometry.zig");
const log = @import("../../log.zig");

const Cursor = region_window.Cursor;
const Handler = region_window.Handler;
const OverlayBitmap = overlay_bitmap.OverlayBitmap;
const slog = log.Scoped("region_select");

const WINDOW_CLASS_NAME = "EVE_REGION_SELECT_CLASS";

const CURSOR_IDS: std.EnumArray(Cursor, win32.LPCSTR) = .init(.{
    .arrow = win32.IDC_ARROW,
    .crosshair = win32.IDC_CROSS,
    .hand = win32.IDC_HAND,
    .text = win32.IDC_IBEAM,
    .move = win32.IDC_SIZEALL,
    .resize_horizontal = win32.IDC_SIZEWE,
    .resize_vertical = win32.IDC_SIZENS,
    .resize_diagonal_down = win32.IDC_SIZENWSE,
    .resize_diagonal_up = win32.IDC_SIZENESW,
});

/// Its window finds it through GWLP_USERDATA, so it must stay put once opened.
pub const RegionWindow = struct {
    /// Created on first use, then kept hidden between selections for the rest of the run.
    hwnd: ?win32.HWND = null,
    handler: ?Handler = null,
    /// Loaded with the class; null for one that failed, which leaves the class's arrow.
    cursors: std.EnumArray(Cursor, ?win32.HCURSOR) = .initFill(null),
    is_class_registered: bool = false,

    pub fn open(self: *RegionWindow, rect: geometry.Rect, handler: Handler) !void {
        const instance = win32.GetModuleHandleA(null) orelse return os_error.last(.err, error.GetModuleHandleFailed);
        try self.registerClass(instance);
        self.handler = handler;
        const width = rect.width();
        const height = rect.height();
        if (self.hwnd) |hwnd| {
            _ = win32.SetWindowPos(hwnd, win32.HWND_TOPMOST, rect.left, rect.top, width, height, win32.SWP_NOACTIVATE);
            return;
        }
        const created = win32.CreateWindowExA(
            win32.WS_EX_LAYERED | win32.WS_EX_TOPMOST | win32.WS_EX_TOOLWINDOW,
            WINDOW_CLASS_NAME,
            "",
            win32.WS_POPUP,
            rect.left,
            rect.top,
            width,
            height,
            null,
            null,
            instance,
            null,
        ) orelse return os_error.last(.err, error.CreateWindowFailed);
        errdefer _ = win32.DestroyWindow(created);
        screen_capture.follow(created);
        // A previous 0 and a failure look alike but for the last error.
        win32.SetLastError(0);
        if (win32.SetWindowLongPtrA(created, win32.GWLP_USERDATA, @bitCast(@intFromPtr(self))) == 0 and win32.GetLastError() != 0) return os_error.last(.err, error.SetWindowLongPtrFailed);
        // Kept only once it can find this RegionWindow, so a window that would ignore input isn't reused.
        self.hwnd = created;
    }

    pub fn present(self: *const RegionWindow, bitmap: *const OverlayBitmap) void {
        const hwnd = self.hwnd orelse return;
        gdi_overlay.presentLayered(hwnd, &bitmap.impl, 255);
    }

    pub fn reveal(self: *const RegionWindow) void {
        const hwnd = self.hwnd orelse return;
        _ = win32.ShowWindow(hwnd, win32.SW_SHOW);
        grabForegroundFocus(hwnd);
    }

    pub fn hide(self: *const RegionWindow) void {
        if (self.hwnd) |hwnd| _ = win32.ShowWindow(hwnd, win32.SW_HIDE);
    }

    pub fn setCursor(self: *const RegionWindow, cursor: Cursor) bool {
        _ = win32.SetCursor(self.cursors.get(cursor) orelse return false);
        return true;
    }

    pub fn capturePointer(self: *const RegionWindow) void {
        if (self.hwnd) |hwnd| _ = win32.SetCapture(hwnd);
    }

    pub fn releasePointer(self: *const RegionWindow) void {
        _ = self;
        _ = win32.ReleaseCapture();
    }

    pub fn deinit(self: *RegionWindow) void {
        if (self.hwnd) |hwnd| _ = win32.DestroyWindow(hwnd);
        self.hwnd = null;
    }

    fn registerClass(self: *RegionWindow, instance: win32.HINSTANCE) !void {
        if (self.is_class_registered) return;
        for (std.enums.values(Cursor)) |cursor| {
            self.cursors.set(cursor, win32.LoadCursorA(null, CURSOR_IDS.get(cursor)) orelse blk: {
                slog.warn("Failed to load the '{s}' cursor for the region overlay: error {d}", .{ @tagName(cursor), win32.GetLastError() });
                break :blk null;
            });
        }
        try gdi_overlay.registerWindowClass(instance, windowProc, WINDOW_CLASS_NAME, null);
        self.is_class_registered = true;
    }
};

/// Attaches to the foreground thread so Windows' foreground lock can't refuse SetForegroundWindow, which would leave Escape going nowhere.
fn grabForegroundFocus(hwnd: win32.HWND) void {
    const current_thread = win32.GetCurrentThreadId();
    var attached = false;
    var foreground_thread: win32.DWORD = 0;

    if (win32.GetForegroundWindow()) |foreground| {
        foreground_thread = win32.GetWindowThreadProcessId(foreground, null);
        if (foreground_thread != 0 and foreground_thread != current_thread) {
            attached = win32.toBool(win32.AttachThreadInput(current_thread, foreground_thread, win32.TRUE));
        }
    }

    _ = focus_grant.setForegroundWindow(hwnd);
    _ = win32.BringWindowToTop(hwnd);
    _ = win32.SetFocus(hwnd);

    if (attached) {
        _ = win32.AttachThreadInput(current_thread, foreground_thread, win32.FALSE);
    }
}

/// The RegionWindow the window was created for, which open stores as soon as the window exists.
fn regionWindowOf(hwnd: win32.HWND) ?*RegionWindow {
    const user_data = win32.GetWindowLongPtrA(hwnd, win32.GWLP_USERDATA);
    if (user_data == 0) return null;
    return @ptrFromInt(@as(usize, @bitCast(user_data)));
}

fn windowProc(hwnd: win32.HWND, msg: win32.UINT, wParam: win32.WPARAM, lParam: win32.LPARAM) callconv(.c) win32.LRESULT {
    const region = regionWindowOf(hwnd) orelse return win32.DefWindowProcA(hwnd, msg, wParam, lParam);
    const handler = region.handler orelse return win32.DefWindowProcA(hwnd, msg, wParam, lParam);
    const event = event_decoder.fromMessage(msg, wParam, lParam) orelse return win32.DefWindowProcA(hwnd, msg, wParam, lParam);
    if (!handler.handle(handler.context, event)) return win32.DefWindowProcA(hwnd, msg, wParam, lParam);
    return event_decoder.handledResult(event);
}
