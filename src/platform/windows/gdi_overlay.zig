//! GDI drawing into DIB-backed layered windows: the bitmap, text helpers, and the hint box.
const std = @import("std");
const win32 = @import("win32.zig");
const fonts = @import("../fonts.zig");
const gdi_fonts = @import("gdi_fonts.zig");
const topmost = @import("topmost.zig");
const dirty_rows = @import("../../util/dirty_rows.zig");
const geometry = @import("../../util/geometry.zig");
const pixel_buffer = @import("../../util/pixel_buffer.zig");
const selected_font = @import("../../util/selected_font.zig");
const log = @import("../../log.zig");

const SelectedFont = selected_font.SelectedFont;
const slog = log.Scoped("gdi_overlay");

const HINT_BOX_CLASS_NAME = "EVE_HINT_BOX_CLASS";
/// Same per-line padding the thumbnail overlay gives its text runs.
const HINT_LINE_PADDING_X = 5;
const HINT_LINE_PADDING_Y = 2;
/// Longest hint line drawn.
const HINT_TEXT_MAX_BYTES = 256;

comptime {
    std.debug.assert(SelectedFont.FACE_SIZE == win32.LF_FACESIZE);
}

/// A top-down 32bpp DIB section selected into its own memory DC, drawn with GDI and then presented as a layered window's alpha-blended source.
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

    /// What windows/text.zig's Pen draws into.
    pub fn textTarget(self: *const OverlayBitmap) win32.HDC {
        return self.mem_dc;
    }

    /// For the hint box, which can't hold overlay_bitmap.zig's wrapper without an import cycle.
    fn ensureSize(slot: *?OverlayBitmap, width: i32, height: i32) !*OverlayBitmap {
        if (slot.*) |*existing| {
            if (existing.hasSize(width, height)) return existing;
            existing.deinit();
        }
        slot.* = null;
        slot.* = try create(width, height);
        return &slot.*.?;
    }
};

pub const CachedFont = struct {
    /// Null until the first ensure, and after one whose font couldn't be created.
    handle: ?win32.HFONT = null,
    /// The settings `handle` was made from; owns `name`, since the config frees its own on a rename.
    name: []const u8 = "",
    size: i32 = 0,
    weight: fonts.FontWeight = .regular,

    pub fn deinit(self: *CachedFont, allocator: std.mem.Allocator) void {
        if (self.handle) |old| _ = win32.DeleteObject(old);
        allocator.free(self.name);
        self.* = .{};
    }

    pub fn font(self: *const CachedFont) ?win32.HFONT {
        return self.handle;
    }

    pub fn ensure(self: *CachedFont, allocator: std.mem.Allocator, context: []const u8, name: []const u8, size: i32, weight: fonts.FontWeight) !void {
        // Unset settings have size 0, which no font setting allows, so the first ensure always makes one.
        const is_unchanged = std.mem.eql(u8, self.name, name) and self.size == size and self.weight == weight;
        if (is_unchanged) return;

        if (self.handle) |old| _ = win32.DeleteObject(old);
        self.handle = null;

        const terminated_name = allocator.dupeSentinel(u8, name, 0) catch |err| {
            slog.err("Failed to allocate {s} font name: {}", .{ context, err });
            return err;
        };
        defer allocator.free(terminated_name);

        const name_copy = allocator.dupe(u8, name) catch |err| {
            slog.err("Failed to allocate {s} font name: {}", .{ context, err });
            return err;
        };

        self.handle = gdi_fonts.create(terminated_name, size, weight);
        // Cached anyway, so a failing font isn't retried and logged every frame.
        if (self.handle == null) slog.err("Failed to create {s} font '{s}'", .{ context, name });

        allocator.free(self.name);
        self.name = name_copy;
        self.size = size;
        self.weight = weight;
    }
};

