//! The bundled fonts, and the weight/style choice every font setting uses.
const std = @import("std");

/// The config dialog's face, which the parts drawn outside knots, like the region overlay, match.
pub const UI_FACE = "Geist";
/// The dialog's semibold face, e.g. on its primary buttons.
pub const UI_SEMIBOLD_FACE = "Geist SemiBold";
pub const GEIST_REGULAR_DATA = @embedFile("../assets/fonts/Geist-Regular.ttf");
pub const GEIST_SEMIBOLD_DATA = @embedFile("../assets/fonts/Geist-SemiBold.ttf");

/// A bold setting draws its family's SemiBold face where there is one.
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

/// A bundled face's bytes.
pub const BundledFace = struct {
    data: []const u8,
    /// A SemiBold face picked for a bold setting, which needs no faked bold.
    is_bold: bool,
};

/// `name`'s bundled face, in SemiBold for a bold weight where it has one; null if `name` isn't bundled.
pub fn bundledFace(name: []const u8, weight: FontWeight) ?BundledFace {
    if (weight.isBold()) {
        if (findBundled(name, " SemiBold")) |font| return .{ .data = font.data, .is_bold = true };
    }
    const font = findBundled(name, "") orelse return null;
    return .{ .data = font.data, .is_bold = false };
}

/// Geist, for a font setting no face can be found for.
pub fn fallbackFace(weight: FontWeight) BundledFace {
    return if (weight.isBold()) .{ .data = GEIST_SEMIBOLD_DATA, .is_bold = true } else .{ .data = GEIST_REGULAR_DATA, .is_bold = false };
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
    const bold = bundledFace("geist", .bold).?;
    try testing.expectEqual(GEIST_SEMIBOLD_DATA.ptr, bold.data.ptr);
    try testing.expect(bold.is_bold);
    try testing.expectEqual(GEIST_REGULAR_DATA.ptr, bundledFace("Geist", .italic).?.data.ptr);
}

test "a font that isn't bundled has no bundled face" {
    try testing.expectEqual(null, bundledFace("Arial", .regular));
}

test "the fallback is Geist, SemiBold for a bold weight" {
    try testing.expectEqual(GEIST_REGULAR_DATA.ptr, fallbackFace(.italic).data.ptr);
    try testing.expectEqual(GEIST_SEMIBOLD_DATA.ptr, fallbackFace(.bold_italic).data.ptr);
}
