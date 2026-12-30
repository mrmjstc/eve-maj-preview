//! Windows' overlay window: a layered, topmost popup that lets clicks through.
const win32 = @import("win32.zig");
const gdi_overlay = @import("gdi_overlay.zig");
const screen_capture = @import("screen_capture.zig");
const topmost = @import("topmost.zig");
const overlay_bitmap = @import("../overlay_bitmap.zig");
const geometry = @import("../../util/geometry.zig");
const log = @import("../../log.zig");

const OverlayBitmap = overlay_bitmap.OverlayBitmap;
const slog = log.Scoped("overlay_window");

const WINDOW_CLASS_NAME = "EVE_OVERLAY_WINDOW_CLASS";

pub const OverlayWindow = struct {
    hwnd: ?win32.HWND = null,

    pub fn deinit(self: *OverlayWindow) void {
        if (self.hwnd) |hwnd| _ = win32.DestroyWindow(hwnd);
        self.hwnd = null;
    }

    pub fn show(self: *OverlayWindow, rect: geometry.Rect, bitmap: *const OverlayBitmap) void {
        const hwnd = self.placed(rect) orelse return;
        gdi_overlay.presentLayered(hwnd, &bitmap.impl, 255);
        _ = win32.ShowWindow(hwnd, win32.SW_SHOWNOACTIVATE);
    }

    pub fn hide(self: *const OverlayWindow) void {
        if (self.hwnd) |hwnd| _ = win32.ShowWindow(hwnd, win32.SW_HIDE);
    }

    /// Moved to `rect`, or made there on first use; null, logged, if it can't be made.
    fn placed(self: *OverlayWindow, rect: geometry.Rect) ?win32.HWND {
        if (self.hwnd) |hwnd| {
            _ = win32.SetWindowPos(hwnd, topmost.insertAfter(), rect.left, rect.top, rect.width(), rect.height(), win32.SWP_NOACTIVATE);
            topmost.restoreCeiling();
            return hwnd;
        }
        const instance = win32.GetModuleHandleA(null) orelse {
            slog.err("Failed to get the module handle for an overlay window: error {d}", .{win32.GetLastError()});
            return null;
        };
        Class.register(instance) catch |err| {
            slog.err("Failed to register the overlay window class: {}", .{err});
            return null;
        };
        const hwnd = win32.CreateWindowExA(
            win32.WS_EX_LAYERED | win32.WS_EX_TOPMOST | win32.WS_EX_TOOLWINDOW | win32.WS_EX_NOACTIVATE | win32.WS_EX_TRANSPARENT,
            WINDOW_CLASS_NAME,
            "",
            win32.WS_POPUP,
            rect.left,
            rect.top,
            rect.width(),
            rect.height(),
            null,
            null,
            instance,
            null,
        ) orelse {
            slog.err("Failed to create an overlay window: error {d}", .{win32.GetLastError()});
            return null;
        };
        screen_capture.follow(hwnd);
        self.hwnd = hwnd;
        return hwnd;
    }
};

const Class = gdi_overlay.WindowClass(WINDOW_CLASS_NAME, win32.DefWindowProcA);
