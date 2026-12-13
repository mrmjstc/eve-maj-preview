//! Windows' thumbnail windows: two layered popups, the DWM preview's and the text overlay's, placed together through DeferWindowPos.
const std = @import("std");
const win32 = @import("../win32.zig");
const gdi_overlay = @import("gdi_overlay.zig");
const monitor_id = @import("../monitor_id.zig");
const text_mod = @import("../text.zig");
const thumbnail_windows = @import("../thumbnail_windows.zig");
const topmost = @import("topmost.zig");
const window_id = @import("../window_id.zig");

const CreateOptions = thumbnail_windows.CreateOptions;
const MonitorId = monitor_id.MonitorId;
const Size = thumbnail_windows.Size;
const WindowId = window_id.WindowId;

pub const OwnWindow = win32.HWND;
pub const OverlayBitmap = gdi_overlay.OverlayBitmap;

/// Shared by every pair, the thumbnails' and the hover zoom's.
const WINDOW_CLASS_NAME = "EVE_THUMBNAIL_CLASS";
const TEXT_WINDOW_CLASS_NAME = "EVE_TEXT_OVERLAY_CLASS";
/// The window property on both windows that holds the source client's HWND.
const SOURCE_HWND_PROP = "SOURCE_HWND";

/// The window procedures, which input handling above thumbnail/ passes in.
pub const WindowProcedures = struct {
    thumbnail: win32.WNDPROC,
    text: win32.WNDPROC,
};

