//! Windows' thumbnail windows: two layered popups, the DWM preview's and the text overlay's, placed together through DeferWindowPos.
const std = @import("std");
const win32 = @import("win32.zig");
const handles = @import("handles.zig");
const event_decoder = @import("event_decoder.zig");
const gdi_overlay = @import("gdi_overlay.zig");
const os_error = @import("os_error.zig");
const screen_capture = @import("screen_capture.zig");
const monitor_id = @import("../monitor_id.zig");
const overlay_bitmap = @import("../overlay_bitmap.zig");
const thumbnail_windows = @import("../thumbnail_windows.zig");
const topmost = @import("topmost.zig");
const window_id = @import("../window_id.zig");
const dirty_rows = @import("../../util/dirty_rows.zig");
const geometry = @import("../../util/geometry.zig");
const log = @import("../../log.zig");

const CreateOptions = thumbnail_windows.CreateOptions;
const Handler = thumbnail_windows.Handler;
const MonitorId = monitor_id.MonitorId;
const NativeEvent = thumbnail_windows.NativeEvent;
const OverlayBitmap = overlay_bitmap.OverlayBitmap;
const OwnWindow = window_id.OwnWindow;
const Size = geometry.Size;
const WindowId = window_id.WindowId;
const slog = log.Scoped("thumbnail_windows");

pub const DRAWS_WHILE_HIDDEN = true;

/// Shared by every pair, the thumbnails' and the hover zoom's.
const WINDOW_CLASS_NAME = "EVE_THUMBNAIL_CLASS";
const TEXT_WINDOW_CLASS_NAME = "EVE_TEXT_OVERLAY_CLASS";
/// The window property on both windows that holds the source client's HWND.
const SOURCE_HWND_PROP = "SOURCE_HWND";

