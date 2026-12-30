//! A font at one pixel size through FreeType: measuring a line of text, and drawing it antialiased into a pixel buffer.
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
/// Coverage as EVE's client blends it, raised to 1/2.2.
const EVE_COVERAGE = eveCoverage();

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

/// How a font's glyphs are hinted, spaced and blended.
pub const Rendering = enum {
    /// Keeps the shapes, snapped only vertically, and spaces them by fractions of a pixel.
    light,
    /// As EVE's client draws its text: hinted both ways, a whole number of pixels apart, and blended bolder.
    eve,

    fn loadFlags(self: Rendering) i32 {
        return freetype.FT_LOAD_NO_BITMAP | switch (self) {
            .light => freetype.FT_LOAD_TARGET_LIGHT,
            .eve => freetype.FT_LOAD_FORCE_AUTOHINT,
        };
    }

    fn renderMode(self: Rendering) c_uint {
        return switch (self) {
            .light => freetype.FT_RENDER_MODE_LIGHT,
            .eve => freetype.FT_RENDER_MODE_NORMAL,
        };
    }

    fn advance(self: Rendering, hinted: freetype.FT_Pos) freetype.FT_Pos {
        return switch (self) {
            .light => hinted,
            .eve => @as(freetype.FT_Pos, pixelsOf(hinted)) << 6,
        };
    }
};

/// What a font setting asks for; whatever the face itself lacks is faked.
pub const Style = struct {
    is_bold: bool = false,
    is_italic: bool = false,
    rendering: Rendering = .light,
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
    /// Only the first failure is logged, as a font that fails one glyph often fails many, and on every draw.
    has_logged_failure: bool = false,
};