pub const Pair = struct {
    picture: win32.HWND,
    /// Layered, drawn by present.
    overlay: win32.HWND,

    /// Both hidden until shown.
    pub fn create(allocator: std.mem.Allocator, options: CreateOptions) !Pair {
        const instance = win32.GetModuleHandleA(null) orelse return error.GetModuleHandleFailed;
        const title = try allocator.dupeSentinel(u8, options.title orelse "", 0);
        defer allocator.free(title);

        const picture = try createLayered(instance, WINDOW_CLASS_NAME, title, options);
        errdefer _ = win32.DestroyWindow(picture);
        if (!win32.toBool(win32.SetLayeredWindowAttributes(picture, 0, options.opacity, win32.LWA_ALPHA))) return error.SetLayeredWindowAttributesFailed;
        // Its own error name, since the error is the log's only clue to which window failed.
        const overlay = createLayered(instance, TEXT_WINDOW_CLASS_NAME, title, options) catch return error.CreateTextWindowFailed;
        errdefer _ = win32.DestroyWindow(overlay);

        if (options.source) |source| {
            if (!win32.toBool(win32.SetPropA(picture, SOURCE_HWND_PROP, source.toHwnd()))) return error.SetPropFailed;
            if (!win32.toBool(win32.SetPropA(overlay, SOURCE_HWND_PROP, source.toHwnd()))) return error.SetPropFailed;
        }
        return .{ .picture = picture, .overlay = overlay };
    }

    pub fn destroy(self: *const Pair) void {
        _ = win32.DestroyWindow(self.overlay);
        _ = win32.DestroyWindow(self.picture);
    }

    pub fn owns(self: *const Pair, window: OwnWindow) bool {
        return window == self.picture or window == self.overlay;
    }

    /// Both windows still exist.
    pub fn exists(self: *const Pair) bool {
        return win32.isWindow(self.picture) and win32.isWindow(self.overlay);
    }

    pub fn isShown(self: *const Pair) bool {
        return win32.isWindowVisible(self.picture);
    }

    /// Never activating either, which would take focus from the client; cheap when nothing changes.
    pub fn show(self: *const Pair, is_shown: bool) void {
        const show_command: c_int = if (is_shown) win32.SW_SHOWNA else win32.SW_HIDE;
        // ShowWindow is a slow kernel call even when nothing changes, and every render calls this.
        if (win32.isWindowVisible(self.picture) != is_shown) topmost.show(self.picture, show_command);
        if (win32.isWindowVisible(self.overlay) != is_shown) topmost.show(self.overlay, show_command);
    }

    /// Shows the picture at the top of the topmost band, at `rect`.
    pub fn showPictureAt(self: *const Pair, rect: win32.RECT) void {
        _ = win32.SetWindowPos(self.picture, win32.HWND_TOPMOST, rect.left, rect.top, win32.rectWidth(rect), win32.rectHeight(rect), win32.SWP_NOACTIVATE | win32.SWP_SHOWWINDOW);
        topmost.restoreCeiling();
    }

    /// Shows the overlay above the picture at `rect`, once its first present is in place, so it never flashes up empty.
    pub fn showOverlayAt(self: *const Pair, rect: win32.RECT) void {
        _ = win32.SetWindowPos(self.overlay, win32.HWND_TOPMOST, rect.left, rect.top, win32.rectWidth(rect), win32.rectHeight(rect), win32.SWP_NOACTIVATE | win32.SWP_SHOWWINDOW);
        topmost.restoreCeiling();
        _ = win32.UpdateWindow(self.overlay);
    }

    pub fn isOverlayShown(self: *const Pair) bool {
        return win32.isWindowVisible(self.overlay);
    }

    /// Picture first, so the overlay ends hidden before the picture shows its empty background.
    pub fn hide(self: *const Pair) void {
        _ = win32.ShowWindow(self.overlay, win32.SW_HIDE);
        _ = win32.ShowWindow(self.picture, win32.SW_HIDE);
    }

    /// The picture's place on screen; null if it can't be read.
    pub fn screenRect(self: *const Pair) ?win32.RECT {
        var rect: win32.RECT = undefined;
        if (!win32.toBool(win32.GetWindowRect(self.picture, &rect))) return null;
        return rect;
    }

    /// Null if it can't be read.
    pub fn clientSize(self: *const Pair) ?Size {
        var rect: win32.RECT = undefined;
        if (!win32.toBool(win32.GetClientRect(self.picture, &rect))) return null;
        return .{ .width = rect.right, .height = rect.bottom };
    }

    /// Keeps the overlay above the picture; a null `size` keeps theirs.
    pub fn moveTo(self: *const Pair, x: i32, y: i32, size: ?Size) void {
        const width = if (size) |s| s.width else 0;
        const height = if (size) |s| s.height else 0;
        const size_flag: u32 = if (size == null) win32.SWP_NOSIZE else 0;
        _ = win32.SetWindowPos(self.picture, win32.HWND_NOTOPMOST, x, y, width, height, size_flag | win32.SWP_NOZORDER | win32.SWP_NOACTIVATE);
        _ = win32.SetWindowPos(self.overlay, win32.HWND_TOPMOST, x, y, width, height, size_flag | win32.SWP_NOACTIVATE);
        topmost.restoreCeiling();
    }

    /// The picture only; the overlay follows on its next present, which sizes it to the bitmap.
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

    /// Both windows, since the topmost overlay is the one that gets the mouse.
    pub fn setClickThrough(self: *const Pair, is_click_through: bool) void {
        win32.setClickThroughStyle(self.picture, is_click_through);
        win32.setClickThroughStyle(self.overlay, is_click_through);
    }

    /// Asks for the picture's background to be painted again; WM_ERASEBKGND then fills it through fillBackground, which takes the colour itself.
    pub fn repaint(self: *const Pair, color: u32) void {
        _ = color;
        _ = win32.InvalidateRect(self.picture, null, win32.TRUE);
    }

    /// For the picture's WM_ERASEBKGND; false if its size couldn't be read.
    pub fn fillBackground(self: *const Pair, hdc: win32.HDC, color: u32) bool {
        var rect: win32.RECT = undefined;
        if (!win32.toBool(win32.GetClientRect(self.picture, &rect))) return false;
        const brush: win32.HBRUSH = @ptrCast(win32.GetStockObject(win32.DC_BRUSH) orelse return false);
        _ = win32.SetDCBrushColor(hdc, gdi_overlay.toColorRef(color));
        _ = win32.FillRect(hdc, &rect, brush);
        return true;
    }

    /// Sizes the overlay to `bitmap`, at its current place, scaled by `opacity`.
    pub fn present(self: *const Pair, bitmap: *const OverlayBitmap, opacity: u8) void {
        gdi_overlay.presentLayered(self.overlay, bitmap, opacity);
    }

    /// Of the monitor the picture is on now.
    pub fn dpi(self: *const Pair) u32 {
        return win32.GetDpiForWindow(self.picture);
    }

    /// The monitor showing most of the picture, or the nearest; null if the lookup fails.
    pub fn monitor(self: *const Pair) ?MonitorId {
        return .fromOptionalHmonitor(win32.MonitorFromWindow(self.picture, win32.MONITOR_DEFAULTTONEAREST));
    }

    /// Stable while the pair lives, for the diagnostics that key on it.
    pub fn pictureId(self: *const Pair) usize {
        return @intFromPtr(self.picture);
    }

    /// See pictureId.
    pub fn overlayId(self: *const Pair) usize {
        return @intFromPtr(self.overlay);
    }
};

