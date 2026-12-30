//! Windows' panel window: a layered popup presented from a DIB, or a framed window painted on WM_PAINT, as the Map Panel is.
const std = @import("std");
const win32 = @import("win32.zig");
const handles = @import("handles.zig");
const event_decoder = @import("event_decoder.zig");
const focus_grant = @import("focus_grant.zig");
const gdi_overlay = @import("gdi_overlay.zig");
const os_error = @import("os_error.zig");
const screen_capture = @import("screen_capture.zig");
const overlay_bitmap = @import("../overlay_bitmap.zig");
const topmost = @import("topmost.zig");
const window_event = @import("../window_event.zig");
const window_id = @import("../window_id.zig");
const geometry = @import("../../util/geometry.zig");
const log = @import("../../log.zig");

const OverlayBitmap = overlay_bitmap.OverlayBitmap;
const WindowEvent = window_event.WindowEvent;
const slog = log.Scoped("panel_window");

pub const Instance = win32.HINSTANCE;
pub const HAS_NATIVE_FRAME = true;
pub const ABOVE_OVERLAYS_IS_SUPPORTED = true;

const NATIVE_STYLE: win32.DWORD = win32.WS_OVERLAPPEDWINDOW;
/// Layered only for its opacity; SetLayeredWindowAttributes leaves painting to WM_PAINT.
const NATIVE_EX_STYLE: win32.DWORD = win32.WS_EX_LAYERED;
const OVERLAY_EX_STYLE: win32.DWORD = win32.WS_EX_TOOLWINDOW | win32.WS_EX_NOACTIVATE | win32.WS_EX_LAYERED;
/// Marks a panel's window, so a drag can find the panels to snap to.
const PANEL_PROP = "EVE_PANEL";
/// The struct holding the panel, for its window proc; see attachOwner.
const OWNER_PROP = "EVE_PANEL_OWNER";

/// What a normal window keeps beyond an overlay.
const NativeState = struct {
    /// The client size the settings last asked for, so a resize by hand isn't undone until they change.
    settled: geometry.Size,
    opacity: u8 = 255,
    /// The square frame's colour; null while Windows draws its own.
    square_border: ?u32 = null,
    /// The least client area, which WM_GETMINMAXINFO keeps a resize to.
    minimum: geometry.Size = .{ .width = 0, .height = 0 },
};

const ZOrder = struct { insert_after: win32.HWND, flags: win32.UINT };

