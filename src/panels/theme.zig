//! The panels' two looks, the app's own and one after EVE's windows: their colours, sizes, fonts and glyphs; no I/O.
const std = @import("std");
const eve_fonts = @import("../platform/eve_fonts.zig");
const fonts_mod = @import("../platform/fonts.zig");
const map_colors = @import("../config/map_colors.zig");
const types = @import("../config/types.zig");
const glyphs_mod = @import("glyphs.zig");
const palette = @import("../palette.zig");

const Glyph = glyphs_mod.Glyph;
const MapColors = map_colors.MapColors;
const PanelTheme = types.PanelTheme;

/// The map's title card, in both looks.
const HEADING_FONT_SIZE = 16;
/// The configuration window's brand name's size, which the map's title bar matches.
const TITLE_BAR_FONT_SIZE = 14;

const EVE_BACKGROUND: u32 = 0xFF0A0A0A;
/// Its windows' edges and dividers.
const EVE_LINE: u32 = 0xFF222222;
/// Behind what's lit or picked.
const EVE_LIT: u32 = 0xFF171717;
/// Round what's picked.
const EVE_OUTLINE: u32 = 0xFF4D4D4D;
const EVE_BRIGHT: u32 = 0xFFE7E7E7;
const EVE_SECONDARY: u32 = 0xFFBFBFBF;
const EVE_MUTED: u32 = 0xFF858585;
const EVE_ACCENT: u32 = 0xFFB8B8B8;
/// Behind a selected row.
const EVE_SELECTED: u32 = 0xFF282828;
/// Its menus are black, which leaves their lines and lit rows darker than its windows'.
const EVE_MENU_LINE: u32 = 0xFF191919;

pub const Theme = struct {
    fonts: Fonts,
    colors: Colors,
    header: Header,
    rows: Rows,
    chips: Chips,
    controls: Controls,
    segments: Segments,
    menus: Menus,
    /// What map colours still at their defaults become where `replaces_defaults` is set.
    map: MapColors,
    glyphs: Glyphs,
    /// A panel window's corners.
    window_radius: usize,
    /// A card's, control's or menu's corners.
    radius: usize,
    /// A tag's or small mark's corners.
    small_radius: usize,
    /// From a panel's sides to anything but its client rows.
    padding_x: i32,
    /// Ticks, sliders and lit buttons in place of the profile's accent; null keeps the profile's.
    accent: ?u32,
    /// Whether colour settings still at their defaults take the theme's colours.
    replaces_defaults: bool,

    pub fn accentOr(self: *const Theme, profile_accent: u32) u32 {
        return self.accent orelse profile_accent;
    }

    pub fn ink(self: *const Theme, wanted: Ink) u32 {
        return switch (wanted) {
            .text => self.colors.text,
            .muted => self.colors.muted,
            .shade => |argb| argb,
        };
    }

    /// A menu row's; `is_lit` while it's under the cursor.
    pub fn menuInk(self: *const Theme, wanted: Ink, is_lit: bool) u32 {
        return switch (wanted) {
            .text => if (is_lit) self.menus.lit_text else self.menus.text,
            .muted => self.menus.muted,
            .shade => |argb| argb,
        };
    }

    /// `configured`, with unlessDefault's rule for each colour.
    pub fn mapColors(self: *const Theme, configured: *const MapColors) MapColors {
        if (!self.replaces_defaults) return configured.*;
        const defaults: MapColors = .{};
        var shown = configured.*;
        inline for (@typeInfo(MapColors).@"struct".field_names) |name| {
            if (@field(shown, name) == @field(defaults, name)) @field(shown, name) = @field(self.map, name);
        }
        return shown;
    }

    /// `themed` in EVE's look for a setting nobody changed from `default`, as the defaults were picked for the app's own.
    pub fn unlessDefault(self: *const Theme, setting: u32, default: u32, themed: Ink) u32 {
        return if (self.replaces_defaults and setting == default) self.ink(themed) else setting;
    }
};

/// A text's colour, named where the theme isn't known yet.
pub const Ink = union(enum) {
    text,
    muted,
    /// 0xAARRGGBB, the same in every theme.
    shade: u32,
};

