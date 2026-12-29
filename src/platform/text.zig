//! Fonts made from a font setting, and the pen that measures and draws text with them into a pixel buffer, through FreeType.
const std = @import("std");
const freetype_font = @import("freetype/font.zig");
const eve_fonts = @import("eve_fonts.zig");
const fonts = @import("fonts.zig");
const font_files = @import("font_files.zig");
const pixel_buffer = @import("../util/pixel_buffer.zig");
const log = @import("../log.zig");

const Canvas = pixel_buffer.Canvas;
const slog = log.Scoped("text");

/// Owned by the CachedFont it came from; valid until that one's next `ensure` or `deinit`.
pub const Font = freetype_font.Font;
pub const TextSize = freetype_font.TextSize;

/// One font, remade only when its settings change: a bundled face, else EVE's own or the installed font the OS matches, else Geist.
pub const CachedFont = struct {
    /// Its own, as FreeType's isn't thread-safe and a cache of a dozen fonts can afford one each; null until the first ensure.
    library: ?freetype_font.Library = null,
    /// Null until the first ensure, and after one whose font couldn't be made.
    handle: ?Font = null,
    /// The installed font `handle` reads, shared with other fonts and released with it; null for a bundled face.
    file: ?*font_files.SharedFile = null,
    /// The settings `handle` was made from; owned, since the config frees its own on a rename.
    name: []const u8 = "",
    size: i32 = 0,
    weight: fonts.Weight = .regular,

    pub fn deinit(self: *CachedFont, allocator: std.mem.Allocator) void {
        self.release();
        if (self.library) |*library| library.deinit();
        allocator.free(self.name);
        self.* = .{};
    }

    /// Null until the first ensure, and after one whose font couldn't be made.
    pub fn font(self: *const CachedFont) ?Font {
        return self.handle;
    }

    /// Logs its own failures, naming the font by `context`; a font that can't be made isn't retried until the settings change.
    pub fn ensure(self: *CachedFont, allocator: std.mem.Allocator, context: []const u8, name: []const u8, size: i32, weight: fonts.Weight) !void {
        // Unset settings have size 0, which no font setting allows, so the first ensure always makes one.
        const is_unchanged = std.mem.eql(u8, self.name, name) and self.size == size and self.weight == weight;
        if (is_unchanged) return;

        if (self.library == null) self.library = freetype_font.Library.init() catch |err| {
            slog.err("Failed to start FreeType for the {s} font: {}", .{ context, err });
            return err;
        };
        const name_copy = allocator.dupe(u8, name) catch |err| {
            slog.err("Failed to allocate {s} font name: {}", .{ context, err });
            return err;
        };

        // Released only once nothing can return early, as the old settings would then name a font that's gone.
        self.release();
        // Cached anyway, so a failing font isn't retried and logged every frame.
        self.handle = self.open(allocator, context, name, @intCast(@max(1, size)), weight) catch |err| blk: {
            slog.err("Failed to create {s} font '{s}': {}", .{ context, name, err });
            break :blk null;
        };
        allocator.free(self.name);
        self.name = name_copy;
        self.size = size;
        self.weight = weight;
    }

    fn release(self: *CachedFont) void {
        if (self.handle) |*made| made.deinit();
        self.handle = null;
        if (self.file) |file| font_files.release(file);
        self.file = null;
    }

    /// The library must be started.
    fn open(self: *CachedFont, allocator: std.mem.Allocator, context: []const u8, name: []const u8, pixel_size: u32, weight: fonts.Weight) !Font {
        const library = &self.library.?;
        if (fonts.bundledFace(name, weight)) |face| return openBundled(allocator, library, face, pixel_size, weight);
        if (self.openInstalled(allocator, library, name, pixel_size, weight)) |installed| {
            if (installed) |made| return made;
        } else |err| {
            slog.warn("Failed to load the {s} font '{s}', so it's drawn in {s}: {}", .{ context, name, fonts.UI_FACE, err });
        }
        return openBundled(allocator, library, fonts.fallbackFace(weight), pixel_size, weight);
    }

    /// Null if EVE's font isn't installed, or where installed fonts aren't looked up.
    fn openInstalled(self: *CachedFont, allocator: std.mem.Allocator, library: *const freetype_font.Library, name: []const u8, pixel_size: u32, weight: fonts.Weight) !?Font {
        const shared = try font_files.acquire(allocator, name, weight) orelse return null;
        errdefer font_files.release(shared);
        const made: Font = try .init(allocator, library, shared.file.data, shared.file.face_index, pixel_size, .{
            .is_bold = weight.isBold(),
            .is_italic = weight.isItalic(),
            .rendering = if (eve_fonts.isFace(name)) .eve else .light,
        });
        self.file = shared;
        return made;
    }
};

/// Made by OverlayBitmap.pen.
pub const Pen = struct {
    canvas: Canvas,

    /// `left` and `top` are the text's own corner; opaque whatever `argb`'s alpha.
    pub fn draw(self: *const Pen, font: Font, text: []const u8, left: i32, top: i32, argb: u32) void {
        font.draw(self.canvas, left, top, text, argb | 0xFF00_0000);
    }
};

fn openBundled(allocator: std.mem.Allocator, library: *const freetype_font.Library, face: fonts.BundledFace, pixel_size: u32, weight: fonts.Weight) !Font {
    return .init(allocator, library, face.data, 0, pixel_size, .{ .is_bold = weight.isBold() and !face.is_bold, .is_italic = weight.isItalic() });
}