/// A topmost, click-through two-line hint box centred in given bounds, created on first use and hidden between uses.
pub const HintBox = struct {
    hwnd: ?win32.HWND = null,
    bitmap: ?OverlayBitmap = null,

    pub const Colors = struct { text: u32, background: u32 };

    pub fn deinit(self: *HintBox) void {
        if (self.bitmap) |*bitmap| bitmap.deinit();
        if (self.hwnd) |hwnd| _ = win32.DestroyWindow(hwnd);
    }

    pub fn show(self: *HintBox, instance: win32.HINSTANCE, font: win32.HFONT, colors: Colors, line1: []const u8, line2: []const u8, bounds: geometry.Rect) void {
        const measure_dc = win32.GetDC(null) orelse {
            slog.err("Failed to get the screen DC for the hint box", .{});
            return;
        };
        defer _ = win32.ReleaseDC(null, measure_dc);
        const old_measure_font = win32.SelectObject(measure_dc, font);
        const line1_size = hintLineSize(measure_dc, line1);
        const line2_size = hintLineSize(measure_dc, line2);
        if (old_measure_font) |previous_font| _ = win32.SelectObject(measure_dc, previous_font);

        const line_gap = 4;
        const box_padding = 10;
        const content_width = @max(line1_size.width, line2_size.width);
        const content_height = line1_size.height + line2_size.height + line_gap;
        const width: i32 = @intCast(content_width + box_padding * 2);
        const height: i32 = @intCast(content_height + box_padding * 2);

        const x = bounds.left + @divTrunc((bounds.width()) - width, 2);
        const y = bounds.top + @divTrunc((bounds.height()) - height, 2);

        if (self.hwnd) |hwnd| {
            _ = win32.SetWindowPos(hwnd, win32.HWND_TOPMOST, x, y, width, height, win32.SWP_NOACTIVATE);
            topmost.restoreCeiling();
        } else {
            HintBoxClass.register(instance) catch |err| {
                slog.err("Failed to register the hint box window class: {}", .{err});
                return;
            };
            self.hwnd = win32.CreateWindowExA(
                win32.WS_EX_LAYERED | win32.WS_EX_TOPMOST | win32.WS_EX_TOOLWINDOW | win32.WS_EX_NOACTIVATE | win32.WS_EX_TRANSPARENT,
                HINT_BOX_CLASS_NAME,
                "",
                win32.WS_POPUP,
                x,
                y,
                width,
                height,
                null,
                null,
                instance,
                null,
            ) orelse {
                slog.err("Failed to create hint box window", .{});
                return;
            };
        }

        const hwnd = self.hwnd.?;

        const overlay = OverlayBitmap.ensureSize(&self.bitmap, width, height) catch |err| {
            slog.err("Failed to allocate hint box bitmap: {}", .{err});
            return;
        };
        pixel_buffer.fillRect(overlay.canvas(), 0, 0, overlay.width, overlay.height, colors.background);

        const old_font = win32.SelectObject(overlay.mem_dc, font);
        defer {
            if (old_font) |previous_font| _ = win32.SelectObject(overlay.mem_dc, previous_font);
        }

        drawTextUtf8(HINT_TEXT_MAX_BYTES, overlay.mem_dc, box_padding + HINT_LINE_PADDING_X, box_padding + HINT_LINE_PADDING_Y, line1, colors.text);
        pixel_buffer.fixTextAlphaRect(overlay.canvas(), box_padding, box_padding, line1_size.width, line1_size.height);

        const line2_y: i32 = @intCast(box_padding + line1_size.height + line_gap);
        drawTextUtf8(HINT_TEXT_MAX_BYTES, overlay.mem_dc, box_padding + HINT_LINE_PADDING_X, line2_y + HINT_LINE_PADDING_Y, line2, colors.text);
        pixel_buffer.fixTextAlphaRect(overlay.canvas(), box_padding, line2_y, line2_size.width, line2_size.height);

        presentLayered(hwnd, overlay, 255);

        _ = win32.ShowWindow(hwnd, win32.SW_SHOWNOACTIVATE);
    }

    pub fn hide(self: *const HintBox) void {
        if (self.hwnd) |hwnd| {
            _ = win32.ShowWindow(hwnd, win32.SW_HIDE);
        }
    }
};

