//! A font at one pixel size through FreeType: measuring a line of text, and drawing it antialiased into a pixel buffer.
const std = @import("std");
const freetype = @import("freetype.zig");
const pixel_buffer = @import("../../util/pixel_buffer.zig");

const Canvas = pixel_buffer.Canvas;

/// Drawn for a character the font lacks or a byte that isn't UTF-8.
const REPLACEMENT_CHARACTER = '?';
/// The widest glyph bitmap row drawn at once; far past any thumbnail text size.
const MAX_GLYPH_WIDTH = 512;

/// One per thread that draws text, as FreeType's library isn't thread-safe.
pub const Library = struct {
    handle: freetype.FT_Library,

    pub fn init() !Library {
        var handle: freetype.FT_Library = undefined;
        if (freetype.FT_Init_FreeType(&handle) != 0) return error.FreeTypeInitFailed;
        return .{ .handle = handle };
    }

    /// After every Font made from it.
    pub fn deinit(self: *Library) void {
        _ = freetype.FT_Done_FreeType(self.handle);
    }
};

pub const TextSize = struct {
    width: i32,
    /// The font's line height, the same for any text.
    height: i32,
};

pub const Font = struct {
    face: *freetype.FT_FaceRec,

    /// Borrows `data`, which must outlive the Font, as the bundled fonts' embedded bytes do.
    pub fn init(library: *const Library, data: []const u8, pixel_size: u32) !Font {
        var face: *freetype.FT_FaceRec = undefined;
        if (freetype.FT_New_Memory_Face(library.handle, data.ptr, @intCast(data.len), 0, &face) != 0) return error.FontLoadFailed;
        errdefer _ = freetype.FT_Done_Face(face);
        if (freetype.FT_Set_Pixel_Sizes(face, 0, pixel_size) != 0) return error.FontSizeFailed;
        return .{ .face = face };
    }

    pub fn deinit(self: *Font) void {
        _ = freetype.FT_Done_Face(self.face);
    }

    pub fn measure(self: *const Font, text: []const u8) TextSize {
        var width: freetype.FT_Pos = 0;
        var it = codepoints(text);
        while (it.next()) |codepoint| {
            if (!self.load(codepoint, 0)) continue;
            width += self.face.glyph.advance.x;
        }
        return .{ .width = pixelsOf(width), .height = self.lineHeight() };
    }

    /// `top` is the line's top, as measure's height counts down from it; clipped to the canvas.
    pub fn draw(self: *const Font, canvas: Canvas, left: i32, top: i32, text: []const u8, argb: u32) void {
        const baseline = top + pixelsOf(self.face.size.metrics.ascender);
        var pen: freetype.FT_Pos = 0;
        var it = codepoints(text);
        while (it.next()) |codepoint| {
            if (!self.load(codepoint, freetype.FT_LOAD_RENDER | freetype.FT_LOAD_TARGET_LIGHT)) continue;
            const glyph = self.face.glyph;
            drawBitmap(canvas, left + pixelsOf(pen) + glyph.bitmap_left, baseline - glyph.bitmap_top, &glyph.bitmap, argb);
            pen += glyph.advance.x;
        }
    }

    /// Without the line gap, as GDI's text height leaves it out.
    fn lineHeight(self: *const Font) i32 {
        return pixelsOf(self.face.size.metrics.ascender - self.face.size.metrics.descender);
    }

    /// Falls back to the replacement character; false if even that's missing.
    fn load(self: *const Font, codepoint: u21, flags: i32) bool {
        if (freetype.FT_Load_Char(self.face, codepoint, flags) == 0) return true;
        return freetype.FT_Load_Char(self.face, REPLACEMENT_CHARACTER, flags) == 0;
    }
};

const Codepoints = struct {
    text: []const u8,
    index: usize = 0,

    fn next(self: *Codepoints) ?u21 {
        if (self.index >= self.text.len) return null;
        const length = std.unicode.utf8ByteSequenceLength(self.text[self.index]) catch return self.skipByte();
        if (self.index + length > self.text.len) return self.skipByte();
        const bytes = self.text[self.index..];
        const decoded = switch (length) {
            1 => bytes[0],
            2 => std.unicode.utf8Decode2(bytes[0..2].*),
            3 => std.unicode.utf8Decode3(bytes[0..3].*),
            4 => std.unicode.utf8Decode4(bytes[0..4].*),
            // utf8ByteSequenceLength returns only 1 to 4.
            else => unreachable,
        };
        const codepoint = decoded catch return self.skipByte();
        self.index += length;
        return codepoint;
    }

    fn skipByte(self: *Codepoints) u21 {
        self.index += 1;
        return REPLACEMENT_CHARACTER;
    }
};

/// Gray bitmaps only, the only kind FT_LOAD_TARGET_LIGHT renders.
fn drawBitmap(canvas: Canvas, left: i32, top: i32, bitmap: *const freetype.FT_Bitmap, argb: u32) void {
    if (bitmap.pixel_mode != freetype.FT_PIXEL_MODE_GRAY) return;
    const buffer = bitmap.buffer orelse return;
    const width: usize = @min(bitmap.width, MAX_GLYPH_WIDTH);
    const pitch: isize = bitmap.pitch;
    for (0..bitmap.rows) |row| {
        const row_start: isize = if (pitch >= 0) @as(isize, @intCast(row)) * pitch else @as(isize, @intCast(bitmap.rows - 1 - row)) * -pitch;
        const coverage = buffer[@intCast(row_start)..][0..width];
        pixel_buffer.fillCoverage(canvas, left, top + @as(i32, @intCast(row)), coverage, @intCast(width), argb);
    }
}

/// FreeType's 26.6 fixed point, rounded to whole pixels.
fn pixelsOf(value: freetype.FT_Pos) i32 {
    return @intCast((value + 32) >> 6);
}

/// Each codepoint of `text`, with REPLACEMENT_CHARACTER for each byte that isn't UTF-8.
fn codepoints(text: []const u8) Codepoints {
    return .{ .text = text };
}

const testing = std.testing;

test "codepoints decodes UTF-8 and replaces a stray byte" {
    var it = codepoints("a\xc3\xa9\xffb");
    try testing.expectEqual('a', it.next());
    try testing.expectEqual(0xe9, it.next());
    try testing.expectEqual(REPLACEMENT_CHARACTER, it.next());
    try testing.expectEqual('b', it.next());
    try testing.expectEqual(null, it.next());
}

test "pixelsOf rounds 26.6 fixed point to whole pixels" {
    try testing.expectEqual(2, pixelsOf(2 * 64));
    try testing.expectEqual(3, pixelsOf(2 * 64 + 32));
    try testing.expectEqual(2, pixelsOf(2 * 64 + 31));
}