pub const Pair = struct {
    picture: win32.HWND,
    /// Layered, drawn by present.
    overlay: win32.HWND,

    pub fn init(allocator: std.mem.Allocator, options: CreateOptions) !Pair {
        const instance = win32.GetModuleHandleA(null) orelse return os_error.last(.err, error.GetModuleHandleFailed);
        const title = try allocator.dupeSentinel(u8, options.title orelse "", 0);
        defer allocator.free(title);

        const picture = try createLayered(instance, WINDOW_CLASS_NAME, title, options);
        errdefer _ = win32.DestroyWindow(picture);
        if (!win32.toBool(win32.SetLayeredWindowAttributes(picture, 0, options.opacity, win32.LWA_ALPHA))) return os_error.last(.err, error.SetLayeredWindowAttributesFailed);
        screen_capture.follow(picture);
        // Its own error name, since the error is the log's only clue to which window failed.
        const overlay = createLayered(instance, TEXT_WINDOW_CLASS_NAME, title, options) catch return error.CreateTextWindowFailed;
        errdefer _ = win32.DestroyWindow(overlay);
        screen_capture.follow(overlay);

        if (options.source) |source| {
            if (!win32.toBool(win32.SetPropA(picture, SOURCE_HWND_PROP, handles.hwndOf(source)))) return os_error.last(.err, error.SetPropFailed);
            if (!win32.toBool(win32.SetPropA(overlay, SOURCE_HWND_PROP, handles.hwndOf(source)))) return os_error.last(.err, error.SetPropFailed);
        }
        return .{ .picture = picture, .overlay = overlay };
    }

    pub fn deinit(self: *Pair) void {
        _ = win32.DestroyWindow(self.overlay);
        _ = win32.DestroyWindow(self.picture);
    }

    pub fn pictureWindow(self: *const Pair) OwnWindow {
        return handles.ownWindowOf(self.picture);
    }

    pub fn owns(self: *const Pair, window: OwnWindow) bool {
        const hwnd = handles.hwndOf(window.windowId());
        return hwnd == self.picture or hwnd == self.overlay;
    }

    pub fn exists(self: *const Pair) bool {
        return win32.isWindow(self.picture) and win32.isWindow(self.overlay);
    }

    pub fn isShown(self: *const Pair) bool {
        return win32.isWindowVisible(self.picture);
    }

    pub fn isShownAs(self: *const Pair, is_shown: bool) bool {
        return win32.isWindowVisible(self.picture) == is_shown and win32.isWindowVisible(self.overlay) == is_shown;
    }

    pub fn show(self: *const Pair, is_shown: bool) void {
        const show_command: c_int = if (is_shown) win32.SW_SHOWNA else win32.SW_HIDE;
        // ShowWindow is a slow kernel call even when nothing changes, and every render calls this.
        if (win32.isWindowVisible(self.picture) != is_shown) topmost.show(self.picture, show_command);
        if (win32.isWindowVisible(self.overlay) != is_shown) topmost.show(self.overlay, show_command);
    }

    pub fn showPictureAt(self: *const Pair, rect: geometry.Rect) void {
        _ = win32.SetWindowPos(self.picture, topmost.insertAfter(), rect.left, rect.top, rect.width(), rect.height(), win32.SWP_NOACTIVATE | win32.SWP_SHOWWINDOW);
        topmost.restoreFront();
    }

    pub fn showOverlayAt(self: *const Pair, rect: geometry.Rect) void {
        _ = win32.SetWindowPos(self.overlay, topmost.insertAfter(), rect.left, rect.top, rect.width(), rect.height(), win32.SWP_NOACTIVATE | win32.SWP_SHOWWINDOW);
        topmost.restoreFront();
        _ = win32.UpdateWindow(self.overlay);
    }

    pub fn isOverlayShown(self: *const Pair) bool {
        return win32.isWindowVisible(self.overlay);
    }

    pub fn hide(self: *const Pair) void {
        _ = win32.ShowWindow(self.overlay, win32.SW_HIDE);
        _ = win32.ShowWindow(self.picture, win32.SW_HIDE);
    }

    pub fn screenRect(self: *const Pair) ?geometry.Rect {
        var rect: geometry.Rect = undefined;
        if (!win32.toBool(win32.GetWindowRect(self.picture, &rect))) return null;
        return rect;
    }

    pub fn clientSize(self: *const Pair) ?Size {
        var rect: geometry.Rect = undefined;
        if (!win32.toBool(win32.GetClientRect(self.picture, &rect))) return null;
        return rect.size();
    }

    pub fn moveTo(self: *const Pair, x: i32, y: i32, size: ?Size) void {
        const width = if (size) |s| s.width else 0;
        const height = if (size) |s| s.height else 0;
        const size_flag: u32 = if (size == null) win32.SWP_NOSIZE else 0;
        _ = win32.SetWindowPos(self.picture, win32.HWND_NOTOPMOST, x, y, width, height, size_flag | win32.SWP_NOZORDER | win32.SWP_NOACTIVATE);
        // Read back, since moving the picture onto a monitor with another DPI has already resized it.
        const placed: geometry.Rect = self.screenRect() orelse .fromSized(.{ .left = x, .top = y, .width = width, .height = height });
        _ = win32.SetWindowPos(self.overlay, topmost.insertAfter(), placed.left, placed.top, placed.width(), placed.height(), size_flag | win32.SWP_NOACTIVATE);
        topmost.restoreFront();
    }

    pub fn resize(self: *const Pair, size: Size) void {
        // HWND_TOP doesn't compile against the non-allowzero HWND; SWP_NOZORDER ignores it anyway.
        _ = win32.SetWindowPos(self.picture, win32.HWND_NOTOPMOST, 0, 0, size.width, size.height, win32.SWP_NOMOVE | win32.SWP_NOZORDER | win32.SWP_NOACTIVATE);
    }

    /// Skipped when it's already `opacity`, as setting it redraws the window, which flashes black before the fill is painted.
    pub fn setOpacity(self: *const Pair, opacity: u8) void {
        var current: win32.BYTE = 0;
        var flags: win32.DWORD = 0;
        const is_known = win32.toBool(win32.GetLayeredWindowAttributes(self.picture, null, &current, &flags));
        if (is_known and flags & win32.LWA_ALPHA != 0 and current == opacity) return;
        _ = win32.SetLayeredWindowAttributes(self.picture, 0, opacity, win32.LWA_ALPHA);
    }

    pub fn setClickThrough(self: *const Pair, is_click_through: bool) void {
        win32.setClickThroughStyle(self.picture, is_click_through);
        win32.setClickThroughStyle(self.overlay, is_click_through);
    }

    /// Kept in the picture's GWLP_USERDATA for its WM_ERASEBKGND, plus one so that 0 means none and the class's black brush paints it.
    pub fn setBackground(self: *const Pair, color: u32) void {
        _ = win32.SetWindowLongPtrA(self.picture, win32.GWLP_USERDATA, @as(isize, color) + 1);
    }

    pub fn repaint(self: *const Pair, color: u32) void {
        self.setBackground(color);
        _ = win32.InvalidateRect(self.picture, null, win32.TRUE);
        _ = win32.UpdateWindow(self.picture);
    }

    pub fn present(self: *const Pair, bitmap: *const OverlayBitmap, opacity: u8) void {
        gdi_overlay.presentLayered(self.overlay, &bitmap.impl, opacity);
    }

    pub fn presentRows(self: *const Pair, bitmap: *const OverlayBitmap, opacity: u8, rows: dirty_rows.Band) void {
        gdi_overlay.presentLayeredRows(self.overlay, &bitmap.impl, opacity, rows);
    }

    pub fn dpi(self: *const Pair) u32 {
        return win32.GetDpiForWindow(self.picture);
    }

    pub fn monitor(self: *const Pair) ?MonitorId {
        return handles.optionalMonitorIdOf(win32.MonitorFromWindow(self.picture, win32.MONITOR_DEFAULTTONEAREST));
    }

    pub fn pictureId(self: *const Pair) usize {
        return @intFromPtr(self.picture);
    }
};

