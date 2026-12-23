//! A font at one size through FreeType: measuring a line of text, and drawing it antialiased into a pixel buffer.
const std = @import("std");
const freetype = @import("freetype.zig");
const pixel_buffer = @import("../../util/pixel_buffer.zig");
const log = @import("../../log.zig");

const Canvas = pixel_buffer.Canvas;
const slog = log.Scoped("freetype_font");

/// Drawn for a character the font lacks or a byte that isn't UTF-8.
const REPLACEMENT_CHARACTER = '?';
/// The widest glyph row kept; far past any thumbnail text size.
const MAX_GLYPH_WIDTH = 512;
/// Outlines alone, hinted as FT_RENDER_MODE_LIGHT draws them.
const LOAD_FLAGS = freetype.FT_LOAD_NO_BITMAP | freetype.FT_LOAD_TARGET_LIGHT;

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

/// In units of the font's scale.
pub const TextSize = struct {
    width: i32,
    /// The font's line height, the same for any text.
    height: i32,
};

/// What a font setting asks for; whatever the face itself lacks is faked.
pub const Style = struct {
    is_bold: bool = false,
    is_italic: bool = false,
};

/// A glyph as rendered, placed from the pen on the baseline.
const Glyph = struct {
    /// 26.6 fixed point.
    advance: freetype.FT_Pos,
    left: i32,
    top: i32,
    width: u32,
    /// Where its coverage starts in Glyphs.coverage, `width` bytes a row.
    start: usize,
    length: usize,
};

/// Each glyph a Font has used, rendered once, as rendering one costs several times what blending it does.
const Glyphs = struct {
    allocator: std.mem.Allocator,
    by_codepoint: std.AutoHashMapUnmanaged(u21, Glyph) = .empty,
    /// Every glyph's coverage, back to back; owned.
    coverage: std.ArrayList(u8) = .empty,
    /// Only the first failure is logged, as every draw retries it.
    has_logged_failure: bool = false,
};

