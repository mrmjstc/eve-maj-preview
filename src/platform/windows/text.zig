//! Windows' text: GDI fonts, drawn into an overlay bitmap's memory DC.
const win32 = @import("../win32.zig");
const gdi_overlay = @import("../gdi_overlay.zig");
const text_mod = @import("../text.zig");
const selected_font = @import("../../util/selected_font.zig");

const SelectedFont = selected_font.SelectedFont;
const Size = text_mod.Size;

pub const Font = win32.HFONT;
pub const CachedFont = gdi_overlay.CachedFont;

/// The longest text measured or drawn at once, in bytes; the rest is cut off.
const MAX_TEXT_LENGTH = 256;

/// Selects each font into the DC as it's used.
pub const Pen = struct {
    dc: win32.HDC,
    /// The DC's own font, put back by deinit; null until the first select.
    original_font: ?win32.HANDLE = null,

    pub fn init(dc: win32.HDC) Pen {
        return .{ .dc = dc };
    }

    pub fn deinit(self: *const Pen) void {
        if (self.original_font) |font| _ = win32.SelectObject(self.dc, font);
    }

    pub fn measure(self: *Pen, font: Font, text: []const u8) Size {
        self.select(font);
        const size = gdi_overlay.measureTextSizeUtf8(MAX_TEXT_LENGTH, self.dc, text);
        return .{ .width = @max(0, size.cx), .height = @max(0, size.cy) };
    }

    /// `left` and `top` are the text's own corner; opaque whatever `argb`'s alpha, as GDI draws.
    pub fn draw(self: *Pen, font: Font, text: []const u8, left: i32, top: i32, argb: u32) void {
        self.select(font);
        gdi_overlay.drawTextUtf8(MAX_TEXT_LENGTH, self.dc, left, top, text, argb);
    }

    /// Before drawing on the bitmap's pixels directly, as GDI batches its text.
    pub fn flush(self: *const Pen) void {
        _ = self;
        _ = win32.GdiFlush();
    }

    /// As GDI realized `font`, which may be a substitute for the face asked for.
    pub fn realizedFont(self: *const Pen, font: Font) ?SelectedFont {
        return gdi_overlay.realizedFont(self.dc, font);
    }

    fn select(self: *Pen, font: Font) void {
        const previous = win32.SelectObject(self.dc, font);
        if (self.original_font == null) self.original_font = previous;
    }
};
