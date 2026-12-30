//! Windows' splash: a layered popup, centred on the primary screen's work area; main thread only.
const win32 = @import("win32.zig");
const gdi_overlay = @import("gdi_overlay.zig");
const os_error = @import("os_error.zig");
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
    try presentImage(hwnd, image);
}

pub fn close() void {
    const hwnd = g_hwnd orelse return;
    _ = win32.DestroyWindow(hwnd);
    g_hwnd = null;
}

fn createWindow(image: Canvas) !win32.HWND {
    const instance = win32.GetModuleHandleA(null) orelse return os_error.last(.warn, error.GetModuleHandleFailed);
    try Class.register(instance);
    var work_area: geometry.Rect = undefined;
    if (!win32.toBool(win32.SystemParametersInfoA(win32.SPI_GETWORKAREA, 0, &work_area, 0))) return os_error.last(.warn, error.GetWorkAreaFailed);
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
    ) orelse return os_error.last(.warn, error.CreateWindowFailed);
    errdefer _ = win32.DestroyWindow(hwnd);

    try presentImage(hwnd, image);
    _ = win32.ShowWindow(hwnd, win32.SW_SHOWNOACTIVATE);
    return hwnd;
}

fn presentImage(hwnd: win32.HWND, image: Canvas) !void {
    // The window keeps its own copy, so the bitmap goes once it's shown.
    var bitmap: gdi_overlay.OverlayBitmap = try .init(@intCast(image.width), @intCast(image.height));
    defer bitmap.deinit();
    const pixel_count = image.width * image.height;
    @memcpy(bitmap.pixels[0..pixel_count], image.pixels[0..pixel_count]);
    try gdi_overlay.tryPresentLayered(hwnd, &bitmap, 255);
}