/// A copy shares the original's face and glyphs, so is valid only until it's deinit.
pub const Font = struct {
    face: *freetype.FT_FaceRec,
    /// Owned, and shared by copies.
    glyphs: *Glyphs,
    /// Pixels to a unit, as the canvases it's drawn on have.
    scale: u31,
    should_embolden: bool,
    should_slant: bool,

    /// Borrows `data`, which must outlive the Font.
    /// `face_index`: which face of a font collection, or 0.
    /// `size`: in units of `scale` pixels.
    pub fn init(allocator: std.mem.Allocator, library: *const Library, data: []const u8, face_index: u32, size: u32, scale: u31, style: Style) !Font {
        var face: *freetype.FT_FaceRec = undefined;
        if (freetype.FT_New_Memory_Face(library.handle, data.ptr, @intCast(data.len), @intCast(face_index), &face) != 0) return error.FontLoadFailed;
        errdefer _ = freetype.FT_Done_Face(face);
        if (freetype.FT_Set_Pixel_Sizes(face, 0, size * scale) != 0) return error.FontSizeFailed;
        const glyphs = try allocator.create(Glyphs);
        glyphs.* = .{ .allocator = allocator };
        return .{
            .face = face,
            .glyphs = glyphs,
            .scale = scale,
            .should_embolden = style.is_bold and face.style_flags & freetype.FT_STYLE_FLAG_BOLD == 0,
            .should_slant = style.is_italic and face.style_flags & freetype.FT_STYLE_FLAG_ITALIC == 0,
        };
    }

    pub fn deinit(self: *Font) void {
        const allocator = self.glyphs.allocator;
        self.glyphs.by_codepoint.deinit(allocator);
        self.glyphs.coverage.deinit(allocator);
        allocator.destroy(self.glyphs);
        _ = freetype.FT_Done_Face(self.face);
    }

    pub fn measure(self: *const Font, text: []const u8) TextSize {
        var width: freetype.FT_Pos = 0;
        var it = codepoints(text);
        while (it.next()) |codepoint| {
            const glyph = self.cachedGlyph(codepoint) orelse continue;
            width += glyph.advance;
        }
        return .{ .width = unitsOf(width, self.scale), .height = self.lineHeight() };
    }

    /// `top` is the line's top, as measure's height counts down from it; clipped to the canvas, whose scale must be the font's.
    pub fn draw(self: *const Font, canvas: Canvas, left: i32, top: i32, text: []const u8, argb: u32) void {
        const by_pixel = canvas.byPixel();
        const pixel_left = left * self.scale;
        const baseline = top * self.scale + pixelsOf(self.face.size.metrics.ascender);
        var pen: freetype.FT_Pos = 0;
        var it = codepoints(text);
        while (it.next()) |codepoint| {
            const glyph = self.cachedGlyph(codepoint) orelse continue;
            if (glyph.length > 0) {
                const coverage = self.glyphs.coverage.items[glyph.start..][0..glyph.length];
                pixel_buffer.fillCoverage(by_pixel, pixel_left + pixelsOf(pen) + glyph.left, baseline - glyph.top, coverage, @intCast(glyph.width), argb);
            }
            pen += glyph.advance;
        }
    }

    /// Without the line gap, as the layouts' spacing was set by GDI's text height, which leaves it out.
    pub fn lineHeight(self: *const Font) i32 {
        return unitsOf(self.face.size.metrics.ascender - self.face.size.metrics.descender, self.scale);
    }

    /// Null, logged once, if it can't be kept.
    fn cachedGlyph(self: *const Font, codepoint: u21) ?Glyph {
        if (self.glyphs.by_codepoint.get(codepoint)) |cached| return cached;
        return self.renderGlyph(codepoint) catch |err| {
            if (!self.glyphs.has_logged_failure) slog.warn("Failed to keep a glyph of font '{s}', so its text has gaps: {}", .{ self.face.family_name orelse "", err });
            self.glyphs.has_logged_failure = true;
            return null;
        };
    }

    /// A glyph the face can't load or render is kept empty, so it isn't tried again.
    fn renderGlyph(self: *const Font, codepoint: u21) !Glyph {
        const glyphs = self.glyphs;
        try glyphs.by_codepoint.ensureUnusedCapacity(glyphs.allocator, 1);
        var glyph: Glyph = .{ .advance = 0, .left = 0, .top = 0, .width = 0, .start = glyphs.coverage.items.len, .length = 0 };
        if (self.load(codepoint)) {
            const slot = self.face.glyph;
            glyph.advance = slot.advance.x;
            if (freetype.FT_Render_Glyph(slot, freetype.FT_RENDER_MODE_LIGHT) == 0) {
                try keepBitmap(glyphs, &slot.bitmap, &glyph);
                glyph.left = slot.bitmap_left;
                glyph.top = slot.bitmap_top;
            }
        }
        glyphs.by_codepoint.putAssumeCapacity(codepoint, glyph);
        return glyph;
    }

    /// Falls back to the replacement character, and is false if even that's missing.
    fn load(self: *const Font, codepoint: u21) bool {
        if (freetype.FT_Load_Char(self.face, codepoint, LOAD_FLAGS) != 0) {
            if (freetype.FT_Load_Char(self.face, REPLACEMENT_CHARACTER, LOAD_FLAGS) != 0) return false;
        }
        // Before rendering, as both reshape the outline; emboldening also widens the advance.
        if (self.should_embolden) freetype.FT_GlyphSlot_Embolden(self.face.glyph);
        if (self.should_slant) freetype.FT_GlyphSlot_Oblique(self.face.glyph);
        return true;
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

/// Adds `bitmap` to the coverage, top row first, and sizes `glyph` to it; gray only, as FT_RENDER_MODE_LIGHT renders.
fn keepBitmap(glyphs: *Glyphs, bitmap: *const freetype.FT_Bitmap, glyph: *Glyph) !void {
    if (bitmap.pixel_mode != freetype.FT_PIXEL_MODE_GRAY) return;
    const buffer = bitmap.buffer orelse return;
    const width: usize = @min(bitmap.width, MAX_GLYPH_WIDTH);
    const pitch: isize = bitmap.pitch;
    try glyphs.coverage.ensureUnusedCapacity(glyphs.allocator, width * bitmap.rows);
    for (0..bitmap.rows) |row| {
        const row_start: isize = if (pitch >= 0) @as(isize, @intCast(row)) * pitch else @as(isize, @intCast(bitmap.rows - 1 - row)) * -pitch;
        glyphs.coverage.appendSliceAssumeCapacity(buffer[@intCast(row_start)..][0..width]);
    }
    glyph.width = @intCast(width);
    glyph.length = width * bitmap.rows;
}

/// FreeType's 26.6 fixed point, rounded to whole pixels.
fn pixelsOf(value: freetype.FT_Pos) i32 {
    return @intCast((value + 32) >> 6);
}

/// The same, rounded to whole units of `scale` pixels.
fn unitsOf(value: freetype.FT_Pos, scale: u31) i32 {
    return pixelsOf(@divFloor(value, scale));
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

test "unitsOf rounds to whole units of the scale's pixels" {
    try testing.expectEqual(2, unitsOf(2 * 64 + 31, 1));
    try testing.expectEqual(2, unitsOf(5 * 64 - 1, 2));
    try testing.expectEqual(3, unitsOf(5 * 64, 2));
}