/// Applied as one DWM update, so a group of thumbnails moves without drifting apart.
pub const Batch = struct {
    /// Null once a step failed, after which DeferWindowPos has freed it.
    hdwp: ?win32.HDWP,

    pub fn begin(pair_count: usize) ?Batch {
        if (pair_count == 0) return null;
        // Room for the hover zoom's pair too.
        const hdwp = win32.BeginDeferWindowPos(@intCast((pair_count + 1) * 2)) orelse return null;
        return .{ .hdwp = hdwp };
    }

    /// Updates nothing else, e.g. a live preview's rect, which the caller does.
    pub fn place(self: *Batch, pair: *const Pair, x: i32, y: i32, size: ?Size) bool {
        const hdwp = self.hdwp orelse return false;
        const width = if (size) |s| s.width else 0;
        const height = if (size) |s| s.height else 0;
        const size_flag: u32 = if (size == null) win32.SWP_NOSIZE else 0;
        const after_picture = win32.DeferWindowPos(hdwp, pair.picture, win32.HWND_NOTOPMOST, x, y, width, height, size_flag | win32.SWP_NOZORDER | win32.SWP_NOACTIVATE);
        self.hdwp = if (after_picture) |next| win32.DeferWindowPos(next, pair.overlay, win32.HWND_TOPMOST, x, y, width, height, size_flag | win32.SWP_NOACTIVATE) else null;
        return self.hdwp != null;
    }

    /// To the top of the topmost band, picture first, so the overlay stays above it.
    pub fn raise(self: *Batch, pair: *const Pair) bool {
        const hdwp = self.hdwp orelse return false;
        const after_picture = win32.deferRaiseTopmost(hdwp, pair.picture);
        self.hdwp = if (after_picture) |next| win32.deferRaiseTopmost(next, pair.overlay) else null;
        return self.hdwp != null;
    }

    pub fn end(self: *const Batch) void {
        const hdwp = self.hdwp orelse return;
        _ = win32.EndDeferWindowPos(hdwp);
        topmost.restoreCeiling();
    }
};

/// Kept apart from the text class's, so a retry after that one failed doesn't register this twice.
var g_has_registered_thumbnail_class: bool = false;
/// Set once TEXT_WINDOW_CLASS_NAME registers.
var g_has_registered_text_class: bool = false;

pub fn registerClasses(window_procedures: WindowProcedures) !void {
    const instance = win32.GetModuleHandleA(null) orelse return error.GetModuleHandleFailed;
    if (!g_has_registered_thumbnail_class) {
        // Black, not white COLOR_WINDOW: shows through whenever DWM has no live thumbnail frame to composite.
        const thumbnail_background_brush = win32.CreateSolidBrush(0x00000000) orelse return error.CreateBrushFailed;
        // Owned by the class once registered.
        gdi_overlay.registerWindowClass(instance, window_procedures.thumbnail, WINDOW_CLASS_NAME, thumbnail_background_brush) catch |err| {
            _ = win32.DeleteObject(thumbnail_background_brush);
            return err;
        };
        g_has_registered_thumbnail_class = true;
    }
    if (!g_has_registered_text_class) {
        // No background brush for a layered window.
        try gdi_overlay.registerWindowClass(instance, window_procedures.text, TEXT_WINDOW_CLASS_NAME, null);
        g_has_registered_text_class = true;
    }
}

pub fn sourceOf(window: OwnWindow) ?WindowId {
    const source: win32.HWND = @ptrCast(win32.GetPropA(window, SOURCE_HWND_PROP) orelse return null);
    return .fromHwnd(source);
}

pub fn trackPointerLeave(window: OwnWindow) bool {
    return win32.trackMouseLeave(window);
}

pub fn idOf(window: OwnWindow) WindowId {
    return .fromHwnd(window);
}

pub fn penFor(bitmap: *const OverlayBitmap) text_mod.Pen {
    return .{ .impl = .init(bitmap.mem_dc) };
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
    ) orelse error.CreateWindowFailed;
}