pub const Font = struct {
    face: []const u8,
    size: i32,
    weight: fonts_mod.Weight = .regular,
};

pub const Fonts = struct {
    /// Every panel's font setting is drawn in this face instead; null keeps the setting's.
    panel_face: ?[]const u8,
    /// Whether a list's names are drawn bolder than the text beside them.
    has_bold_names: bool,
    /// A panel's header.
    title: Font,
    /// A control's or card's text.
    body: Font,
    small: Font,
    /// A picked button's label.
    strong: Font,
    menu: Font,
    /// A menu's title, and its picked button's label.
    menu_strong: Font,
    /// A menu's headings.
    small_strong: Font,
    /// The map's title card.
    heading: Font,
    /// The map's own title bar.
    title_bar: Font,

    /// The face for a panel set to `configured`.
    pub fn face(self: *const Fonts, configured: []const u8) []const u8 {
        return self.panel_face orelse configured;
    }

    /// For the names in a list set to `configured`.
    pub fn nameWeight(self: *const Fonts, configured: fonts_mod.Weight) fonts_mod.Weight {
        return if (self.has_bold_names) configured.bolded() else configured;
    }
};

/// 0xAARRGGBB, not premultiplied.
pub const Colors = struct {
    /// A panel's header, and the map's title bar.
    chrome: u32,
    /// Behind a panel's rows.
    background: u32,
    /// Round a panel.
    border: u32,
    divider: u32,
    /// Behind the row under the cursor.
    row_hover: u32,
    title: u32,
    text: u32,
    /// Between text and muted.
    secondary: u32,
    muted: u32,
    /// The active client's name, without a name colour of its own.
    active_name: u32,
    /// Behind a tag that has no colour of its own.
    tag: u32,
    /// Behind a merged row's count.
    count_fill: u32,
    inactive_mark: u32,
    minimized_mark: u32,
    excluded_mark: u32,
    /// A list's scrollbar.
    scrollbar: u32,
    /// The scrollbar while it's under the cursor or dragged.
    lit_scrollbar: u32,
};

pub const Header = struct {
    height: i32,
    button_size: i32,
    padding_right: i32,
    /// Between two buttons' middles, in half pixels, as EVE's sit 21.5 px apart.
    button_half_pitch: i32,
    kind: Kind,
    glyph: u32,
    hovered_glyph: u32,
    /// Behind a hovered button; null for none.
    hovered_fill: ?u32,
    /// Under the title, over the divider; null for none.
    underline: ?u32,

    pub const Kind = enum {
        /// The collapse chevron before the title, and the pin among the buttons.
        chevron_first,
        /// EVE's order: the menu, the padlock, then collapse at the end.
        window_buttons,
    };
};

pub const Rows = struct {
    padding_x: i32,
    /// Between the Client List's header and its first row.
    header_gap: i32,
    /// Above the first alert or report, usually under the panel's filters.
    filter_gap: i32,
    /// Under a panel's last row.
    bottom_gap: i32,
    /// How far in from a row's sides its fill stops.
    fill_inset: i32,
    min_height: i32,
    /// Added to a line's height for a row's; negative where rows sit closer than their font's own spacing.
    text_padding: i32,
    /// The same, for a row with a stats line.
    stats_padding: i32,
    /// EVE's standings tag as the square indicator; null for a small square that grows as it lights up.
    tag: ?Tag,
    /// Between a row's indicator and its name.
    indicator_gap: i32,
    has_glow: bool,
    /// Round a row whose alert shows a border.
    alert_border_width: usize,
    /// Holds an alert's 12 px category glyph.
    tile_size: i32,
    has_tile_fill: bool,
    /// Between the category's glyph or tile and the text.
    tile_gap: i32,
    /// Between an alert's name and its message, wider where the name isn't bold.
    message_gap: i32,
    /// An intel report's distance.
    pill_height: i32,
    /// Above and below it together.
    pill_margin: i32,

    pub const Tag = struct { size: i32, radius: usize };
};

/// The Alert History's category filters.
pub const Chips = struct {
    radius: usize,
    /// Behind a category that shows.
    fill: u32,
    border: u32,
    /// Round a category that's filtered out.
    off_border: u32,
};