pub const PanelWindow = struct {
    hwnd: win32.HWND,
    is_topmost: bool,
    /// Whether topmost.zig lifts it back over the thumbnails and other panels as they raise themselves.
    is_above_overlays: bool = false,
    bitmap: ?OverlayBitmap = null,
    /// The client width; -1 makes an overlay resize on its first frame, and a normal window's owner updates it on each WM_SIZE.
    width: i32 = -1,
    /// The client height; like `width`.
    height: i32 = -1,
    /// Where the settings last put the panel, so a drag isn't undone by followPosition until the settings change.
    placed: geometry.Point = .{ .x = 0, .y = 0 },
    /// Null for a borderless overlay.
    native: ?NativeState = null,

    pub fn init(instance: win32.HINSTANCE, class_name: [*:0]const u8, title: [*:0]const u8, rect: geometry.Rect, is_topmost: bool) !PanelWindow {
        const hwnd = win32.CreateWindowExA(
            withTopmost(OVERLAY_EX_STYLE, is_topmost),
            class_name,
            title,
            win32.WS_POPUP,
            rect.left,
            rect.top,
            rect.width(),
            rect.height(),
            null,
            null,
            instance,
            null,
        ) orelse return os_error.last(.err, error.CreateWindowFailed);
        errdefer _ = win32.DestroyWindow(hwnd);
        try markAsPanel(hwnd);
        screen_capture.follow(hwnd);
        return .{ .hwnd = hwnd, .is_topmost = is_topmost, .placed = rect.topLeft() };
    }

    pub fn initMenu(instance: win32.HINSTANCE, class_name: [*:0]const u8, title: [*:0]const u8, rect: geometry.Rect) !PanelWindow {
        return init(instance, class_name, title, rect, true);
    }

    /// Painted on WM_PAINT through `paint`; `class_name`'s window procedure passes WM_NCCALCSIZE to calcClientArea.
    pub fn initNative(instance: win32.HINSTANCE, class_name: [*:0]const u8, title: [*:0]const u8, client_rect: geometry.Rect, is_topmost: bool) !PanelWindow {
        const width = client_rect.width();
        const height = client_rect.height();
        const outer = outerSize(width, height, win32.dpiForPoint(client_rect.topLeft()));
        const hwnd = win32.CreateWindowExA(withTopmost(NATIVE_EX_STYLE, is_topmost), class_name, title, NATIVE_STYLE, client_rect.left, client_rect.top, outer.width, outer.height, null, null, instance, null) orelse return os_error.last(.err, error.CreateWindowFailed);
        errdefer _ = win32.DestroyWindow(hwnd);
        try markAsPanel(hwnd);
        // A layered window doesn't show until this is called.
        if (!win32.toBool(win32.SetLayeredWindowAttributes(hwnd, 0, 255, win32.LWA_ALPHA))) return os_error.last(.err, error.SetOpacityFailed);
        screen_capture.follow(hwnd);
        // Windows measures a new window's frame its own way, and asks calcClientArea only once the frame changes.
        _ = win32.SetWindowPos(hwnd, win32.HWND_NOTOPMOST, 0, 0, 0, 0, win32.SWP_FRAMECHANGED | win32.SWP_NOMOVE | win32.SWP_NOSIZE | win32.SWP_NOZORDER | win32.SWP_NOACTIVATE);

        const dark_mode: win32.DWORD = 1;
        _ = win32.DwmSetWindowAttribute(hwnd, win32.DWMWA_USE_IMMERSIVE_DARK_MODE, &dark_mode, @sizeOf(win32.DWORD));
        if (!win32.setAppIcon(hwnd, instance)) slog.warn("Failed to load the app icon for a panel: error {d}", .{win32.GetLastError()});
        return .{
            .hwnd = hwnd,
            .is_topmost = is_topmost,
            .placed = client_rect.topLeft(),
            .width = width,
            .height = height,
            .native = .{ .settled = .{ .width = width, .height = height } },
        };
    }

    pub fn clientSize(self: *const PanelWindow) geometry.Size {
        return .{ .width = self.width, .height = self.height };
    }

    pub fn setClientSize(self: *PanelWindow, size: geometry.Size) void {
        self.width = size.width;
        self.height = size.height;
    }

    pub fn placedAt(self: *const PanelWindow) geometry.Point {
        return self.placed;
    }

    pub fn setPlaced(self: *PanelWindow, place: geometry.Point) void {
        self.placed = place;
    }

    pub fn setMinimumSize(self: *PanelWindow, width: i32, height: i32) void {
        if (self.native) |*native| native.minimum = .{ .width = width, .height = height };
    }

    pub fn minimumOuterSize(self: *const PanelWindow) ?geometry.Size {
        const native = self.native orelse return null;
        return outerSize(native.minimum.width, native.minimum.height, win32.GetDpiForWindow(self.hwnd));
    }

    pub fn refreshHz(self: *const PanelWindow) ?u32 {
        const hdc = win32.GetDC(self.hwnd) orelse {
            slog.warn("Failed to read the screen's refresh rate", .{});
            return null;
        };
        defer _ = win32.ReleaseDC(self.hwnd, hdc);
        const rate = win32.GetDeviceCaps(hdc, win32.VREFRESH);
        // 0 and 1 stand for the hardware's default rate.
        return if (rate > 1) @intCast(rate) else null;
    }

    pub fn followPosition(self: *PanelWindow, x: i32, y: i32) void {
        self.placed = .{ .x = x, .y = y };
        const z_order = self.zOrderOnMove();
        _ = win32.SetWindowPos(self.hwnd, z_order.insert_after, x, y, 0, 0, z_order.flags | win32.SWP_NOSIZE | win32.SWP_NOACTIVATE);
        topmost.restoreFront();
    }

    /// Keeps `placed`, so followPosition doesn't see a change of settings.
    pub fn moveTo(self: *const PanelWindow, x: i32, y: i32) void {
        _ = win32.SetWindowPos(self.hwnd, win32.HWND_NOTOPMOST, x, y, 0, 0, win32.SWP_NOZORDER | win32.SWP_NOSIZE | win32.SWP_NOACTIVATE);
    }

    pub fn followSize(self: *PanelWindow, width: i32, height: i32) void {
        const native = if (self.native) |*state| state else return;
        if (native.settled.width == width and native.settled.height == height) return;
        if (win32.isWindowZoomed(self.hwnd)) return;
        native.settled = .{ .width = width, .height = height };
        const outer = outerSize(width, height, win32.GetDpiForWindow(self.hwnd));
        _ = win32.SetWindowPos(self.hwnd, win32.HWND_NOTOPMOST, 0, 0, outer.width, outer.height, win32.SWP_NOMOVE | win32.SWP_NOZORDER | win32.SWP_NOACTIVATE);
    }

    pub fn isShown(self: *const PanelWindow) bool {
        return win32.isWindowVisible(self.hwnd);
    }

    pub fn isMaximized(self: *const PanelWindow) bool {
        return win32.isWindowZoomed(self.hwnd);
    }

    pub fn minimize(self: *const PanelWindow) void {
        self.postCommand(win32.SC_MINIMIZE);
    }

    pub fn toggleMaximized(self: *const PanelWindow) void {
        self.postCommand(if (self.isMaximized()) win32.SC_RESTORE else win32.SC_MAXIMIZE);
    }

    pub fn requestClose(self: *const PanelWindow) void {
        self.postCommand(win32.SC_CLOSE);
    }

    pub fn setTitle(self: *const PanelWindow, title: [:0]const u8) void {
        _ = win32.SetWindowTextA(self.hwnd, title.ptr);
    }

    pub fn takeKeyboard(self: *const PanelWindow) !void {
        if (win32.isWindowIconic(self.hwnd)) _ = win32.ShowWindow(self.hwnd, win32.SW_RESTORE);
        if (!focus_grant.setForegroundWindow(self.hwnd)) return error.ForegroundRefused;
        _ = win32.SetFocus(self.hwnd);
    }

    /// Goes through the topmost band, since Windows may refuse to raise a background app's window among the normal ones.
    pub fn bringForward(self: *const PanelWindow) void {
        topmost.raise(self.hwnd);
        if (!self.is_topmost) _ = win32.SetWindowPos(self.hwnd, win32.HWND_NOTOPMOST, 0, 0, 0, 0, win32.SWP_NOMOVE | win32.SWP_NOSIZE | win32.SWP_NOACTIVATE);
        topmost.restoreFront();
    }

    /// Posted as Windows' own buttons send it, so the window acts on it once the current message is done.
    fn postCommand(self: *const PanelWindow, command: win32.WPARAM) void {
        if (!win32.toBool(win32.PostMessageA(self.hwnd, win32.WM_SYSCOMMAND, command, 0))) slog.warn("Failed to send a panel window command {d}: error {d}", .{ command, win32.GetLastError() });
    }

    pub fn followTopmost(self: *PanelWindow, is_topmost: bool) void {
        if (self.is_topmost == is_topmost) return;
        self.is_topmost = is_topmost;
        if (is_topmost) {
            topmost.raise(self.hwnd);
            topmost.restoreFront();
        } else {
            _ = win32.SetWindowPos(self.hwnd, win32.HWND_NOTOPMOST, 0, 0, 0, 0, win32.SWP_NOMOVE | win32.SWP_NOSIZE | win32.SWP_NOACTIVATE);
        }
    }

    pub fn followAboveOverlays(self: *PanelWindow, is_above: bool) void {
        const is_kept = is_above and self.is_topmost;
        if (self.is_above_overlays == is_kept) return;
        self.is_above_overlays = is_kept;
        if (is_kept) topmost.setFront(self.hwnd) else topmost.dropFront(self.hwnd);
        self.raiseTopmost();
    }

    pub fn followSquareFrame(self: *PanelWindow, border: ?u32) void {
        const native = if (self.native) |*state| state else return;
        if (std.meta.eql(native.square_border, border)) return;
        native.square_border = border;
        const corners: win32.DWORD = if (border == null) win32.DWMWCP_DEFAULT else win32.DWMWCP_DONOTROUND;
        const color: win32.DWORD = if (border) |argb| gdi_overlay.toColorRef(argb) else win32.DWMWA_COLOR_DEFAULT;
        // Windows 10 rejects both, and its corners are square already.
        _ = win32.DwmSetWindowAttribute(self.hwnd, win32.DWMWA_WINDOW_CORNER_PREFERENCE, &corners, @sizeOf(win32.DWORD));
        _ = win32.DwmSetWindowAttribute(self.hwnd, win32.DWMWA_BORDER_COLOR, &color, @sizeOf(win32.DWORD));
    }

    pub fn raiseTopmost(self: *const PanelWindow) void {
        if (!self.is_topmost) return;
        topmost.raise(self.hwnd);
        topmost.restoreCeiling();
    }

    pub fn deinit(self: *PanelWindow) void {
        topmost.dropFront(self.hwnd);
        if (self.bitmap) |*bitmap| bitmap.deinit();
        _ = win32.RemovePropA(self.hwnd, OWNER_PROP);
        _ = win32.RemovePropA(self.hwnd, PANEL_PROP);
        _ = win32.DestroyWindow(self.hwnd);
    }

    /// The window procedure finds `owner` through ownerOf.
    pub fn attachOwner(self: *const PanelWindow, owner: *anyopaque) !void {
        if (!win32.toBool(win32.SetPropA(self.hwnd, OWNER_PROP, owner))) return os_error.last(.err, error.SetPropFailed);
    }

    pub fn sizeFrame(self: *PanelWindow, width: i32, height: i32) !*OverlayBitmap {
        if (self.native == null and (width != self.width or height != self.height)) {
            const z_order = self.zOrderOnMove();
            _ = win32.SetWindowPos(self.hwnd, z_order.insert_after, 0, 0, width, height, z_order.flags | win32.SWP_NOMOVE | win32.SWP_NOACTIVATE);
            topmost.restoreFront();
            self.width = width;
            self.height = height;
        }
        return OverlayBitmap.ensureSize(&self.bitmap, width, height);
    }

    /// An overlay on top is raised again as it's moved or sized; anything else keeps its place.
    fn zOrderOnMove(self: *const PanelWindow) ZOrder {
        if (self.native == null and self.is_topmost) return .{ .insert_after = topmost.insertAfter(), .flags = 0 };
        return .{ .insert_after = win32.HWND_NOTOPMOST, .flags = win32.SWP_NOZORDER };
    }

    pub fn present(self: *PanelWindow, opacity: u8) void {
        if (self.native) |*native| {
            if (native.opacity != opacity) {
                native.opacity = opacity;
                _ = win32.SetLayeredWindowAttributes(self.hwnd, 0, opacity, win32.LWA_ALPHA);
            }
            _ = win32.InvalidateRect(self.hwnd, null, win32.FALSE);
            // WM_PAINT otherwise waits for an empty queue, which a moving mouse keeps from happening.
            _ = win32.UpdateWindow(self.hwnd);
        } else if (self.bitmap) |*bitmap| {
            gdi_overlay.presentLayered(self.hwnd, &bitmap.impl, opacity);
        }
        self.show();
    }

    pub fn paint(self: *const PanelWindow) void {
        var paint_info: win32.PAINTSTRUCT = undefined;
        const hdc = win32.BeginPaint(self.hwnd, &paint_info) orelse {
            // Debug only, as it's per paint; the next one tries again.
            slog.debug("Failed to begin painting a panel: error {d}", .{win32.GetLastError()});
            return;
        };
        defer _ = win32.EndPaint(self.hwnd, &paint_info);
        const bitmap = if (self.bitmap) |*shown| &shown.impl else return;
        _ = win32.BitBlt(hdc, 0, 0, @intCast(bitmap.width), @intCast(bitmap.height), bitmap.memory_hdc, 0, 0, win32.SRCCOPY);
    }

    /// Called every tick, so it leaves ShowWindow alone when nothing changes.
    pub fn show(self: *const PanelWindow) void {
        const is_visible = win32.isWindowVisible(self.hwnd);
        if (self.native) |*native| {
            // Not each frame, as that would undo a minimize.
            if (!is_visible) self.showPainted(native.opacity);
        } else if (!is_visible) {
            topmost.show(self.hwnd, win32.SW_SHOWNOACTIVATE);
        } else if (win32.isWindowIconic(self.hwnd)) {
            _ = win32.ShowWindow(self.hwnd, win32.SW_SHOWNOACTIVATE);
        }
    }

    /// Windows paints a window only once it's shown, so it stays see-through until then rather than flash up blank.
    fn showPainted(self: *const PanelWindow, opacity: u8) void {
        _ = win32.SetLayeredWindowAttributes(self.hwnd, 0, 0, win32.LWA_ALPHA);
        // Windows would fade it in, letting what's behind through.
        self.setAnimated(false);
        topmost.show(self.hwnd, win32.SW_SHOWNA);
        _ = win32.UpdateWindow(self.hwnd);
        _ = win32.SetLayeredWindowAttributes(self.hwnd, 0, opacity, win32.LWA_ALPHA);
        // Waits for it to be on screen, so a window it replaces can go without a gap between them.
        _ = win32.DwmFlush();
        self.setAnimated(true);
    }

    fn setAnimated(self: *const PanelWindow, is_animated: bool) void {
        const is_disabled: win32.BOOL = if (is_animated) win32.FALSE else win32.TRUE;
        _ = win32.DwmSetWindowAttribute(self.hwnd, win32.DWMWA_TRANSITIONS_FORCEDISABLED, &is_disabled, @sizeOf(win32.BOOL));
    }

    /// Called every tick while hidden, like `show`.
    pub fn hide(self: *PanelWindow) void {
        if (self.isShown()) _ = win32.ShowWindow(self.hwnd, win32.SW_HIDE);
        if (self.bitmap) |*bitmap| bitmap.deinit();
        self.bitmap = null;
    }

    pub fn bounds(self: *const PanelWindow) ?geometry.Rect {
        var rect: geometry.Rect = undefined;
        if (!win32.toBool(win32.GetWindowRect(self.hwnd, &rect))) {
            slog.warn("Failed to read the panel's position: error {d}", .{win32.GetLastError()});
            return null;
        }
        return rect;
    }

    pub fn ownWindow(self: *const PanelWindow) window_id.OwnWindow {
        return handles.ownWindowOf(self.hwnd);
    }

    pub fn setClickThrough(self: *const PanelWindow, is_click_through: bool) void {
        win32.setClickThroughStyle(self.hwnd, is_click_through);
    }

    pub fn windowId(self: *const PanelWindow) window_id.WindowId {
        return handles.windowIdOf(self.hwnd);
    }

    pub fn clientPoint(self: *const PanelWindow, screen: geometry.Point) geometry.Point {
        var point = screen;
        _ = win32.ScreenToClient(self.hwnd, &point);
        return point;
    }

    pub fn trackPointerLeave(self: *const PanelWindow) bool {
        return win32.trackMouseLeave(self.hwnd);
    }

    pub fn capturePointer(self: *const PanelWindow) void {
        _ = win32.SetCapture(self.hwnd);
    }

    pub fn releasePointer(self: *const PanelWindow) void {
        _ = self;
        _ = win32.ReleaseCapture();
    }

    pub fn startTimer(self: *const PanelWindow, id: usize, interval_ms: u32) !void {
        if (win32.SetTimer(self.hwnd, id, interval_ms, null) == 0) return os_error.last(.warn, error.SetTimerFailed);
    }

    pub fn stopTimer(self: *const PanelWindow, id: usize) void {
        _ = win32.KillTimer(self.hwnd, id);
    }
};

