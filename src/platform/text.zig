//! Fonts made from a font setting, and the pen that measures and draws text with them into a pixel buffer: GDI on Windows, FreeType on Linux.
const std = @import("std");
const builtin = @import("builtin");
const fonts = @import("fonts.zig");
const selected_font = @import("../util/selected_font.zig");

const SelectedFont = selected_font.SelectedFont;

const impl = switch (builtin.os.tag) {
    .windows => @import("windows/text.zig"),
    .linux => @import("linux/text.zig"),
    else => @compileError("Unsupported OS"),
};

/// In pixels, without padding; `height` is the font's line height, whatever the text.
pub const Size = struct { width: i32, height: i32 };

/// Owned by the CachedFont it came from; valid until that one's next `ensure` or `deinit`.
pub const Font = struct {
    impl: impl.Font,
};

/// One font, remade only when its settings change.
pub const CachedFont = struct {
    impl: impl.CachedFont = .{},

    pub fn deinit(self: *CachedFont, allocator: std.mem.Allocator) void {
        self.impl.deinit(allocator);
    }

    /// Logs its own failures, naming the font by `context`; a font that can't be made isn't retried until the settings change.
    pub fn ensure(self: *CachedFont, allocator: std.mem.Allocator, context: []const u8, name: []const u8, size: i32, weight: fonts.FontWeight) !void {
        return self.impl.ensure(allocator, context, name, size, weight);
    }

    /// Null until the first ensure, and after one whose font couldn't be made.
    pub fn font(self: *const CachedFont) ?Font {
        return .{ .impl = self.impl.handle orelse return null };
    }
};

/// Made by thumbnail_windows.penFor for an overlay bitmap.
pub const Pen = struct {
    impl: impl.Pen,

    pub fn deinit(self: *const Pen) void {
        self.impl.deinit();
    }

    pub fn measure(self: *Pen, font: Font, text: []const u8) Size {
        return self.impl.measure(font.impl, text);
    }

    /// `left` and `top` are the text's own corner; opaque whatever `argb`'s alpha.
    pub fn draw(self: *Pen, font: Font, text: []const u8, left: i32, top: i32, argb: u32) void {
        self.impl.draw(font.impl, text, left, top, argb);
    }

    /// Before drawing on the bitmap's pixels directly, as Windows batches its text.
    pub fn flush(self: *const Pen) void {
        self.impl.flush();
    }

    /// As the OS realized `font`, which may be a substitute for the face asked for.
    pub fn realizedFont(self: *const Pen, font: Font) ?SelectedFont {
        return self.impl.realizedFont(font.impl);
    }
};