/// The map's cards, bars and buttons.
pub const Controls = struct {
    fill: u32,
    border: u32,
    divider: u32,
    /// The arrow in a card that opens.
    arrow: u32,
    /// Behind a title bar button under the cursor.
    caption_hover: u32,
    caption_held: u32,
    /// Round the search box.
    field_border: u32,
    /// Behind an icon button.
    button_fill: u32,
    button_border: u32,
    button_hover: u32,
    button_glyph: u32,
    /// Behind the hovered one of the zoom controls, which share a box.
    stack_hover: u32,
    /// Cut diagonally off the bottom right of an icon button and the map's title; 0 for none.
    corner_cut: i32,
};

/// The segmented control's.
pub const Segments = struct {
    /// Behind the picked button; null for the profile's accent.
    picked_fill: ?u32,
    /// Round it; null for none.
    picked_border: ?u32,
    picked_text: ?u32,
    hover: u32,
    text: u32,
};

pub const Menus = struct {
    fill: u32,
    border: u32,
    /// Behind the row under the cursor.
    lit: u32,
    rule: u32,
    text: u32,
    /// The row under the cursor's.
    lit_text: u32,
    /// A value's, heading's or arrow's.
    muted: u32,
    /// From a menu's edge to its rows, so a lit row nearly fills the width.
    padding: i32,
    row_height: i32,
    /// One of the suggestions under the map's search box.
    list_row_height: i32,
    /// How far in from its row's left and top a lit row's fill starts.
    lit_inset: i32,
    /// Between a right-click menu's groups, with their rule in it; 0 runs the rule along the last line of the row above.
    group_gap: i32,
    /// A ⋯ menu's rule, with the room round it.
    rule_row_height: i32,
    /// How far a ⋯ menu's rule stops short of its row's ends.
    rule_inset: i32,
    /// From a row's left edge to its check mark's column.
    check_left: i32,
    /// From a row's left edge to its text, past the check mark's column, so checked and unchecked rows line up.
    text_left: i32,
    /// From a row's left edge to its text where the row has no such column.
    bare_text_left: i32,
    /// From a row's right edge to its text or its arrow's point.
    right_inset: i32,
};

pub const Glyphs = struct {
    menu: Glyph,
    submenu: Glyph,
    collapsed: Glyph,
    expanded: Glyph,
    /// In a map card's or the map title's header, while what it heads is open.
    card_open: Glyph,
    card_closed: Glyph,
    /// In the header of a map card that closes.
    dismiss: Glyph,
    /// Only a `.window_buttons` header draws the padlocks.
    locked: Glyph,
    unlocked: Glyph,
    zoom_in: Glyph,
    zoom_out: Glyph,
    minimize: Glyph,
    close: Glyph,
};