/// Queued with DeferWindowPos and applied as one DWM update.
pub const Batch = struct {
    /// Null once a step failed, after which DeferWindowPos has freed it.
    hdwp: ?win32.HDWP,
    /// From topmost.insertAfter, looked up once for the whole batch.
    insert_after: win32.HWND,

    pub fn begin(pair_count: usize) ?Batch {
        if (pair_count == 0) return null;
        // Room for the hover zoom's pair too.
        const hdwp = win32.BeginDeferWindowPos(@intCast((pair_count + 1) * 2)) orelse {
            slog.warn("Failed to start moving or showing the thumbnails together: error {d}", .{win32.GetLastError()});
            return null;
        };
        return .{ .hdwp = hdwp, .insert_after = topmost.insertAfter() };
    }

    pub fn place(self: *Batch, pair: *const Pair, x: i32, y: i32, size: ?Size) bool {
        const hdwp = self.hdwp orelse return false;
        const width = if (size) |s| s.width else 0;
        const height = if (size) |s| s.height else 0;
        const size_flag: u32 = if (size == null) win32.SWP_NOSIZE else 0;
        const after_picture = win32.DeferWindowPos(hdwp, pair.picture, win32.HWND_NOTOPMOST, x, y, width, height, size_flag | win32.SWP_NOZORDER | win32.SWP_NOACTIVATE);
        return self.advance(if (after_picture) |next| win32.DeferWindowPos(next, pair.overlay, self.insert_after, x, y, width, height, size_flag | win32.SWP_NOACTIVATE) else null);
    }

    pub fn raise(self: *Batch, pair: *const Pair) bool {
        const hdwp = self.hdwp orelse return false;
        const after_picture = self.deferRaise(hdwp, pair.picture, 0);
        return self.advance(if (after_picture) |next| self.deferRaise(next, pair.overlay, 0) else null);
    }

    pub fn show(self: *Batch, pair: *const Pair) bool {
        const hdwp = self.hdwp orelse return false;
        const after_picture = self.deferRaise(hdwp, pair.picture, win32.SWP_SHOWWINDOW);
        return self.advance(if (after_picture) |next| self.deferRaise(next, pair.overlay, win32.SWP_SHOWWINDOW) else null);
    }

    pub fn hide(self: *Batch, pair: *const Pair) bool {
        const hdwp = self.hdwp orelse return false;
        const after_overlay = deferHide(hdwp, pair.overlay);
        return self.advance(if (after_overlay) |next| deferHide(next, pair.picture) else null);
    }

    fn deferRaise(self: *const Batch, hdwp: win32.HDWP, hwnd: win32.HWND, show_flag: win32.UINT) ?win32.HDWP {
        return win32.DeferWindowPos(hdwp, hwnd, self.insert_after, 0, 0, 0, 0, win32.SWP_NOMOVE | win32.SWP_NOSIZE | win32.SWP_NOACTIVATE | show_flag);
    }

    fn deferHide(hdwp: win32.HDWP, hwnd: win32.HWND) ?win32.HDWP {
        return win32.DeferWindowPos(hdwp, hwnd, win32.HWND_NOTOPMOST, 0, 0, 0, 0, win32.SWP_NOMOVE | win32.SWP_NOSIZE | win32.SWP_NOZORDER | win32.SWP_NOACTIVATE | win32.SWP_HIDEWINDOW);
    }

    /// Logs the batch's first failure; the steps after it are refused without a word.
    fn advance(self: *Batch, next: ?win32.HDWP) bool {
        self.hdwp = next;
        if (next != null) return true;
        slog.warn("Failed to move, raise, show or hide the thumbnails together: error {d}", .{win32.GetLastError()});
        return false;
    }

    pub fn end(self: *const Batch) void {
        const hdwp = self.hdwp orelse return;
        _ = win32.EndDeferWindowPos(hdwp);
        topmost.restoreFront();
    }
};

