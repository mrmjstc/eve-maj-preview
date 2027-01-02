//! The app's colours, sizes and fonts, shared by the panels, the map's default colours and the configuration window, whose dialog/knots/style.zig builds on them.
const std = @import("std");
const fonts = @import("platform/fonts.zig");
const types = @import("config/types.zig");

/// A button's or field's height.
pub const CONTROL_HEIGHT: i32 = 28;
/// A card's, control's or row's corners; one nested in a 2px inset takes 2 less.
pub const RADIUS: usize = 6;
/// A tag's or small mark's corners.
pub const SMALL_RADIUS: usize = 3;
/// A panel window's corners.
pub const WINDOW_RADIUS: usize = 8;
/// From a panel's sides to its rows' text, as the dialog's sections inset theirs.
pub const PADDING_X: i32 = 12;
/// The configuration window's and the Map Panel's title bar.
pub const TITLE_BAR_HEIGHT: i32 = 36;
/// A title bar's minimize, maximize and close, as wide as Windows' own.
pub const CAPTION_BUTTON_WIDTH: i32 = 46;
/// Fits a panel menu's Order label beside its buttons.
pub const MENU_WIDTH: i32 = 272;
/// Inside a menu's border, round its rows.
pub const MENU_PADDING: i32 = 6;
/// The body text's size.
pub const FONT_SIZE: i32 = 12;
/// A label's or hint's size.
pub const SMALL_FONT_SIZE: i32 = 11;
pub const FACE = fonts.UI_FACE;
pub const SEMIBOLD_FACE = fonts.UI_SEMIBOLD_FACE;

// The colours below are 0xAARRGGBB, not premultiplied.
/// The window's header bar.
pub const CHROME: u32 = 0xFF0B0C0D;
/// The title bar's search box, a step above CHROME and quieter than a setting's text box.
pub const FIND_BOX: u32 = 0xFF17181A;
/// Behind the cards.
pub const BACKGROUND: u32 = 0xFF111214;
/// Cards, menus and popovers.
pub const PANEL: u32 = 0xFF232428;
/// A control's fill.
pub const SURFACE: u32 = 0xFF2F3034;
/// A lit row on a card.
pub const ROW_HOVER: u32 = 0xFF2A2B2F;
pub const SURFACE_ALT: u32 = 0xFF35363A;
/// A hovered segment, and the dividers on the map's cards.
pub const BORDER: u32 = 0xFF46474B;
pub const CARD_BORDER: u32 = 0xFF3A3B3F;
/// Between rows on a card.
pub const DIVIDER: u32 = 0xFF303135;
/// A control's outline.
pub const BORDER_STRONG: u32 = 0xFF6B6E75;
pub const TEXT: u32 = 0xFFE8E6E1;
pub const TEXT_SECONDARY: u32 = 0xFFC4C0B6;
pub const MUTED: u32 = 0xFF96948F;
pub const HINT_TEXT: u32 = 0xFFBAB8B2;
/// A hint under each row's label, between HINT_TEXT and MUTED so a column of them doesn't compete with the labels.
pub const ROW_HINT_TEXT: u32 = 0xFFA09E98;
/// Translucent black behind the hints and labels drawn over the desktop.
pub const HINT_BACKGROUND: u32 = 0xC8000000;
pub const ERROR: u32 = 0xFFE05A4E;
/// A reading that's rising or holding steady.
pub const POSITIVE: u32 = 0xFF5CC271;
/// Actions that remove something, and a hovered close button.
pub const DESTRUCTIVE: u32 = 0xFFD3673F;
/// Data and warnings; yellower than the default accent's amber, so neither reads as a control.
pub const CAUTION: u32 = 0xFFE1C747;
/// Behind error text.
pub const ERROR_TINT: u32 = 0xFF2A1614;
pub const DESTRUCTIVE_FILL: u32 = 0xFFAD4527;
pub const DESTRUCTIVE_FILL_HOVER: u32 = 0xFFBB4F30;
/// How far towards white an accent goes for its hover shade.
pub const HOVER_LIGHTEN_PERCENT = 15;
/// The default accent, until a profile picks its own.
pub const ACCENT: u32 = 0xFFD9A441;
/// The default accent's hover shade.
pub const ACCENT_HOVER: u32 = 0xFFE8B75F;
pub const SUCCESS: u32 = 0xFF5EC98F;
pub const PURPLE: u32 = 0xFFA988D1;
pub const SKY: u32 = 0xFF7FB3D9;
pub const WHITE: u32 = 0xFFFFFFFF;
/// Text on a light fill.
pub const INK_DARK: u32 = 0xFF1A1408;
/// Text on a dark fill.
pub const INK_LIGHT: u32 = 0xFFF5F0E6;
/// How bright a fill can be, out of 1000, before dark text reads better on it than light text.
const MAX_LIGHT_INK_BRIGHTNESS = 550;

comptime {
    // The panels' default font must be the bundled face their headers use.
    std.debug.assert(std.mem.eql(u8, types.DEFAULT_FONT, FACE));
    std.debug.assert(types.DEFAULT_FONT_SIZE == FONT_SIZE);
}

pub fn inkFor(background: u32) u32 {
    const r = (background >> 16) & 0xFF;
    const g = (background >> 8) & 0xFF;
    const b = background & 0xFF;
    return if (299 * r + 587 * g + 114 * b > MAX_LIGHT_INK_BRIGHTNESS * 255) INK_DARK else INK_LIGHT;
}

const testing = std.testing;

test "inkFor picks dark ink on light backgrounds and light ink on dark ones" {
    try testing.expectEqual(INK_DARK, inkFor(0xFFFFFFFF));
    try testing.expectEqual(INK_DARK, inkFor(0xFFFFFF00));
    try testing.expectEqual(INK_LIGHT, inkFor(0xFF000000));
    try testing.expectEqual(INK_LIGHT, inkFor(0xFF0000FF));
}