/// The app's own look, after its configuration window.
const EVE_MAJ: Theme = .{
    .fonts = .{
        .panel_face = null,
        .has_bold_names = true,
        .title = .{ .face = palette.SEMIBOLD_FACE, .size = palette.FONT_SIZE },
        .body = .{ .face = palette.FACE, .size = palette.FONT_SIZE },
        .small = .{ .face = palette.FACE, .size = palette.SMALL_FONT_SIZE },
        .strong = .{ .face = palette.SEMIBOLD_FACE, .size = palette.FONT_SIZE },
        .menu = .{ .face = palette.FACE, .size = palette.FONT_SIZE },
        .menu_strong = .{ .face = palette.SEMIBOLD_FACE, .size = palette.FONT_SIZE },
        .small_strong = .{ .face = palette.SEMIBOLD_FACE, .size = palette.SMALL_FONT_SIZE },
        .heading = .{ .face = palette.SEMIBOLD_FACE, .size = HEADING_FONT_SIZE },
        .title_bar = .{ .face = palette.SEMIBOLD_FACE, .size = TITLE_BAR_FONT_SIZE },
    },
    .colors = .{
        .chrome = palette.CHROME,
        .background = palette.BACKGROUND,
        .border = palette.CARD_BORDER,
        .divider = palette.DIVIDER,
        .row_hover = palette.ROW_HOVER,
        .title = palette.TEXT,
        .text = palette.TEXT,
        .secondary = palette.TEXT_SECONDARY,
        .muted = palette.MUTED,
        .active_name = palette.WHITE,
        .tag = palette.PANEL,
        .count_fill = palette.SURFACE,
        .inactive_mark = palette.BORDER_STRONG,
        .minimized_mark = palette.BORDER,
        .excluded_mark = palette.SURFACE_ALT,
        .scrollbar = palette.BORDER_STRONG,
        .lit_scrollbar = palette.MUTED,
    },
    .header = .{
        .height = 34,
        .button_size = 24,
        .padding_right = 6,
        .button_half_pitch = 2 * 26,
        .kind = .chevron_first,
        .glyph = palette.MUTED,
        .hovered_glyph = palette.TEXT,
        .hovered_fill = palette.SURFACE,
        .underline = null,
    },
    .rows = .{
        .padding_x = palette.PADDING_X,
        .header_gap = 0,
        .filter_gap = 4,
        .bottom_gap = 4,
        .fill_inset = 0,
        .min_height = 26,
        // A 13 px font just fills the 26 px minimum row.
        .text_padding = 8,
        .stats_padding = 6,
        .tag = null,
        .indicator_gap = 8,
        .has_glow = true,
        .alert_border_width = 2,
        .tile_size = 18,
        .has_tile_fill = true,
        .tile_gap = 9,
        .message_gap = 6,
        .pill_height = 20,
        .pill_margin = 8,
    },
    .chips = .{
        .radius = 11,
        .fill = palette.PANEL,
        .border = palette.BORDER,
        .off_border = palette.DIVIDER,
    },
    .controls = .{
        .fill = palette.SURFACE,
        .border = palette.BORDER_STRONG,
        .divider = palette.BORDER,
        .arrow = palette.MUTED,
        .caption_hover = palette.SURFACE,
        .caption_held = palette.SURFACE_ALT,
        .field_border = palette.BORDER_STRONG,
        .button_fill = palette.SURFACE,
        .button_border = palette.BORDER_STRONG,
        .button_hover = palette.SURFACE_ALT,
        .button_glyph = palette.TEXT_SECONDARY,
        .stack_hover = palette.BORDER,
        .corner_cut = 0,
    },
    .segments = .{
        .picked_fill = null,
        .picked_border = null,
        .picked_text = null,
        // SURFACE_ALT sits too close to the bar to show.
        .hover = palette.BORDER,
        .text = palette.TEXT_SECONDARY,
    },
    .menus = .{
        .fill = palette.PANEL,
        .border = palette.BORDER_STRONG,
        .lit = palette.SURFACE,
        .rule = palette.BORDER,
        .text = palette.TEXT,
        .lit_text = palette.TEXT,
        .muted = palette.MUTED,
        .padding = palette.MENU_PADDING,
        .row_height = palette.CONTROL_HEIGHT,
        // A single suggestion's box is as tall as the search box over it.
        .list_row_height = palette.CONTROL_HEIGHT - 2 * palette.MENU_PADDING,
        .lit_inset = 0,
        .group_gap = 0,
        .rule_row_height = 9,
        .rule_inset = 6,
        .check_left = 8,
        .text_left = 32,
        .bare_text_left = 8,
        .right_inset = 10,
    },
    .map = .{},
    .glyphs = .{
        .menu = .more,
        .submenu = .chevron_right,
        .collapsed = .chevron_right,
        .expanded = .chevron_down,
        .card_open = .chevron_up,
        .card_closed = .chevron_down,
        .dismiss = .off,
        .locked = .eve_locked,
        .unlocked = .eve_unlocked,
        .zoom_in = .add,
        .zoom_out = .minus,
        .minimize = .window_minimize,
        .close = .window_close,
    },
    .window_radius = palette.WINDOW_RADIUS,
    .radius = palette.RADIUS,
    .small_radius = palette.SMALL_RADIUS,
    .padding_x = palette.PADDING_X,
    .accent = null,
    .replaces_defaults = false,
};