/// A copy shares the original's face and glyphs, so is valid only until it's deinit.
pub const Font = struct {
    face: *freetype.FT_FaceRec,
    /// Owned, and shared by copies.
    glyphs: *Glyphs,
    should_embolden: bool,
    should_slant: bool,
    rendering: Rendering,

    /// Borrows `data`, which must outlive the Font.
    /// `face_index`: which face of a font collection, or 0.
    pub fn init(allocator: std.mem.Allocator, library: *const Library, data: []const u8, face_index: u32, pixel_size: u32, style: Style) !Font {
        var face: *freetype.FT_FaceRec = undefined;
        if (freetype.FT_New_Memory_Face(library.handle, data.ptr, @intCast(data.len), @intCast(face_index), &face) != 0) return error.FontLoadFailed;
        errdefer _ = freetype.FT_Done_Face(face);
        if (freetype.FT_Set_Pixel_Sizes(face, 0, pixel_size) != 0) return error.FontSizeFailed;
        const glyphs = try allocator.create(Glyphs);
        glyphs.* = .{ .allocator = allocator };
        return .{
            .face = face,
            .glyphs = glyphs,
            .should_embolden = style.is_bold and face.style_flags & freetype.FT_STYLE_FLAG_BOLD == 0,
            .should_slant = style.is_italic and face.style_flags & freetype.FT_STYLE_FLAG_ITALIC == 0,
            .rendering = style.rendering,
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
        return .{ .width = pixelsOf(width), .height = self.lineHeight() };
    }

    /// `top` is the line's top, as measure's height counts down from it; clipped to the canvas.
    pub fn draw(self: *const Font, canvas: Canvas, left: i32, top: i32, text: []const u8, argb: u32) void {
        const baseline = top + pixelsOf(self.face.size.metrics.ascender);
        var pen: freetype.FT_Pos = 0;
        var it = codepoints(text);
        while (it.next()) |codepoint| {
            const glyph = self.cachedGlyph(codepoint) orelse continue;
            if (glyph.length > 0) {
                const coverage = self.glyphs.coverage.items[glyph.start..][0..glyph.length];
                pixel_buffer.fillCoverage(canvas, left + pixelsOf(pen) + glyph.left, baseline - glyph.top, coverage, @intCast(glyph.width), argb);
            }
            pen += glyph.advance;
        }
    }

    /// Without the line gap, as the layouts' spacing was set by GDI's text height, which leaves it out.
    pub fn lineHeight(self: *const Font) i32 {
        return pixelsOf(self.face.size.metrics.ascender - self.face.size.metrics.descender);
    }

    /// Null, logged once, if it can't be kept.
    fn cachedGlyph(self: *const Font, codepoint: u21) ?Glyph {
        if (self.glyphs.by_codepoint.get(codepoint)) |cached| return cached;
        return self.renderGlyph(codepoint) catch |err| {
            self.logGap(codepoint, err);
            return null;
        };
    }

    fn logGap(self: *const Font, codepoint: u21, err: anyerror) void {
        if (self.glyphs.has_logged_failure) return;
        self.glyphs.has_logged_failure = true;
        slog.warn("Failed to draw U+{X:0>4} in font '{s}', leaving a gap for it and any other that fails: {}", .{ codepoint, self.face.family_name orelse "", err });
    }

    /// A glyph the face can't load or render is kept empty, so it isn't tried again.
    fn renderGlyph(self: *const Font, codepoint: u21) !Glyph {
        const glyphs = self.glyphs;
        try glyphs.by_codepoint.ensureUnusedCapacity(glyphs.allocator, 1);
        var glyph: Glyph = .{ .advance = 0, .left = 0, .top = 0, .width = 0, .start = glyphs.coverage.items.len, .length = 0 };
        self.drawInto(codepoint, &glyph) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.LoadGlyphFailed, error.RenderGlyphFailed => self.logGap(codepoint, err),
        };
        glyphs.by_codepoint.putAssumeCapacity(codepoint, glyph);
        return glyph;
    }

    /// Fills `glyph` in; one that only fails to render still gets its advance.
    fn drawInto(self: *const Font, codepoint: u21, glyph: *Glyph) !void {
        if (!self.load(codepoint)) return error.LoadGlyphFailed;
        const slot = self.face.glyph;
        glyph.advance = self.rendering.advance(slot.advance.x);
        if (freetype.FT_Render_Glyph(slot, self.rendering.renderMode()) != 0) return error.RenderGlyphFailed;
        try keepBitmap(self.glyphs, &slot.bitmap, glyph);
        if (self.rendering == .eve) {
            for (self.glyphs.coverage.items[glyph.start..]) |*pixel| pixel.* = EVE_COVERAGE[pixel.*];
        }
        glyph.left = slot.bitmap_left;
        glyph.top = slot.bitmap_top;
    }

    /// Falls back to the replacement character, and is false if even that's missing.
    fn load(self: *const Font, codepoint: u21) bool {
        const load_flags = self.rendering.loadFlags();
        if (freetype.FT_Load_Char(self.face, codepoint, load_flags) != 0) {
            if (freetype.FT_Load_Char(self.face, REPLACEMENT_CHARACTER, load_flags) != 0) return false;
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

/// Adds `bitmap` to the coverage, top row first, and sizes `glyph` to it; gray only, as both rendering modes give.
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

fn eveCoverage() [256]u8 {
    @setEvalBranchQuota(100_000);
    var table: [256]u8 = undefined;
    for (&table, 0..) |*lifted, coverage| lifted.* = @intFromFloat(@round(255 * std.math.pow(f64, @as(f64, @floatFromInt(coverage)) / 255.0, 1.0 / 2.2)));
    return table;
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

test "EVE's text is spaced by whole pixels and blended bolder" {
    try testing.expectEqual(6 * 64, Rendering.eve.advance(6 * 64 + 20));
    try testing.expectEqual(6 * 64 + 20, Rendering.light.advance(6 * 64 + 20));
    try testing.expectEqual(0, EVE_COVERAGE[0]);
    try testing.expectEqual(255, EVE_COVERAGE[255]);
    try testing.expect(EVE_COVERAGE[64] > 128);
}

test "pixelsOf rounds 26.6 fixed point to whole pixels" {
    try testing.expectEqual(2, pixelsOf(2 * 64));
    try testing.expectEqual(3, pixelsOf(2 * 64 + 32));
    try testing.expectEqual(2, pixelsOf(2 * 64 + 31));
}
