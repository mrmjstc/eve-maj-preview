//! The startup splash: the app mark, centred on the primary screen for a few seconds, or while a startup update installs; main thread only.
const std = @import("std");
const win32 = @import("platform/win32.zig");
const gdi_overlay = @import("platform/gdi_overlay.zig");
const rgba = @import("util/rgba.zig");
const log = @import("log.zig");

const slog = log.Scoped("splash");

const MARK_SIZE = 256;
const DURATION_MS = 2000;
const CLOSE_TIMER_ID: usize = 1;
const WINDOW_CLASS_NAME = "EVE_SPLASH_CLASS";
/// Straight RGBA, from the 256px frame of assets/icon.ico.
const PACKED_MARK = @embedFile("assets/icon_256x256.rgba.zlib");

const SplashClass = gdi_overlay.WindowClass(WINDOW_CLASS_NAME, windowProc);

/// Null once the splash has closed, or if it never showed.
var g_hwnd: ?win32.HWND = null;
var g_on_close: ?*const fn () void = null;
/// When show was called, so release still keeps the splash up DURATION_MS in all.
var g_shown_at: win32.Ticks = .{};
/// How many rows, from the bottom, the mark was last drawn in colour; showProgress redraws only when it changes.
var g_coloured_rows: u32 = MARK_SIZE;

/// Click-through and never activated, so it doesn't steal focus from a client.
pub fn show(instance: win32.HINSTANCE) void {
    g_shown_at = .now();
    g_hwnd = createWindow(instance) catch |err| {
        slog.warn("Failed to show the splash screen: {}", .{err});
        return;
    };
}

/// Keeps the splash up past DURATION_MS, until release.
pub fn hold() void {
    const hwnd = g_hwnd orelse return;
    _ = win32.KillTimer(hwnd, CLOSE_TIMER_ID);
}

/// Undoes hold: closes once the splash has been up DURATION_MS, or now if it has.
pub fn release() void {
    const hwnd = g_hwnd orelse return;
    const remaining_ms = DURATION_MS -| win32.Ticks.now().elapsedSince(g_shown_at);
    if (remaining_ms == 0) return close(hwnd);
    if (win32.SetTimer(hwnd, CLOSE_TIMER_ID, @intCast(remaining_ms), null) == 0) {
        slog.warn("Failed to time the splash screen, closing it now: error {d}", .{win32.GetLastError()});
        close(hwnd);
    }
}

/// Greys the mark at 0, then colours it in from the bottom up as `fraction` reaches 1.
pub fn showProgress(fraction: f32) void {
    const hwnd = g_hwnd orelse return;
    const coloured_rows: u32 = @intFromFloat(@round(std.math.clamp(fraction, 0, 1) * MARK_SIZE));
    if (coloured_rows == g_coloured_rows) return;
    present(hwnd, null, coloured_rows) catch |err| {
        slog.warn("Failed to show the update's progress on the splash screen: {}", .{err});
        return;
    };
    g_coloured_rows = coloured_rows;
}

/// Runs `callback` once the splash has closed, or now if it isn't showing.
pub fn afterClose(callback: *const fn () void) void {
    if (g_hwnd == null) return callback();
    g_on_close = callback;
}

fn createWindow(instance: win32.HINSTANCE) !win32.HWND {
    try SplashClass.register(instance);
    var work_area: win32.RECT = undefined;
    if (!win32.toBool(win32.SystemParametersInfoA(win32.SPI_GETWORKAREA, 0, &work_area, 0))) return error.GetWorkAreaFailed;
    const x = work_area.left + @divTrunc(work_area.right - work_area.left - MARK_SIZE, 2);
    const y = work_area.top + @divTrunc(work_area.bottom - work_area.top - MARK_SIZE, 2);

    const hwnd = win32.CreateWindowExA(
        win32.WS_EX_LAYERED | win32.WS_EX_TOPMOST | win32.WS_EX_TOOLWINDOW | win32.WS_EX_NOACTIVATE | win32.WS_EX_TRANSPARENT,
        WINDOW_CLASS_NAME,
        "EVE-Maj Preview",
        win32.WS_POPUP,
        x,
        y,
        MARK_SIZE,
        MARK_SIZE,
        null,
        null,
        instance,
        null,
    ) orelse return error.CreateWindowFailed;
    errdefer _ = win32.DestroyWindow(hwnd);

    try present(hwnd, .{ .x = x, .y = y }, MARK_SIZE);
    if (win32.SetTimer(hwnd, CLOSE_TIMER_ID, DURATION_MS, null) == 0) return error.SetTimerFailed;
    _ = win32.ShowWindow(hwnd, win32.SW_SHOWNOACTIVATE);
    return hwnd;
}

/// A null `position` keeps the window where it is; rows above the bottom `coloured_rows` are grey.
fn present(hwnd: win32.HWND, position: ?win32.POINT, coloured_rows: u32) !void {
    const screen_dc = win32.GetDC(null) orelse return error.GetDCFailed;
    defer _ = win32.ReleaseDC(null, screen_dc);
    // UpdateLayeredWindow keeps its own copy, so the bitmap goes once it's shown.
    const bitmap: gdi_overlay.OverlayBitmap = try .init(screen_dc, MARK_SIZE, MARK_SIZE);
    defer bitmap.deinit();

    const pixels = std.mem.sliceAsBytes(bitmap.pixels[0 .. MARK_SIZE * MARK_SIZE]);
    var input: std.Io.Reader = .fixed(PACKED_MARK);
    var decompress: std.compress.flate.Decompress = .init(&input, .zlib, &.{});
    var output: std.Io.Writer = .fixed(pixels);
    const unpacked_length = try decompress.reader.streamRemaining(&output);
    if (unpacked_length != pixels.len) return error.InvalidMark;
    rgba.greyAboveBottom(pixels, MARK_SIZE, coloured_rows);
    rgba.toPremultipliedBgra(pixels);

    var destination: win32.POINT = position orelse .{ .x = 0, .y = 0 };
    var size: win32.SIZE = .{ .cx = MARK_SIZE, .cy = MARK_SIZE };
    var source: win32.POINT = .{ .x = 0, .y = 0 };
    const blend: win32.BLENDFUNCTION = .{
        .BlendOp = win32.AC_SRC_OVER,
        .BlendFlags = 0,
        .SourceConstantAlpha = 255,
        .AlphaFormat = win32.AC_SRC_ALPHA,
    };
    if (!win32.toBool(win32.UpdateLayeredWindow(hwnd, screen_dc, if (position == null) null else &destination, &size, bitmap.mem_dc, &source, 0, &blend, win32.ULW_ALPHA))) {
        return error.UpdateLayeredWindowFailed;
    }
}

fn close(hwnd: win32.HWND) void {
    _ = win32.KillTimer(hwnd, CLOSE_TIMER_ID);
    _ = win32.DestroyWindow(hwnd);
    g_hwnd = null;
    const on_close = g_on_close orelse return;
    g_on_close = null;
    on_close();
}

fn windowProc(hwnd: win32.HWND, msg: win32.UINT, wParam: win32.WPARAM, lParam: win32.LPARAM) callconv(.c) win32.LRESULT {
    if (msg != win32.WM_TIMER or wParam != CLOSE_TIMER_ID) return win32.DefWindowProcA(hwnd, msg, wParam, lParam);
    close(hwnd);
    return 0;
}
