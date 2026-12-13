//! Fonts made from a font setting, and the pen that measures and draws text with them into a pixel buffer: GDI on Windows, FreeType on Linux.
const builtin = @import("builtin");

const impl = switch (builtin.os.tag) {
    .windows => @import("windows/text.zig"),
    .linux => @import("linux/text.zig"),
    else => @compileError("Unsupported OS"),
};

/// A handle a CachedFont owns; valid until its next `ensure` or `deinit`.
pub const Font = impl.Font;
/// `ensure(allocator, context, name, size, weight)`, `handle` and `deinit`.
pub const CachedFont = impl.CachedFont;
/// `init` takes what the OS draws into, a memory DC on Windows or a canvas on Linux; then `measure`, `draw`, `flush`, `realizedFont` and `deinit`.
pub const Pen = impl.Pen;

/// In pixels, without padding; `height` is the font's line height, whatever the text.
pub const Size = struct { width: i32, height: i32 };
