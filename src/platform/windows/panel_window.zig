//! Windows' panel window: a layered popup presented from a DIB, or a framed window painted on WM_PAINT, as the Map Panel is.
const std = @import("std");
const win32 = @import("../win32.zig");
const event_decoder = @import("event_decoder.zig");
const focus_grant = @import("focus_grant.zig");
const fonts = @import("../fonts.zig");
const gdi_overlay = @import("gdi_overlay.zig");
const overlay_bitmap = @import("../overlay_bitmap.zig");
const text = @import("../text.zig");
const topmost = @import("topmost.zig");
const window_event = @import("../window_event.zig");
const window_id = @import("../window_id.zig");
const log = @import("../../log.zig");

const OverlayBitmap = overlay_bitmap.OverlayBitmap;
const WindowEvent = window_event.WindowEvent;
const slog = log.Scoped("panel_window");

/// Panels make their windows with the module handle.
pub const Instance = win32.HINSTANCE;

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
    settled: win32.SIZE,
    opacity: u8 = 255,
};

const ZOrder = struct { insert_after: win32.HWND, flags: win32.UINT };

pub const PanelWindow = struct {
    hwnd: win32.HWND,
    allocator: std.mem.Allocator,
    is_topmost: bool,
    font: text.CachedFont = .{},
    /// A smaller font for headers and secondary text; ensureSmallFont makes it.
    small_font: text.CachedFont = .{},
    bitmap: ?OverlayBitmap = null,
    /// The client width; -1 forces an overlay's resize on the first frame, and a normal window's owner keeps it from WM_SIZE.
    width: i32 = -1,
    /// The client height; like `width`.
    height: i32 = -1,
    last_signature: ?u64 = null,
    /// Where the settings last put the panel, so a drag isn't undone by followPosition until the settings change.
    placed: win32.POINT = .{ .x = 0, .y = 0 },
    /// Null for a borderless overlay.
    native: ?NativeState = null,

    pub fn init(allocator: std.mem.Allocator, instance: win32.HINSTANCE, class_name: [*:0]const u8, title: [*:0]const u8, rect: win32.RECT, is_topmost: bool) !PanelWindow {
        const hwnd = win32.CreateWindowExA(
            withTopmost(OVERLAY_EX_STYLE, is_topmost),
            class_name,
            title,
            win32.WS_POPUP,
            rect.left,
            rect.top,
            rect.right - rect.left,
            rect.bottom - rect.top,
            null,
            null,
            instance,
            null,
        ) orelse return error.CreateWindowFailed;
        errdefer _ = win32.DestroyWindow(hwnd);
        try markAsPanel(hwnd);
        return .{ .hwnd = hwnd, .allocator = allocator, .is_topmost = is_topmost, .placed = .{ .x = rect.left, .y = rect.top } };
    }

    /// A framed window on the taskbar, painted on WM_PAINT through `paint`, that draws its own title bar.
    /// `class_name`: its window procedure passes WM_NCCALCSIZE to calcClientArea.
    /// `client_rect`: the area inside its frame.
    pub fn initNative(allocator: std.mem.Allocator, instance: win32.HINSTANCE, class_name: [*:0]const u8, title: [*:0]const u8, client_rect: win32.RECT, is_topmost: bool) !PanelWindow {
        const width = win32.rectWidth(client_rect);
        const height = win32.rectHeight(client_rect);
        const outer = outerSize(width, height, win32.dpiForPoint(.{ .x = client_rect.left, .y = client_rect.top }));
        const hwnd = win32.CreateWindowExA(withTopmost(NATIVE_EX_STYLE, is_topmost), class_name, title, NATIVE_STYLE, client_rect.left, client_rect.top, outer.cx, outer.cy, null, null, instance, null) orelse return error.CreateWindowFailed;
        errdefer _ = win32.DestroyWindow(hwnd);
        try markAsPanel(hwnd);
        // A layered window doesn't show until this is called.
        if (!win32.toBool(win32.SetLayeredWindowAttributes(hwnd, 0, 255, win32.LWA_ALPHA))) return error.SetOpacityFailed;

        const dark_mode: win32.DWORD = 1;
        _ = win32.DwmSetWindowAttribute(hwnd, win32.DWMWA_USE_IMMERSIVE_DARK_MODE, &dark_mode, @sizeOf(win32.DWORD));
        if (win32.LoadIconA(instance, @ptrFromInt(win32.APP_ICON_ID))) |icon| {
            _ = win32.SendMessageA(hwnd, win32.WM_SETICON, win32.ICON_BIG, win32.ptrToLparam(icon));
            _ = win32.SendMessageA(hwnd, win32.WM_SETICON, win32.ICON_SMALL, win32.ptrToLparam(icon));
        }
        return .{
            .hwnd = hwnd,
            .allocator = allocator,
            .is_topmost = is_topmost,
            .placed = .{ .x = client_rect.left, .y = client_rect.top },
            .width = width,
            .height = height,
            .native = .{ .settled = .{ .cx = width, .cy = height } },
        };
    }

    /// A normal window's full size for a client area of `width`×`height`, its frame drawn at `dpi`.
    pub fn outerSize(width: i32, height: i32, dpi: u32) win32.SIZE {
        var rect: win32.RECT = .{ .left = 0, .top = 0, .right = width, .bottom = height };
        if (!win32.toBool(win32.AdjustWindowRectExForDpi(&rect, NATIVE_STYLE, win32.FALSE, NATIVE_EX_STYLE, dpi))) slog.warn("Failed to measure the window's frame: error {d}", .{win32.GetLastError()});
        // No frame above, as calcClientArea gives the caption's room to the client area.
        return .{ .cx = win32.rectWidth(rect), .cy = rect.bottom };
    }

    /// Moves the panel when its configured position changes.
    pub fn followPosition(self: *PanelWindow, x: i32, y: i32) void {
        if (self.placed.x == x and self.placed.y == y) return;
        self.placed = .{ .x = x, .y = y };
        const z_order = self.zOrderOnMove();
        _ = win32.SetWindowPos(self.hwnd, z_order.insert_after, x, y, 0, 0, z_order.flags | win32.SWP_NOSIZE | win32.SWP_NOACTIVATE);
        topmost.restoreCeiling();
    }

    /// Moves the panel under the user's drag, keeping its place in the z-order; followPosition then sees the saved position as reached.
    pub fn dragTo(self: *PanelWindow, x: i32, y: i32) void {
        self.placed = .{ .x = x, .y = y };
        _ = win32.SetWindowPos(self.hwnd, win32.HWND_NOTOPMOST, x, y, 0, 0, win32.SWP_NOZORDER | win32.SWP_NOSIZE | win32.SWP_NOACTIVATE);
    }

    /// Resizes a normal window when its configured client size changes; a maximized one waits until it's restored.
    pub fn followSize(self: *PanelWindow, width: i32, height: i32) void {
        const native = if (self.native) |*state| state else return;
        if (native.settled.cx == width and native.settled.cy == height) return;
        if (win32.isWindowZoomed(self.hwnd)) return;
        native.settled = .{ .cx = width, .cy = height };
        const outer = outerSize(width, height, win32.GetDpiForWindow(self.hwnd));
        _ = win32.SetWindowPos(self.hwnd, win32.HWND_NOTOPMOST, 0, 0, outer.cx, outer.cy, win32.SWP_NOMOVE | win32.SWP_NOZORDER | win32.SWP_NOACTIVATE);
    }

    /// Minimized counts as shown.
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

    /// Arrives as close_requested, once this message is handled, as the frame's close button does.
    pub fn requestClose(self: *const PanelWindow) void {
        self.postCommand(win32.SC_CLOSE);
    }

    /// As the taskbar shows it.
    pub fn setTitle(self: *const PanelWindow, title: [:0]const u8) void {
        _ = win32.SetWindowTextA(self.hwnd, title.ptr);
    }

    pub fn takeKeyboard(self: *const PanelWindow) !void {
        if (!focus_grant.setForegroundWindow(self.hwnd)) return error.ForegroundRefused;
        _ = win32.SetFocus(self.hwnd);
    }

    /// Posted as Windows' own buttons send it, so the window acts on it once the current message is done.
    fn postCommand(self: *const PanelWindow, command: win32.WPARAM) void {
        if (!win32.toBool(win32.PostMessageA(self.hwnd, win32.WM_SYSCOMMAND, command, 0))) slog.warn("Failed to send a panel window command {d}: error {d}", .{ command, win32.GetLastError() });
    }

    /// Only touches the window when `is_topmost` changes, so it can be called every frame.
    pub fn followTopmost(self: *PanelWindow, is_topmost: bool) void {
        if (self.is_topmost == is_topmost) return;
        self.is_topmost = is_topmost;
        _ = win32.SetWindowPos(self.hwnd, if (is_topmost) win32.HWND_TOPMOST else win32.HWND_NOTOPMOST, 0, 0, 0, 0, win32.SWP_NOMOVE | win32.SWP_NOSIZE | win32.SWP_NOACTIVATE);
        if (is_topmost) topmost.restoreCeiling();
    }

    /// Back above the other topmost windows, such as a panel that raised itself over this popup.
    pub fn raiseTopmost(self: *const PanelWindow) void {
        if (!self.is_topmost) return;
        _ = win32.SetWindowPos(self.hwnd, win32.HWND_TOPMOST, 0, 0, 0, 0, win32.SWP_NOMOVE | win32.SWP_NOSIZE | win32.SWP_NOACTIVATE);
        topmost.restoreCeiling();
    }

    pub fn deinit(self: *PanelWindow) void {
        if (self.bitmap) |bitmap| bitmap.deinit();
        self.font.deinit(self.allocator);
        self.small_font.deinit(self.allocator);
        _ = win32.RemovePropA(self.hwnd, OWNER_PROP);
        _ = win32.RemovePropA(self.hwnd, PANEL_PROP);
        _ = win32.DestroyWindow(self.hwnd);
    }

    /// Lets the window proc find `owner` through ownerOf; call once `owner` is where it stays, as messages before then find none.
    pub fn attachOwner(self: *const PanelWindow, owner: *anyopaque) !void {
        if (!win32.toBool(win32.SetPropA(self.hwnd, OWNER_PROP, owner))) return error.SetPropFailed;
    }

    /// Makes `font` match these settings, recreating it after a live-previewed change.
    pub fn ensureFont(self: *PanelWindow, context: []const u8, name: []const u8, size: i32, weight: fonts.FontWeight) !void {
        try self.font.ensure(self.allocator, context, name, size, weight);
    }

    /// Like ensureFont, for `small_font`.
    pub fn ensureSmallFont(self: *PanelWindow, context: []const u8, name: []const u8, size: i32, weight: fonts.FontWeight) !void {
        try self.small_font.ensure(self.allocator, context, name, size, weight);
    }

    /// Whether `signature` matches the last frame shown, so there's nothing to redraw; keeps the window shown either way.
    pub fn isUnchanged(self: *const PanelWindow, signature: u64) bool {
        if (self.bitmap == null or self.last_signature != signature) return false;
        self.show();
        return true;
    }

    /// Sizes the window and its bitmap to `width`×`height`, and returns the bitmap cleared for drawing.
    pub fn beginFrame(self: *PanelWindow, width: i32, height: i32) !*OverlayBitmap {
        const bitmap = try self.sizeFrame(width, height);
        bitmap.clear();
        return bitmap;
    }

    /// Like beginFrame, filled with `argb` rather than cleared, for a panel whose background covers it all anyway.
    pub fn beginFrameFilled(self: *PanelWindow, width: i32, height: i32, argb: u32) !*OverlayBitmap {
        const bitmap = try self.sizeFrame(width, height);
        bitmap.fill(argb);
        return bitmap;
    }

    fn sizeFrame(self: *PanelWindow, width: i32, height: i32) !*OverlayBitmap {
        if (self.native == null and (width != self.width or height != self.height)) {
            const z_order = self.zOrderOnMove();
            _ = win32.SetWindowPos(self.hwnd, z_order.insert_after, 0, 0, width, height, z_order.flags | win32.SWP_NOMOVE | win32.SWP_NOACTIVATE);
            topmost.restoreCeiling();
            self.width = width;
            self.height = height;
        }
        return OverlayBitmap.ensureSize(&self.bitmap, width, height);
    }

    /// An overlay on top is raised again as it's moved or sized; anything else keeps its place.
    fn zOrderOnMove(self: *const PanelWindow) ZOrder {
        if (self.native == null and self.is_topmost) return .{ .insert_after = win32.HWND_TOPMOST, .flags = 0 };
        return .{ .insert_after = win32.HWND_NOTOPMOST, .flags = win32.SWP_NOZORDER };
    }

    /// Shows the frame drawn since beginFrame; `signature` identifies it for isUnchanged.
    pub fn present(self: *PanelWindow, opacity: u8, signature: u64) void {
        self.last_signature = signature;
        if (self.native) |*native| {
            if (native.opacity != opacity) {
                native.opacity = opacity;
                _ = win32.SetLayeredWindowAttributes(self.hwnd, 0, opacity, win32.LWA_ALPHA);
            }
            _ = win32.GdiFlush();
            _ = win32.InvalidateRect(self.hwnd, null, win32.FALSE);
            // WM_PAINT otherwise waits for an empty queue, which a moving mouse keeps from happening.
            _ = win32.UpdateWindow(self.hwnd);
        } else if (self.bitmap) |*bitmap| {
            gdi_overlay.presentLayered(self.hwnd, &bitmap.impl, opacity);
        }
        self.show();
    }

    /// For a normal window's WM_PAINT.
    pub fn paint(self: *const PanelWindow) void {
        var paint_info: win32.PAINTSTRUCT = undefined;
        const dc = win32.BeginPaint(self.hwnd, &paint_info) orelse return;
        defer _ = win32.EndPaint(self.hwnd, &paint_info);
        const bitmap = if (self.bitmap) |*shown| &shown.impl else return;
        _ = win32.BitBlt(dc, 0, 0, @intCast(bitmap.width), @intCast(bitmap.height), bitmap.mem_dc, 0, 0, win32.SRCCOPY);
    }

    fn show(self: *const PanelWindow) void {
        if (!win32.isWindowVisible(self.hwnd)) {
            topmost.show(self.hwnd, if (self.native == null) win32.SW_SHOWNOACTIVATE else win32.SW_SHOWNA);
        } else if (self.native == null) {
            // Not a native panel, as doing it each frame would undo a minimize.
            _ = win32.ShowWindow(self.hwnd, win32.SW_SHOWNOACTIVATE);
        }
    }

    pub fn hide(self: *const PanelWindow) void {
        _ = win32.ShowWindow(self.hwnd, win32.SW_HIDE);
    }

    /// Null, logged, if the window's position can't be read.
    pub fn bounds(self: *const PanelWindow) ?win32.RECT {
        var rect: win32.RECT = undefined;
        if (!win32.toBool(win32.GetWindowRect(self.hwnd, &rect))) {
            slog.warn("Failed to read the panel's position", .{});
            return null;
        }
        return rect;
    }

    /// Null, logged, if the window's position can't be read.
    pub fn topLeft(self: *const PanelWindow) ?win32.POINT {
        const rect = self.bounds() orelse return null;
        return .{ .x = rect.left, .y = rect.top };
    }

    /// Stable while the panel lives, for the diagnostics that key its drawn text on it.
    pub fn recordKey(self: *const PanelWindow) usize {
        return @intFromPtr(self.hwnd);
    }

    /// The window input arrives on, as snapping and drags name it.
    pub fn ownWindow(self: *const PanelWindow) win32.HWND {
        return self.hwnd;
    }

    pub fn setClickThrough(self: *const PanelWindow, is_click_through: bool) void {
        win32.setClickThroughStyle(self.hwnd, is_click_through);
    }

    pub fn windowId(self: *const PanelWindow) window_id.WindowId {
        return .fromHwnd(self.hwnd);
    }

    /// `screen` in the window's client pixels.
    pub fn clientPoint(self: *const PanelWindow, screen: window_event.Point) window_event.Point {
        var point: win32.POINT = .{ .x = screen.x, .y = screen.y };
        _ = win32.ScreenToClient(self.hwnd, &point);
        return .{ .x = point.x, .y = point.y };
    }

    /// Asks for one pointer_leave when the pointer next leaves; false if it couldn't be armed.
    pub fn trackPointerLeave(self: *const PanelWindow) bool {
        return win32.trackMouseLeave(self.hwnd);
    }

    /// Sends the pointer's moves and release here even outside the window, until releasePointer.
    pub fn capturePointer(self: *const PanelWindow) void {
        _ = win32.SetCapture(self.hwnd);
    }

    /// Ends capturePointer, which sends this window a capture_lost.
    pub fn releasePointer(self: *const PanelWindow) void {
        _ = self;
        _ = win32.ReleaseCapture();
    }

    /// Restarts the timer if it's running; each firing arrives as a timer event with `id`.
    pub fn startTimer(self: *const PanelWindow, id: usize, interval_ms: u32) !void {
        if (win32.SetTimer(self.hwnd, id, interval_ms, null) == 0) return error.SetTimerFailed;
    }

    pub fn stopTimer(self: *const PanelWindow, id: usize) void {
        _ = win32.KillTimer(self.hwnd, id);
    }
};