/// Measured from EVE's windows and menus at a 90% interface scale; what they have no match for, such as the zoom controls, borrows from what they do.
const EVE: Theme = .{
    .fonts = .{
        .panel_face = eve_fonts.FACE,
        .has_bold_names = false,
        .title = .{ .face = eve_fonts.FACE, .size = 12 },
        .body = .{ .face = eve_fonts.FACE, .size = 12 },
        .small = .{ .face = eve_fonts.FACE, .size = 10 },
        .strong = .{ .face = eve_fonts.FACE, .size = 12 },
        .menu = .{ .face = eve_fonts.FACE, .size = 11 },
        .menu_strong = .{ .face = eve_fonts.FACE, .size = 11 },
        .small_strong = .{ .face = eve_fonts.FACE, .size = 10, .weight = .bold },
        .heading = .{ .face = eve_fonts.CONDENSED_FACE, .size = HEADING_FONT_SIZE },
        .title_bar = .{ .face = eve_fonts.FACE, .size = 12 },
    },
    .colors = .{
        .chrome = EVE_BACKGROUND,
        .background = EVE_BACKGROUND,
        .border = EVE_LINE,
        .divider = EVE_LINE,
        .row_hover = EVE_LIT,
        .title = EVE_BRIGHT,
        .text = 0xFFC2C2C2,
        .secondary = EVE_SECONDARY,
        .muted = EVE_MUTED,
        .active_name = EVE_BRIGHT,
        .tag = EVE_LIT,
        .count_fill = EVE_LINE,
        .inactive_mark = EVE_OUTLINE,
        .minimized_mark = 0xFF333333,
        .excluded_mark = EVE_LINE,
        .scrollbar = EVE_OUTLINE,
        .lit_scrollbar = EVE_MUTED,
    },
    .header = .{
        .height = 30,
        .button_size = 22,
        .padding_right = 5,
        .button_half_pitch = 43,
        .kind = .window_buttons,
        .glyph = 0xFFC9C9C9,
        .hovered_glyph = 0xFFFFFFFF,
        .hovered_fill = null,
        .underline = EVE_ACCENT,
    },
    .rows = .{
        .padding_x = 12,
        .header_gap = 7,
        .filter_gap = 7,
        .bottom_gap = 8,
        .fill_inset = 8,
        .min_height = 0,
        .text_padding = -1,
        .stats_padding = 1,
        .tag = .{ .size = 11, .radius = 2 },
        .indicator_gap = 3,
        .has_glow = false,
        .alert_border_width = 1,
        .tile_size = 12,
        .has_tile_fill = false,
        .tile_gap = 4,
        .message_gap = 12,
        .pill_height = 13,
        .pill_margin = 2,
    },
    .chips = .{
        .radius = 0,
        .fill = EVE_LIT,
        .border = EVE_OUTLINE,
        .off_border = EVE_LINE,
    },
    .controls = .{
        .fill = EVE_BACKGROUND,
        .border = EVE_LINE,
        .divider = EVE_LINE,
        .arrow = 0xFFA6A6A6,
        .caption_hover = EVE_LIT,
        .caption_held = EVE_SELECTED,
        .field_border = 0xFF161616,
        .button_fill = EVE_LIT,
        .button_border = EVE_OUTLINE,
        .button_hover = EVE_SELECTED,
        .button_glyph = 0xFFC3C3C3,
        .stack_hover = EVE_SELECTED,
        .corner_cut = 8,
    },
    .segments = .{
        .picked_fill = EVE_LIT,
        .picked_border = EVE_OUTLINE,
        .picked_text = EVE_BRIGHT,
        .hover = EVE_LIT,
        .text = EVE_MUTED,
    },
    .menus = .{
        .fill = 0xFF000000,
        .border = EVE_MENU_LINE,
        .lit = 0xFF0F0F0F,
        .rule = EVE_MENU_LINE,
        .text = EVE_SECONDARY,
        .lit_text = EVE_BRIGHT,
        .muted = 0xFF808080,
        .padding = 7,
        .row_height = 18,
        .list_row_height = 18,
        .lit_inset = 1,
        .group_gap = 12,
        .rule_row_height = 12,
        .rule_inset = 0,
        .check_left = 3,
        .text_left = 25,
        .bare_text_left = 4,
        .right_inset = 8,
    },
    .map = .{
        .background_color = EVE_BACKGROUND,
        .grid_dot_color = 0xFF1C1C1C,
        .system_name_color = EVE_SECONDARY,
        .highlighted_name_color = EVE_BRIGHT,
        .region_name_color = 0xFF6B6B6B,
        .client_color = EVE_BRIGHT,
        .selected_system_color = 0xFF404040,
        .highlighted_gate_color = 0xFFD0D0D0,
        .local_gate_color = 0xFF5C5C5C,
        .region_divider_color = 0xFF262626,
        .quiet_color = 0xFF808080,
        .other_holder_color = EVE_MUTED,
        .out_of_range_color = EVE_LINE,
    },
    .glyphs = .{
        .menu = .eve_menu,
        .submenu = .eve_caret_right,
        .collapsed = .eve_expand,
        .expanded = .eve_collapse,
        .card_open = .eve_caret_up,
        .card_closed = .eve_caret_down,
        .dismiss = .eve_close,
        .locked = .eve_locked,
        .unlocked = .eve_unlocked,
        .zoom_in = .eve_expand,
        .zoom_out = .eve_collapse,
        .minimize = .eve_collapse,
        .close = .eve_close,
    },
    .window_radius = 0,
    .radius = 0,
    .small_radius = 0,
    .padding_x = 8,
    .accent = EVE_ACCENT,
    .replaces_defaults = true,
};

