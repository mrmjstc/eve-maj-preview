//! The update splash: the app mark, centred on the primary screen while a startup update installs; main thread only.
const std = @import("std");
const win32 = @import("platform/win32.zig");
const gdi_overlay = @import("platform/windows/gdi_overlay.zig");
const geometry = @import("util/geometry.zig");
const rgba = @import("util/rgba.zig");
const log = @import("log.zig");

const slog = log.Scoped("splash");

const MARK_SIZE = 256;
const WINDOW_CLASS_NAME = "EVE_SPLASH_CLASS";
/// Straight RGBA, from the 256px frame of assets/icon.ico.
const PACKED_MARK = @embedFile("assets/icon_256x256.rgba.zlib");

const Class = gdi_overlay.WindowClass(WINDOW_CLASS_NAME, &win32.DefWindowProcA);

/// Null while the splash isn't showing.
var g_hwnd: ?win32.HWND = null;
/// How many rows, from the bottom, the mark was last drawn in colour; showProgress redraws only when it changes.
var g_coloured_rows: u32 = 0;

/// Grey until showProgress colours it in; click-through and never activated, so it doesn't steal focus from a client.
pub fn show(instance: win32.HINSTANCE) void {
    g_coloured_rows = 0;
    g_hwnd = createWindow(instance) catch |err| {
        slog.warn("Failed to show the splash screen: {}", .{err});
        return;
    };
}

/// Colours the mark in from the bottom up as `fraction` goes from 0 to 1.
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

pub fn close() void {
    const hwnd = g_hwnd orelse return;
    _ = win32.DestroyWindow(hwnd);
    g_hwnd = null;
}

fn createWindow(instance: win32.HINSTANCE) !win32.HWND {
    try Class.register(instance);
    var work_area: geometry.Rect = undefined;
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

    try present(hwnd, .{ .x = x, .y = y }, g_coloured_rows);
    _ = win32.ShowWindow(hwnd, win32.SW_SHOWNOACTIVATE);
    return hwnd;
}

/// A null `position` keeps the window where it is; rows above the bottom `coloured_rows` are grey.
fn present(hwnd: win32.HWND, position: ?geometry.Point, coloured_rows: u32) !void {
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

    var destination: geometry.Point = position orelse .{ .x = 0, .y = 0 };
    var size: geometry.Size = .{ .width = MARK_SIZE, .height = MARK_SIZE };
    var source: geometry.Point = .{ .x = 0, .y = 0 };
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
