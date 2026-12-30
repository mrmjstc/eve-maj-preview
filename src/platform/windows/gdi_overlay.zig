//! DIB-backed layered windows: the bitmap drawn into, and presenting it.
const std = @import("std");
const win32 = @import("win32.zig");
const os_error = @import("os_error.zig");
const dirty_rows = @import("../../util/dirty_rows.zig");
const geometry = @import("../../util/geometry.zig");
const pixel_buffer = @import("../../util/pixel_buffer.zig");

/// A top-down 32bpp DIB section selected into its own memory DC, which a layered window shows as its alpha-blended source.
pub const OverlayBitmap = struct {
    memory_hdc: win32.HDC,
    bitmap: win32.HBITMAP,
    /// The bitmap's own memory, which goes with it.
    pixels: []u32,
    width: usize,
    height: usize,
    old_bitmap: win32.HGDIOBJ,

    pub fn canvas(self: *const OverlayBitmap) pixel_buffer.Canvas {
        return .{ .pixels = self.pixels, .width = self.width, .height = self.height };
    }

    /// Compatible with the screen.
    pub fn init(width: i32, height: i32) !OverlayBitmap {
        const screen_hdc = win32.GetDC(null) orelse return error.GetDCFailed;
        defer _ = win32.ReleaseDC(null, screen_hdc);
        const memory_hdc = win32.CreateCompatibleDC(screen_hdc) orelse return error.CreateDCFailed;
        errdefer _ = win32.DeleteDC(memory_hdc);

        var bitmap_info = std.mem.zeroes(win32.BITMAPINFO);
        bitmap_info.bmiHeader.biSize = @sizeOf(win32.BITMAPINFOHEADER);
        bitmap_info.bmiHeader.biWidth = width;
        // Negative height selects top-down row order.
        bitmap_info.bmiHeader.biHeight = -height;
        bitmap_info.bmiHeader.biPlanes = 1;
        bitmap_info.bmiHeader.biBitCount = 32;
        bitmap_info.bmiHeader.biCompression = win32.BI_RGB;

        var pixels: ?*anyopaque = null;
        const bitmap = win32.CreateDIBSection(memory_hdc, &bitmap_info, win32.DIB_RGB_COLORS, &pixels, null, 0) orelse return os_error.last(.err, error.CreateBitmapFailed);
        errdefer _ = win32.DeleteObject(win32.gdiObject(bitmap));

        const pixel_data: [*]u32 = @ptrCast(@alignCast(pixels orelse return error.CreateBitmapFailed));
        const old_bitmap = win32.SelectObject(memory_hdc, win32.gdiObject(bitmap)) orelse return error.SelectObjectFailed;

        return .{
            .memory_hdc = memory_hdc,
            .bitmap = bitmap,
            .pixels = pixel_data[0..@intCast(width * height)],
            .width = @intCast(width),
            .height = @intCast(height),
            .old_bitmap = old_bitmap,
        };
    }

    pub fn deinit(self: *OverlayBitmap) void {
        _ = win32.SelectObject(self.memory_hdc, self.old_bitmap);
        _ = win32.DeleteObject(win32.gdiObject(self.bitmap));
        _ = win32.DeleteDC(self.memory_hdc);
    }

    pub fn hasSize(self: *const OverlayBitmap, width: i32, height: i32) bool {
        return self.width == @as(usize, @intCast(width)) and self.height == @as(usize, @intCast(height));
    }
};

/// 0xAARRGGBB as a COLORREF's 0x00BBGGRR, dropping the alpha.
pub fn toColorRef(color: u32) u32 {
    const r = (color >> 16) & 0xFF;
    const g = (color >> 8) & 0xFF;
    const b = color & 0xFF;
    return (b << 16) | (g << 8) | r;
}

