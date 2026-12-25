//! Windows' splash: a layered popup, centred on the primary screen's work area; main thread only.
const win32 = @import("win32.zig");
const gdi_overlay = @import("gdi_overlay.zig");
const geometry = @import("../../util/geometry.zig");
const pixel_buffer = @import("../../util/pixel_buffer.zig");

const Canvas = pixel_buffer.Canvas;

const WINDOW_CLASS_NAME = "EVE_SPLASH_CLASS";

const Class = gdi_overlay.WindowClass(WINDOW_CLASS_NAME, &win32.DefWindowProcA);

/// Null while the splash isn't showing.
var g_hwnd: ?win32.HWND = null;

pub fn show(image: Canvas) !void {
    g_hwnd = try createWindow(image);
}

pub fn present(image: Canvas) !void {
    const hwnd = g_hwnd orelse return;
    try presentAt(hwnd, null, image);
}

pub fn close() void {
    const hwnd = g_hwnd orelse return;
    _ = win32.DestroyWindow(hwnd);
    g_hwnd = null;
}

fn createWindow(image: Canvas) !win32.HWND {
    const instance = win32.GetModuleHandleA(null) orelse return error.GetModuleHandleFailed;
    try Class.register(instance);
    var work_area: geometry.Rect = undefined;
    if (!win32.toBool(win32.SystemParametersInfoA(win32.SPI_GETWORKAREA, 0, &work_area, 0))) return error.GetWorkAreaFailed;
    const width: i32 = @intCast(image.width);
    const height: i32 = @intCast(image.height);
    const x = work_area.left + @divTrunc(work_area.width() - width, 2);
    const y = work_area.top + @divTrunc(work_area.height() - height, 2);

    const hwnd = win32.CreateWindowExA(
        win32.WS_EX_LAYERED | win32.WS_EX_TOPMOST | win32.WS_EX_TOOLWINDOW | win32.WS_EX_NOACTIVATE | win32.WS_EX_TRANSPARENT,
        WINDOW_CLASS_NAME,
        "EVE-Maj Preview",
        win32.WS_POPUP,
        x,
        y,
        width,
        height,
        null,
        null,
        instance,
        null,
    ) orelse return error.CreateWindowFailed;
    errdefer _ = win32.DestroyWindow(hwnd);

    try presentAt(hwnd, .{ .x = x, .y = y }, image);
    _ = win32.ShowWindow(hwnd, win32.SW_SHOWNOACTIVATE);
    return hwnd;
}

/// A null `position` keeps the window where it is.
fn presentAt(hwnd: win32.HWND, position: ?geometry.Point, image: Canvas) !void {
    const screen_hdc = win32.GetDC(null) orelse return error.GetDCFailed;
    defer _ = win32.ReleaseDC(null, screen_hdc);
    const width: i32 = @intCast(image.width);
    const height: i32 = @intCast(image.height);
    // UpdateLayeredWindow keeps its own copy, so the bitmap goes once it's shown.
    var bitmap: gdi_overlay.OverlayBitmap = try .init(screen_hdc, width, height);
    defer bitmap.deinit();
    const pixel_count = image.width * image.height;
    @memcpy(bitmap.pixels[0..pixel_count], image.pixels[0..pixel_count]);

    var destination: geometry.Point = position orelse .{ .x = 0, .y = 0 };
    var size: geometry.Size = .{ .width = width, .height = height };
    var source: geometry.Point = .{ .x = 0, .y = 0 };
    const blend: win32.BLENDFUNCTION = .{
        .BlendOp = win32.AC_SRC_OVER,
        .BlendFlags = 0,
        .SourceConstantAlpha = 255,
        .AlphaFormat = win32.AC_SRC_ALPHA,
    };
    if (!win32.toBool(win32.UpdateLayeredWindow(hwnd, screen_hdc, if (position == null) null else &destination, &size, bitmap.memory_hdc, &source, 0, &blend, win32.ULW_ALPHA))) {
        return error.UpdateLayeredWindowFailed;
    }
}