/// Set by registerClasses, before any window of its classes exists.
var g_handler: ?Handler = null;
/// Kept apart from the text class's, so a retry after that one failed doesn't register this twice.
var g_has_registered_thumbnail_class: bool = false;
/// Set once TEXT_WINDOW_CLASS_NAME registers.
var g_has_registered_text_class: bool = false;
/// The EVENT_OBJECT_DESTROY hook on the app's own windows, from registerClasses to unregisterHandler.
var g_destroy_hook: ?win32.HWINEVENTHOOK = null;

pub fn registerClasses(handler: Handler) !void {
    g_handler = handler;
    if (g_destroy_hook == null) {
        // Own process only: the handler acts on the app's windows alone.
        g_destroy_hook = win32.setWinEventHookForProcess(win32.EVENT_OBJECT_DESTROY, destroyProc, win32.GetCurrentProcessId());
        if (g_destroy_hook == null) slog.err("Failed to set up destroy event hook", .{});
    }
    const instance = win32.GetModuleHandleA(null) orelse return os_error.last(.err, error.GetModuleHandleFailed);
    if (!g_has_registered_thumbnail_class) {
        // Black, not white COLOR_WINDOW: shows through whenever DWM has no live thumbnail frame to composite.
        const thumbnail_background_brush = win32.CreateSolidBrush(0x00000000) orelse return error.CreateBrushFailed;
        // Owned by the class once registered.
        gdi_overlay.registerWindowClass(instance, pictureProc, WINDOW_CLASS_NAME, thumbnail_background_brush) catch |err| {
            _ = win32.DeleteObject(win32.gdiObject(thumbnail_background_brush));
            return err;
        };
        g_has_registered_thumbnail_class = true;
    }
    if (!g_has_registered_text_class) {
        // No background brush for a layered window.
        try gdi_overlay.registerWindowClass(instance, overlayProc, TEXT_WINDOW_CLASS_NAME, null);
        g_has_registered_text_class = true;
    }
}

pub fn unregisterHandler() void {
    if (g_destroy_hook) |hook| _ = win32.UnhookWinEvent(hook);
    g_destroy_hook = null;
    g_handler = null;
}

pub fn handleNativeEvent(event: NativeEvent) void {
    _ = event;
}

