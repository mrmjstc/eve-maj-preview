//! GDI's fonts: the bundled faces registered for this process, and fonts made from a font setting.
const win32 = @import("../win32.zig");
const fonts = @import("../fonts.zig");
const log = @import("../../log.zig");

const slog = log.Scoped("gdi_fonts");

/// Smoothed in greyscale like the dialog's text, as ClearType fringes light text on dark or see-through pixels.
/// `height_px`: the character height, leaving out internal leading, as a font setting's size means.
pub fn create(name: [:0]const u8, height_px: i32, weight: fonts.FontWeight) ?win32.HFONT {
    return win32.CreateFontA(
        -height_px,
        0,
        0,
        0,
        if (weight.isBold()) win32.FW_BOLD else win32.FW_NORMAL,
        if (weight.isItalic()) 1 else 0,
        0,
        0,
        win32.DEFAULT_CHARSET,
        win32.OUT_DEFAULT_PRECIS,
        win32.CLIP_DEFAULT_PRECIS,
        win32.ANTIALIASED_QUALITY,
        win32.DEFAULT_PITCH,
        name.ptr,
    );
}

/// Registers the bundled fonts for this process only, since not every Windows install ships them; fonts are released when the process exits.
pub fn loadBundled() void {
    for (fonts.BUNDLED_FONTS) |font| {
        var face_count: win32.DWORD = 0;
        if (win32.AddFontMemResourceEx(font.data.ptr, @intCast(font.data.len), null, &face_count) == null) {
            slog.warn("Failed to load bundled font '{s}'", .{font.name});
        }
    }
}