pub fn PanelClass(comptime Owner: type, comptime class_name: [*:0]const u8, comptime handle: fn (*Owner, WindowEvent) bool) type {
    return struct {
        pub const register = gdi_overlay.WindowClass(class_name, windowProc).register;

        fn windowProc(hwnd: win32.HWND, msg: win32.UINT, wParam: win32.WPARAM, lParam: win32.LPARAM) callconv(.c) win32.LRESULT {
            // The panel paints its whole layered window, so there's no background to erase.
            if (msg == win32.WM_ERASEBKGND) return win32.TRUE;
            const owner = ownerOf(Owner, hwnd) orelse return win32.DefWindowProcA(hwnd, msg, wParam, lParam);
            const event = event_decoder.fromMessage(msg, wParam, lParam) orelse return win32.DefWindowProcA(hwnd, msg, wParam, lParam);
            if (!handle(owner, event)) return win32.DefWindowProcA(hwnd, msg, wParam, lParam);
            return event_decoder.handledResult(event);
        }
    };
}

/// Around a client area that takes over the caption's room, as calcClientArea's and knots' do, so with no frame above it.
pub fn outerSize(width: i32, height: i32, dpi: u32) geometry.Size {
    const rect = frameRect(width, height, dpi);
    return .{ .width = rect.width(), .height = rect.bottom };
}