/// A window class whose procedure hands each panel window's input, as a WindowEvent, to `handle` on the `Owner` attachOwner stored.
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

/// The shown panels' visible rects, but `except`'s; as many as `buffer` holds.
pub fn shownBounds(except: win32.HWND, buffer: []win32.RECT) []win32.RECT {
    const Context = struct {
        buffer: []win32.RECT,
        count: usize = 0,
        except: win32.HWND,

        fn visit(hwnd: win32.HWND, lParam: win32.LPARAM) callconv(.c) win32.BOOL {
            const context = win32.lparamToPtr(@This(), lParam);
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
    var context: Context = .{ .buffer = buffer, .except = except };
    _ = win32.EnumThreadWindows(win32.GetCurrentThreadId(), Context.visit, win32.ptrToLparam(&context));
    return buffer[0..context.count];
}

/// Whether `hwnd` is some PanelWindow's window.
pub fn isPanel(hwnd: win32.HWND) bool {
    return win32.GetPropA(hwnd, PANEL_PROP) != null;
}

/// A normal window's WM_NCCALCSIZE: Windows' frame on the sides and bottom, and the client area up to the top edge.
pub fn calcClientArea(hwnd: win32.HWND, wParam: win32.WPARAM, lParam: win32.LPARAM) win32.LRESULT {
    if (wParam == 0) return win32.DefWindowProcA(hwnd, win32.WM_NCCALCSIZE, wParam, lParam);
    const params = win32.lparamToPtr(win32.NCCALCSIZE_PARAMS, lParam);
    const top = params.rgrc[0].top;
    const result = win32.DefWindowProcA(hwnd, win32.WM_NCCALCSIZE, wParam, lParam);
    params.rgrc[0].top = top;
    // A maximized window's frame hangs off the screen's edges.
    if (win32.isWindowZoomed(hwnd)) params.rgrc[0].top += resizeBorder(hwnd);
    return result;
}

/// A normal window's WM_NCHITTEST for its frame: Windows' own edges, and the top edge inside the client area; HTCLIENT elsewhere.
pub fn hitTestFrame(hwnd: win32.HWND, wParam: win32.WPARAM, lParam: win32.LPARAM) win32.LRESULT {
    const hit = win32.DefWindowProcA(hwnd, win32.WM_NCHITTEST, wParam, lParam);
    if (hit != win32.HTCLIENT or win32.isWindowZoomed(hwnd)) return hit;
    var point: win32.POINT = .{ .x = win32.lparamX(lParam), .y = win32.lparamY(lParam) };
    _ = win32.ScreenToClient(hwnd, &point);
    const border = resizeBorder(hwnd);
    if (point.y >= border) return win32.HTCLIENT;
    var client: win32.RECT = undefined;
    if (!win32.toBool(win32.GetClientRect(hwnd, &client))) return win32.HTTOP;
    if (point.x < border) return win32.HTTOPLEFT;
    if (point.x >= client.right - border) return win32.HTTOPRIGHT;
    return win32.HTTOP;
}

/// What attachOwner stored on `hwnd`, which must be an `Owner`; null before then and once the panel is torn down.
pub fn ownerOf(comptime Owner: type, hwnd: win32.HWND) ?*Owner {
    const owner = win32.GetPropA(hwnd, OWNER_PROP) orelse return null;
    return @ptrCast(@alignCast(owner));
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
    if (!win32.toBool(win32.SetPropA(hwnd, PANEL_PROP, hwnd))) return error.SetPropFailed;
}
