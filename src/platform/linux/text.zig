//! Linux's text: the bundled fonts through FreeType, drawn straight into a premultiplied canvas.
const std = @import("std");
const freetype = @import("freetype.zig");
const freetype_font = @import("freetype_font.zig");
const fonts = @import("../fonts.zig");
const text_mod = @import("../text.zig");
const pixel_buffer = @import("../../util/pixel_buffer.zig");
const selected_font = @import("../../util/selected_font.zig");
const log = @import("../../log.zig");

const Canvas = pixel_buffer.Canvas;
const SelectedFont = selected_font.SelectedFont;
const Size = text_mod.Size;
const slog = log.Scoped("text");

pub const Font = freetype_font.Font;

/// Win32's FW_NORMAL and FW_BOLD, which SelectedFont's weight counts in.
const NORMAL_WEIGHT = 400;
const BOLD_WEIGHT = 700;

/// One font, remade only when its settings change; drawn in the bundled face fonts.bundledData picks for them.
pub const CachedFont = struct {
    /// Its own, which a cache of a dozen fonts can afford; null until the first ensure.
    library: ?freetype_font.Library = null,
    /// Null until the first ensure, and after one whose font couldn't be made.
    handle: ?Font = null,
    /// The settings `handle` was made from; owned, since the config frees its own on a rename.
    name: []const u8 = "",
    size: i32 = 0,
    weight: fonts.FontWeight = .regular,

    pub fn deinit(self: *CachedFont, allocator: std.mem.Allocator) void {
        if (self.handle) |*font| font.deinit();
        if (self.library) |*library| library.deinit();
        allocator.free(self.name);
        self.* = .{};
    }

    /// Makes `handle` match these settings and logs its own failures, naming the font by `context`.
    pub fn ensure(self: *CachedFont, allocator: std.mem.Allocator, context: []const u8, name: []const u8, size: i32, weight: fonts.FontWeight) !void {
        // Unset settings have size 0, which no font setting allows, so the first ensure always makes one.
        const is_unchanged = std.mem.eql(u8, self.name, name) and self.size == size and self.weight == weight;
        if (is_unchanged) return;

        if (self.handle) |*font| font.deinit();
        self.handle = null;
        if (self.library == null) self.library = freetype_font.Library.init() catch |err| {
            slog.err("Failed to start FreeType for the {s} font: {}", .{ context, err });
            return err;
        };
        const name_copy = allocator.dupe(u8, name) catch |err| {
            slog.err("Failed to allocate {s} font name: {}", .{ context, err });
            return err;
        };

        // Cached anyway, so a failing font isn't retried and logged every frame.
        self.handle = Font.init(&self.library.?, fonts.bundledData(name, weight), @intCast(@max(1, size))) catch |err| blk: {
            slog.err("Failed to create {s} font '{s}': {}", .{ context, name, err });
            break :blk null;
        };
        allocator.free(self.name);
        self.name = name_copy;
        self.size = size;
        self.weight = weight;
    }
};

pub const Pen = struct {
    canvas: Canvas,

    pub fn init(canvas: Canvas) Pen {
        return .{ .canvas = canvas };
    }

    pub fn deinit(self: *const Pen) void {
        _ = self;
    }

    pub fn measure(self: *Pen, font: Font, text: []const u8) Size {
        _ = self;
        const size = font.measure(text);
        return .{ .width = size.width, .height = size.height };
    }

    /// `left` and `top` are the text's own corner; opaque whatever `argb`'s alpha, as on Windows.
    pub fn draw(self: *Pen, font: Font, text: []const u8, left: i32, top: i32, argb: u32) void {
        font.draw(self.canvas, left, top, text, argb | 0xFF00_0000);
    }

    /// FreeType draws straight into the canvas, so there's nothing waiting.
    pub fn flush(self: *const Pen) void {
        _ = self;
    }

    pub fn realizedFont(self: *const Pen, font: Font) ?SelectedFont {
        _ = self;
        const face = font.face;
        var realized: SelectedFont = .{
            .weight = if (face.style_flags & freetype.FT_STYLE_FLAG_BOLD != 0) BOLD_WEIGHT else NORMAL_WEIGHT,
            .is_italic = face.style_flags & freetype.FT_STYLE_FLAG_ITALIC != 0,
            .height_px = face.size.metrics.y_ppem,
        };
        if (face.family_name) |family| realized.setFace(std.mem.span(family));
        return realized;
    }
};