/// By the DPI of the monitor there; the top needs none, as calcClientArea leaves no frame above the client area.
pub fn frameInset(top_left: geometry.Point) i32 {
    return -frameRect(0, 0, win32.dpiForPoint(top_left)).left;
}

/// Visible rects, without DWM's invisible resize borders.
pub fn shownBounds(except: window_id.OwnWindow, buffer: []geometry.Rect) []geometry.Rect {
    const Context = struct {
        buffer: []geometry.Rect,
        count: usize = 0,
        except: win32.HWND,

        fn visit(hwnd: win32.HWND, lParam: win32.LPARAM) callconv(.c) win32.BOOL {
            const context = win32.lparamToPointer(@This(), lParam);
            if (context.count == context.buffer.len) return win32.FALSE;
            if (hwnd == context.except or !isPanel(hwnd)) return win32.TRUE;
            if (!win32.isWindowVisible(hwnd) or win32.isWindowIconic(hwnd)) return win32.TRUE;
            context.buffer[context.count] = win32.visibleWindowRect(hwnd) orelse {
                slog.debug("Skipped snapping to a panel: its position couldn't be read", .{});
                return win32.TRUE;
            };
            context.count += 1;
            return win32.TRUE;
        }
    };
    var context: Context = .{ .buffer = buffer, .except = handles.hwndOf(except.windowId()) };
    _ = win32.EnumThreadWindows(win32.GetCurrentThreadId(), Context.visit, win32.pointerToLparam(&context));
    return buffer[0..context.count];
}

