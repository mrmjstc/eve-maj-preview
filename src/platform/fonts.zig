//! The bundled fonts, the weight/style choice every font setting uses, and the GDI fonts made from them.
const std = @import("std");
const win32 = @import("win32.zig");
const log = @import("../log.zig");

const slog = log.Scoped("fonts");

/// The config dialog's face, which GDI-drawn parts of the dialog, like the region overlay, match.
pub const UI_FACE = "Geist";
/// The dialog's semibold face, e.g. on its primary buttons.
pub const UI_SEMIBOLD_FACE = "Geist SemiBold";
pub const GEIST_REGULAR_DATA = @embedFile("../assets/fonts/Geist-Regular.ttf");
pub const GEIST_SEMIBOLD_DATA = @embedFile("../assets/fonts/Geist-SemiBold.ttf");

// The SemiBold faces are separate because GDI won't embolden a variable font's weights.
const BUNDLED_FONTS = [_]BundledFont{
    .{ .name = "Cascadia Code", .data = @embedFile("../assets/fonts/CascadiaCode-Regular.ttf") },
    .{ .name = "Cascadia Code SemiBold", .data = @embedFile("../assets/fonts/CascadiaCode-SemiBold.ttf") },
    .{ .name = "Cascadia Mono", .data = @embedFile("../assets/fonts/CascadiaMono-Regular.ttf") },
    .{ .name = UI_FACE, .data = GEIST_REGULAR_DATA },
    .{ .name = UI_SEMIBOLD_FACE, .data = GEIST_SEMIBOLD_DATA },
};

const BundledFont = struct { name: []const u8, data: []const u8 };

/// Saved in profiles by its tags' wire.jsonTag names.
pub const FontWeight = enum {
    regular,
    bold,
    italic,
    bold_italic,

    pub fn toWin32Weight(self: FontWeight) i32 {
        return switch (self) {
            .regular, .italic => win32.FW_NORMAL,
            .bold, .bold_italic => win32.FW_BOLD,
        };
    }

    pub fn isBold(self: FontWeight) bool {
        return self == .bold or self == .bold_italic;
    }

    pub fn isItalic(self: FontWeight) bool {
        return self == .italic or self == .bold_italic;
    }

    /// The same, in bold.
    pub fn bolded(self: FontWeight) FontWeight {
        return switch (self) {
            .regular, .bold => .bold,
            .italic, .bold_italic => .bold_italic,
        };
    }
};

/// Smoothed in greyscale like the dialog's text, as ClearType fringes light text on dark or see-through pixels.
/// `height_px`: the character height, leaving out internal leading, as a font setting's size means.
/// `weight`: a Win32 FW_ value.
pub fn create(name: [:0]const u8, height_px: i32, weight: i32, is_italic: bool) ?win32.HFONT {
    return win32.CreateFontA(
        -height_px,
        0,
        0,
        0,
        weight,
        if (is_italic) 1 else 0,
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

/// The bundled face a font setting is drawn in where fonts aren't looked up by name: `name`'s own, in SemiBold for a bold weight, else Geist.
pub fn bundledData(name: []const u8, weight: FontWeight) []const u8 {
    if (weight.isBold()) {
        if (findBundled(name, " SemiBold")) |font| return font.data;
    }
    if (findBundled(name, "")) |font| return font.data;
    return if (weight.isBold()) GEIST_SEMIBOLD_DATA else GEIST_REGULAR_DATA;
}

/// Registers the bundled fonts for this process only, since not every Windows install ships them; fonts are released when the process exits.
pub fn loadBundled() void {
    for (BUNDLED_FONTS) |font| {
        var face_count: win32.DWORD = 0;
        if (win32.AddFontMemResourceEx(font.data.ptr, @intCast(font.data.len), null, &face_count) == null) {
            slog.warn("Failed to load bundled font '{s}'", .{font.name});
        }
    }
}

/// `name`, case ignored, then `suffix` exactly.
fn findBundled(name: []const u8, suffix: []const u8) ?BundledFont {
    for (BUNDLED_FONTS) |font| {
        if (font.name.len != name.len + suffix.len) continue;
        if (std.ascii.eqlIgnoreCase(font.name[0..name.len], name) and std.mem.eql(u8, font.name[name.len..], suffix)) return font;
    }
    return null;
}

const testing = std.testing;

test "a bold weight draws a bundled font in its SemiBold face" {
    try testing.expectEqual(GEIST_SEMIBOLD_DATA.ptr, bundledData("geist", .bold).ptr);
    try testing.expectEqual(GEIST_REGULAR_DATA.ptr, bundledData("Geist", .italic).ptr);
}

test "a font that isn't bundled draws in Geist" {
    try testing.expectEqual(GEIST_REGULAR_DATA.ptr, bundledData("Arial", .regular).ptr);
    try testing.expectEqual(GEIST_SEMIBOLD_DATA.ptr, bundledData("Arial", .bold_italic).ptr);
}