const HintBoxClass = WindowClass(HINT_BOX_CLASS_NAME, win32.DefWindowProcA);

/// 0xAARRGGBB as a COLORREF's 0x00BBGGRR, dropping the alpha.
pub fn toColorRef(color: u32) u32 {
    const r = (color >> 16) & 0xFF;
    const g = (color >> 8) & 0xFF;
    const b = color & 0xFF;
    return (b << 16) | (g << 8) | r;
}

/// The font selected into `dc`; logs its own failures, at debug as only the state file loses it.
pub fn selectedFont(dc: win32.HDC) ?SelectedFont {
    var metrics: win32.TEXTMETRICA = undefined;
    if (win32.GetTextMetricsA(dc, &metrics) == 0) {
        slog.debug("Failed to read the selected font's metrics", .{});
        return null;
    }
    var face: [win32.LF_FACESIZE + 1]u8 = @splat(0);
    if (win32.GetTextFaceA(dc, win32.LF_FACESIZE, &face) == 0) {
        slog.debug("Failed to read the selected font's face", .{});
        return null;
    }
    var font: SelectedFont = .{ .weight = metrics.tmWeight, .is_italic = metrics.tmItalic != 0, .height_px = metrics.tmHeight - metrics.tmInternalLeading };
    // Read up to the NUL: whether GetTextFaceA's count includes it varies.
    font.setFace(std.mem.sliceTo(&face, 0));
    return font;
}

/// What `font` realizes as in `dc`, logged like selectedFont; leaves `dc`'s selection as it was.
pub fn realizedFont(dc: win32.HDC, font: win32.HFONT) ?SelectedFont {
    const old_font = win32.SelectObject(dc, font);
    defer {
        if (old_font) |previous_font| _ = win32.SelectObject(dc, previous_font);
    }
    return selectedFont(dc);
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

/// UTF-8 text such as translated labels, cut to `buffer_size` bytes.
pub fn measureTextSizeUtf8(comptime buffer_size: usize, dc: win32.HDC, text: []const u8) geometry.Size {
    var wide: [buffer_size]u16 = undefined;
    const unit_count = toWide(buffer_size, text, &wide);
    var size: geometry.Size = .{ .width = 0, .height = 0 };
    _ = win32.GetTextExtentPoint32W(dc, &wide, @intCast(unit_count), &size);
    return size;
}

/// With a transparent background; cut like measureTextSizeUtf8.
pub fn drawTextUtf8(comptime buffer_size: usize, dc: win32.HDC, x: i32, y: i32, text: []const u8, color: u32) void {
    var wide: [buffer_size]u16 = undefined;
    const unit_count = toWide(buffer_size, text, &wide);
    _ = win32.SetBkMode(dc, win32.TRANSPARENT);
    _ = win32.SetTextColor(dc, toColorRef(color));
    _ = win32.TextOutW(dc, x, y, &wide, @intCast(unit_count));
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

/// UTF-8 to UTF-16 into `out`, truncating to `buffer_size` bytes; returns the number of UTF-16 units written.
fn toWide(comptime buffer_size: usize, text: []const u8, out: *[buffer_size]u16) usize {
    const length = @min(text.len, buffer_size);
    if (length == 0) return 0;
    const written = win32.MultiByteToWideChar(win32.CP_UTF8, 0, text.ptr, @intCast(length), out, @intCast(buffer_size));
    return @intCast(@max(0, written));
}

fn hintLineSize(dc: win32.HDC, text: []const u8) struct { width: usize, height: usize } {
    const size = measureTextSizeUtf8(HINT_TEXT_MAX_BYTES, dc, text);
    return .{
        .width = @intCast(@max(0, size.width) + HINT_LINE_PADDING_X * 2),
        .height = @intCast(@max(0, size.height) + HINT_LINE_PADDING_Y * 2),
    };
}