/// Whether `hwnd` is some PanelWindow's window.
pub fn isPanel(hwnd: win32.HWND) bool {
    return win32.GetPropA(hwnd, PANEL_PROP) != null;
}

/// A normal window's WM_NCCALCSIZE: Windows' frame on the sides and bottom, and the client area up to the top edge.
pub fn calcClientArea(hwnd: win32.HWND, wParam: win32.WPARAM, lParam: win32.LPARAM) win32.LRESULT {
    if (wParam == 0) return win32.DefWindowProcA(hwnd, win32.WM_NCCALCSIZE, wParam, lParam);
    const parameters = win32.lparamToPointer(win32.NCCALCSIZE_PARAMS, lParam);
    const top = parameters.rgrc[0].top;
    const result = win32.DefWindowProcA(hwnd, win32.WM_NCCALCSIZE, wParam, lParam);
    parameters.rgrc[0].top = top;
    // A maximized window's frame hangs off the screen's edges.
    if (win32.isWindowZoomed(hwnd)) parameters.rgrc[0].top += resizeBorder(hwnd);
    return result;
}

/// A normal window's WM_NCHITTEST for its frame: Windows' own edges, and the top edge inside the client area; HTCLIENT elsewhere.
pub fn hitTestFrame(hwnd: win32.HWND, wParam: win32.WPARAM, lParam: win32.LPARAM) win32.LRESULT {
    const hit = win32.DefWindowProcA(hwnd, win32.WM_NCHITTEST, wParam, lParam);
    if (hit != win32.HTCLIENT or win32.isWindowZoomed(hwnd)) return hit;
    var point: geometry.Point = .{ .x = win32.lparamX(lParam), .y = win32.lparamY(lParam) };
    _ = win32.ScreenToClient(hwnd, &point);
    const border = resizeBorder(hwnd);
    if (point.y >= border) return win32.HTCLIENT;
    var client: geometry.Rect = undefined;
    if (!win32.toBool(win32.GetClientRect(hwnd, &client))) {
        slog.warn("Failed to read the window's width, so its top corners only change its height: error {d}", .{win32.GetLastError()});
        return win32.HTTOP;
    }
    if (point.x < border) return win32.HTTOPLEFT;
    if (point.x >= client.right - border) return win32.HTTOPRIGHT;
    return win32.HTTOP;
}