/// Pushes the bitmap to a layered window at its origin using per-pixel alpha, scaled by `opacity`.
pub fn presentLayered(hwnd: win32.HWND, bitmap: *const OverlayBitmap, opacity: u8) void {
    _ = updateLayered(hwnd, bitmap, opacity, null);
}

/// As presentLayered, but reports a failure, since a window stays invisible until its first present.
pub fn tryPresentLayered(hwnd: win32.HWND, bitmap: *const OverlayBitmap, opacity: u8) !void {
    if (!updateLayered(hwnd, bitmap, opacity, null)) return os_error.last(.warn, error.UpdateLayeredWindowFailed);
}

/// As presentLayered, but has Windows copy and recomposite only the rows in `rows`; the rest must already show.
pub fn presentLayeredRows(hwnd: win32.HWND, bitmap: *const OverlayBitmap, opacity: u8, rows: dirty_rows.Band) void {
    const dirty: geometry.Rect = .{ .left = 0, .top = @intCast(rows.top), .right = @intCast(bitmap.width), .bottom = @intCast(rows.bottom) };
    _ = updateLayered(hwnd, bitmap, opacity, &dirty);
}

/// `background` may be null for a layered/owner-drawn window that paints its own background.
pub fn registerWindowClass(
    instance: win32.HINSTANCE,
    window_proc: win32.WNDPROC,
    class_name: [*:0]const u8,
    background: ?win32.HBRUSH,
) !void {
    const cursor = win32.LoadCursorA(null, win32.IDC_ARROW);
    const window_class: win32.WNDCLASSEXA = .{
        .cbSize = @sizeOf(win32.WNDCLASSEXA),
        .style = 0,
        .lpfnWndProc = window_proc,
        .cbClsExtra = 0,
        .cbWndExtra = 0,
        .hInstance = instance,
        .hIcon = null,
        .hCursor = cursor,
        .hbrBackground = background,
        .lpszMenuName = null,
        .lpszClassName = class_name,
        .hIconSm = null,
    };

    if (win32.RegisterClassExA(&window_class) == 0) {
        return os_error.last(.err, error.RegisterClassFailed);
    }
}

/// A window class registered on its first `register`, then kept for the rest of the run; main thread only.
pub fn WindowClass(comptime class_name: [*:0]const u8, comptime window_proc: win32.WNDPROC) type {
    return struct {
        var g_is_registered = false;

        pub fn register(instance: win32.HINSTANCE) !void {
            if (g_is_registered) return;
            try registerWindowClass(instance, window_proc, class_name, null);
            g_is_registered = true;
        }
    };
}

/// A null `dirty` updates the whole window.
fn updateLayered(hwnd: win32.HWND, bitmap: *const OverlayBitmap, opacity: u8, dirty: ?*const geometry.Rect) bool {
    const window_size: geometry.Size = .{ .width = @intCast(bitmap.width), .height = @intCast(bitmap.height) };
    const source_point: geometry.Point = .{ .x = 0, .y = 0 };
    const blend: win32.BLENDFUNCTION = .{
        .BlendOp = win32.AC_SRC_OVER,
        .BlendFlags = 0,
        .SourceConstantAlpha = opacity,
        .AlphaFormat = win32.AC_SRC_ALPHA,
    };
    // A null hdcDst is valid with an hdcSrc: Windows uses the screen DC itself, sparing a GetDC/ReleaseDC pair every frame.
    const info: win32.UPDATELAYEREDWINDOWINFO = .{
        .cbSize = @sizeOf(win32.UPDATELAYEREDWINDOWINFO),
        .hdcDst = null,
        .pptDst = null,
        .psize = &window_size,
        .hdcSrc = bitmap.memory_hdc,
        .pptSrc = &source_point,
        .crKey = 0,
        .pblend = &blend,
        .dwFlags = win32.ULW_ALPHA,
        .prcDirty = dirty,
    };
    return win32.toBool(win32.UpdateLayeredWindowIndirect(hwnd, &info));
}
