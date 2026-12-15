//! The bundled fonts, and the weight/style choice every font setting uses.
const std = @import("std");

/// The config dialog's face, which the parts drawn outside knots, like the region overlay, match.
pub const UI_FACE = "Geist";
/// The dialog's semibold face, e.g. on its primary buttons.
pub const UI_SEMIBOLD_FACE = "Geist SemiBold";
pub const GEIST_REGULAR_DATA = @embedFile("../assets/fonts/Geist-Regular.ttf");
pub const GEIST_SEMIBOLD_DATA = @embedFile("../assets/fonts/Geist-SemiBold.ttf");

// The SemiBold faces are separate because GDI won't embolden a variable font's weights.
pub const BUNDLED_FONTS = [_]BundledFont{
    .{ .name = "Cascadia Code", .data = @embedFile("../assets/fonts/CascadiaCode-Regular.ttf") },
    .{ .name = "Cascadia Code SemiBold", .data = @embedFile("../assets/fonts/CascadiaCode-SemiBold.ttf") },
    .{ .name = "Cascadia Mono", .data = @embedFile("../assets/fonts/CascadiaMono-Regular.ttf") },
    .{ .name = UI_FACE, .data = GEIST_REGULAR_DATA },
    .{ .name = UI_SEMIBOLD_FACE, .data = GEIST_SEMIBOLD_DATA },
};

pub const BundledFont = struct { name: []const u8, data: []const u8 };

/// Saved in profiles by its tags' wire.jsonTag names.
pub const FontWeight = enum {
    regular,
    bold,
    italic,
    bold_italic,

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

/// The bundled face a font setting is drawn in where fonts aren't looked up by name: `name`'s own, in SemiBold for a bold weight, else Geist.
pub fn bundledData(name: []const u8, weight: FontWeight) []const u8 {
    if (weight.isBold()) {
        if (findBundled(name, " SemiBold")) |font| return font.data;
    }
    if (findBundled(name, "")) |font| return font.data;
    return if (weight.isBold()) GEIST_SEMIBOLD_DATA else GEIST_REGULAR_DATA;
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