/// What attachOwner stored on `hwnd`, which must be an `Owner`; null before then and once the panel is torn down.
pub fn ownerOf(comptime Owner: type, hwnd: win32.HWND) ?*Owner {
    const owner = win32.GetPropA(hwnd, OWNER_PROP) orelse return null;
    return @ptrCast(@alignCast(owner));
}

/// A normal window's rect round a `width` x `height` client area at 0,0, caption included.
fn frameRect(width: i32, height: i32, dpi: u32) geometry.Rect {
    var rect: geometry.Rect = .{ .left = 0, .top = 0, .right = width, .bottom = height };
    if (!win32.toBool(win32.AdjustWindowRectExForDpi(&rect, NATIVE_STYLE, win32.FALSE, NATIVE_EX_STYLE, dpi))) slog.warn("Failed to measure the window's frame: error {d}", .{win32.GetLastError()});
    return rect;
}

fn withTopmost(ex_style: win32.DWORD, is_topmost: bool) win32.DWORD {
    return if (is_topmost) ex_style | win32.WS_EX_TOPMOST else ex_style;
}

/// How deep a normal window's sizing frame is, which its top edge keeps inside the client area.
fn resizeBorder(hwnd: win32.HWND) i32 {
    const dpi = win32.GetDpiForWindow(hwnd);
    return win32.GetSystemMetricsForDpi(win32.SM_CYSIZEFRAME, dpi) + win32.GetSystemMetricsForDpi(win32.SM_CXPADDEDBORDER, dpi);
}

fn markAsPanel(hwnd: win32.HWND) !void {
    if (!win32.toBool(win32.SetPropA(hwnd, PANEL_PROP, hwnd))) return os_error.last(.err, error.SetPropFailed);
}
