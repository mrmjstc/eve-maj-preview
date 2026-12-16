//! DIB-backed layered windows: the bitmap drawn into, and presenting it.
const std = @import("std");
const win32 = @import("win32.zig");
const dirty_rows = @import("../../util/dirty_rows.zig");
const geometry = @import("../../util/geometry.zig");
const pixel_buffer = @import("../../util/pixel_buffer.zig");

/// A top-down 32bpp DIB section selected into its own memory DC, which a layered window shows as its alpha-blended source.
pub const OverlayBitmap = struct {
    mem_dc: win32.HDC,
    bitmap: win32.HBITMAP,
    pixels: [*]u32,
    width: usize,
    height: usize,
    old_bitmap: win32.HANDLE,

    pub fn canvas(self: *const OverlayBitmap) pixel_buffer.Canvas {
        return .{ .pixels = self.pixels, .width = self.width, .height = self.height };
    }

    pub fn init(screen_dc: win32.HDC, width: i32, height: i32) !OverlayBitmap {
        const mem_dc = win32.CreateCompatibleDC(screen_dc) orelse return error.CreateDCFailed;
        errdefer _ = win32.DeleteDC(mem_dc);

        var bitmap_info = std.mem.zeroes(win32.BITMAPINFO);
        bitmap_info.bmiHeader.biSize = @sizeOf(win32.BITMAPINFOHEADER);
        bitmap_info.bmiHeader.biWidth = width;
        // Negative height selects top-down row order.
        bitmap_info.bmiHeader.biHeight = -height;
        bitmap_info.bmiHeader.biPlanes = 1;
        bitmap_info.bmiHeader.biBitCount = 32;
        bitmap_info.bmiHeader.biCompression = win32.BI_RGB;

        var pixels: ?*anyopaque = null;
        const bitmap = win32.CreateDIBSection(mem_dc, &bitmap_info, win32.DIB_RGB_COLORS, &pixels, null, 0) orelse return error.CreateBitmapFailed;
        errdefer _ = win32.DeleteObject(bitmap);

        const pixel_data: [*]u32 = @ptrCast(@alignCast(pixels orelse return error.CreateBitmapFailed));
        const old_bitmap = win32.SelectObject(mem_dc, bitmap) orelse return error.SelectObjectFailed;

        return .{
            .mem_dc = mem_dc,
            .bitmap = bitmap,
            .pixels = pixel_data,
            .width = @intCast(width),
            .height = @intCast(height),
            .old_bitmap = old_bitmap,
        };
    }

    pub fn deinit(self: *OverlayBitmap) void {
        _ = win32.SelectObject(self.mem_dc, self.old_bitmap);
        _ = win32.DeleteObject(self.bitmap);
        _ = win32.DeleteDC(self.mem_dc);
    }

    /// Compatible with the screen.
    pub fn create(width: i32, height: i32) !OverlayBitmap {
        const screen_dc = win32.GetDC(null) orelse return error.GetDCFailed;
        defer _ = win32.ReleaseDC(null, screen_dc);
        return init(screen_dc, width, height);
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
    updateLayered(hwnd, bitmap, opacity, null);
}

/// As presentLayered, but has Windows copy and recomposite only the rows in `rows`; the rest must already show.
pub fn presentLayeredRows(hwnd: win32.HWND, bitmap: *const OverlayBitmap, opacity: u8, rows: dirty_rows.Band) void {
    const dirty: geometry.Rect = .{ .left = 0, .top = @intCast(rows.top), .right = @intCast(bitmap.width), .bottom = @intCast(rows.bottom) };
    updateLayered(hwnd, bitmap, opacity, &dirty);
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
        return error.RegisterClassFailed;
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
fn updateLayered(hwnd: win32.HWND, bitmap: *const OverlayBitmap, opacity: u8, dirty: ?*const geometry.Rect) void {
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
        .hdcSrc = bitmap.mem_dc,
        .pptSrc = &source_point,
        .crKey = 0,
        .pblend = &blend,
        .dwFlags = win32.ULW_ALPHA,
        .prcDirty = dirty,
    };
    _ = win32.UpdateLayeredWindowIndirect(hwnd, &info);
}