pub fn chosen(choice: PanelTheme) *const Theme {
    return switch (choice) {
        .eve_maj => &EVE_MAJ,
        .eve => &EVE,
    };
}

const testing = std.testing;

test "only EVE's theme draws panels in its own face, whatever font they're set to" {
    try testing.expectEqualStrings("Segoe UI", chosen(.eve_maj).fonts.face("Segoe UI"));
    try testing.expectEqualStrings(eve_fonts.FACE, chosen(.eve).fonts.face("Segoe UI"));
}

test "a list's names are bold in the app's look and as set in EVE's" {
    try testing.expectEqual(.bold, chosen(.eve_maj).fonts.nameWeight(.regular));
    try testing.expectEqual(.regular, chosen(.eve).fonts.nameWeight(.regular));
    try testing.expectEqual(.bold_italic, chosen(.eve).fonts.nameWeight(.bold_italic));
}

test "ink follows the theme, except a colour of its own" {
    const eve = chosen(.eve);
    try testing.expectEqual(eve.colors.muted, eve.ink(.muted));
    try testing.expectEqual(palette.ERROR, eve.ink(.{ .shade = palette.ERROR }));
}

test "only EVE's theme brightens a menu's lit row, and never a colour of its own" {
    const own = chosen(.eve_maj);
    try testing.expectEqual(own.menuInk(.text, false), own.menuInk(.text, true));
    const eve = chosen(.eve);
    try testing.expectEqual(eve.menus.lit_text, eve.menuInk(.text, true));
    try testing.expectEqual(eve.menus.muted, eve.menuInk(.muted, true));
    try testing.expectEqual(palette.ERROR, eve.menuInk(.{ .shade = palette.ERROR }, true));
}

test "EVE's theme replaces a default colour, but not one the player picked" {
    try testing.expectEqual(0xFF111111, chosen(.eve_maj).unlessDefault(0xFF111111, 0xFF111111, .muted));
    try testing.expectEqual(chosen(.eve).colors.muted, chosen(.eve).unlessDefault(0xFF111111, 0xFF111111, .muted));
    try testing.expectEqual(0xFF222222, chosen(.eve).unlessDefault(0xFF222222, 0xFF111111, .muted));
}

test "EVE's theme recolours the map's defaults and keeps the player's own colours" {
    const configured: MapColors = .{ .system_name_color = 0xFF123456 };
    const shown = chosen(.eve).mapColors(&configured);
    try testing.expectEqual(0xFF123456, shown.system_name_color);
    try testing.expectEqual(chosen(.eve).map.background_color, shown.background_color);
    try testing.expectEqual(configured.kill_color, shown.kill_color);
    try testing.expectEqual(configured, chosen(.eve_maj).mapColors(&configured));
}

test "only EVE's theme has an accent of its own" {
    try testing.expectEqual(palette.ACCENT, chosen(.eve_maj).accentOr(palette.ACCENT));
    try testing.expect(chosen(.eve).accentOr(palette.ACCENT) != palette.ACCENT);
}