pub fn sourceOf(window: OwnWindow) ?WindowId {
    const source: win32.HWND = @ptrCast(win32.GetPropA(handles.hwndOf(window.windowId()), SOURCE_HWND_PROP) orelse return null);
    return handles.windowIdOf(source);
}

fn destroyProc(_: win32.HWINEVENTHOOK, _: win32.DWORD, event_hwnd: ?win32.HWND, _: win32.LONG, _: win32.LONG, _: win32.DWORD, _: win32.DWORD) callconv(.c) void {
    const handler = g_handler orelse return;
    handler.destroyed(handles.ownWindowOf(event_hwnd orelse return));
}

fn pictureProc(hwnd: win32.HWND, msg: win32.UINT, wParam: win32.WPARAM, lParam: win32.LPARAM) callconv(.c) win32.LRESULT {
    const handler = g_handler orelse return win32.DefWindowProcA(hwnd, msg, wParam, lParam);
    switch (msg) {
        win32.WM_ACTIVATE => handler.activated(handles.ownWindowOf(hwnd)),
        win32.WM_ERASEBKGND => if (wParam != 0 and fillBackground(hwnd, @ptrFromInt(wParam))) return 1,
        win32.WM_DPICHANGED => {
            const suggested = win32.lparamToPointer(geometry.Rect, lParam);
            handler.dpi_changed(handles.ownWindowOf(hwnd), suggested.topLeft());
            return 0;
        },
        else => {},
    }
    // The rest is handled as on the overlay.
    return overlayProc(hwnd, msg, wParam, lParam);
}

fn overlayProc(hwnd: win32.HWND, msg: win32.UINT, wParam: win32.WPARAM, lParam: win32.LPARAM) callconv(.c) win32.LRESULT {
    const handler = g_handler orelse return win32.DefWindowProcA(hwnd, msg, wParam, lParam);
    const event = event_decoder.fromMessage(msg, wParam, lParam) orelse return win32.DefWindowProcA(hwnd, msg, wParam, lParam);
    if (!handler.input(handles.ownWindowOf(hwnd), event)) return win32.DefWindowProcA(hwnd, msg, wParam, lParam);
    return event_decoder.handledResult(event);
}

/// The colour setBackground kept; false when there's none, as on the hover zoom's picture.
fn fillBackground(hwnd: win32.HWND, hdc: win32.HDC) bool {
    const stored = win32.GetWindowLongPtrA(hwnd, win32.GWLP_USERDATA);
    if (stored == 0) return false;
    const color: u32 = @intCast(stored - 1);
    var rect: geometry.Rect = undefined;
    const brush = win32.GetStockObject(win32.DC_BRUSH);
    if (!win32.toBool(win32.GetClientRect(hwnd, &rect)) or brush == null) {
        // Debug only, as it's per paint; the class's black brush is left to paint it.
        slog.debug("Failed to fill a thumbnail's background: error {d}", .{win32.GetLastError()});
        return false;
    }
    _ = win32.SetDCBrushColor(hdc, gdi_overlay.toColorRef(color));
    _ = win32.FillRect(hdc, &rect, @ptrCast(brush));
    return true;
}

fn createLayered(instance: win32.HINSTANCE, class_name: [*:0]const u8, title: [:0]const u8, options: CreateOptions) !win32.HWND {
    // On both windows, since the topmost overlay is the one that gets mouse messages.
    const click_through_style: win32.DWORD = if (options.is_click_through) win32.WS_EX_TRANSPARENT else 0;
    return win32.CreateWindowExA(
        win32.WS_EX_LAYERED | win32.WS_EX_TOPMOST | win32.WS_EX_TOOLWINDOW | win32.WS_EX_NOACTIVATE | click_through_style,
        class_name,
        title.ptr,
        win32.WS_POPUP,
        options.x,
        options.y,
        options.size.width,
        options.size.height,
        null,
        null,
        instance,
        null,
    ) orelse os_error.last(.err, error.CreateWindowFailed);
}
