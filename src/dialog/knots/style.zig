//! The configuration window's look: colours, sizes and every component's style.
const std = @import("std");
const ui = @import("ui");
const dialog_window = @import("../../platform/dialog_window.zig");
const fonts = @import("../../platform/fonts.zig");
const palette = @import("../../palette.zig");
const color_convert = @import("color_convert.zig");
const glyphs = @import("glyphs.zig");

const Color = ui.Color;
const Style = ui.Style;

// These and the theme come from palette, so the settings window and the panels can't drift apart.
/// The window's frame (sidebar, header, footer, title bar): the darkest layer.
pub const CHROME = color_convert.fromArgb(palette.CHROME);
/// The content area behind the cards.
pub const BACKGROUND = color_convert.fromArgb(palette.BACKGROUND);
/// Cards, modals and popovers: a step lighter than BACKGROUND, so they stand out by shade rather than outline.
pub const PANEL = color_convert.fromArgb(palette.PANEL);
pub const SURFACE = color_convert.fromArgb(palette.SURFACE);
/// A lit row: between PANEL and SURFACE, so the controls on it still stand out.
pub const ROW_HOVER = color_convert.fromArgb(palette.ROW_HOVER);
pub const SURFACE_ALT = color_convert.fromArgb(palette.SURFACE_ALT);
pub const BORDER = color_convert.fromArgb(palette.BORDER);
/// A card's outline: stronger than DIVIDER, so a card's edge outweighs the lines between its rows.
pub const CARD_BORDER = color_convert.fromArgb(palette.CARD_BORDER);
/// Between rows inside a section: quieter than BORDER.
pub const DIVIDER = color_convert.fromArgb(palette.DIVIDER);
pub const BORDER_STRONG = color_convert.fromArgb(palette.BORDER_STRONG);
pub const TEXT = color_convert.fromArgb(palette.TEXT);
pub const TEXT_SECONDARY = color_convert.fromArgb(palette.TEXT_SECONDARY);
pub const MUTED = color_convert.fromArgb(palette.MUTED);
/// Hints and intros: lighter than MUTED so small text stays readable, still a step under labels.
pub const HINT_TEXT = color_convert.fromArgb(palette.HINT_TEXT);
pub const ROW_HINT_TEXT = color_convert.fromArgb(palette.ROW_HINT_TEXT);
pub const DESTRUCTIVE = color_convert.fromArgb(palette.DESTRUCTIVE);
pub const DESTRUCTIVE_FILL = color_convert.fromArgb(palette.DESTRUCTIVE_FILL);
pub const DESTRUCTIVE_FILL_HOVER = color_convert.fromArgb(palette.DESTRUCTIVE_FILL_HOVER);
pub const WHITE = color_convert.fromArgb(palette.WHITE);
/// Text on the accent: dark on a light accent, light on a dark one.
pub const INK_DARK = color_convert.fromArgb(palette.INK_DARK);
pub const INK_LIGHT = color_convert.fromArgb(palette.INK_LIGHT);
pub const SUCCESS = color_convert.fromArgb(palette.SUCCESS);
pub const ERROR = color_convert.fromArgb(palette.ERROR);
/// Behind a hotkey whose combo conflicts.
pub const ERROR_TINT = color_convert.fromArgb(palette.ERROR_TINT);
/// Warnings, yellower than the default accent so they never read as a control.
pub const CAUTION = color_convert.fromArgb(palette.CAUTION);
pub const PURPLE = color_convert.fromArgb(palette.PURPLE);
pub const SKY = color_convert.fromArgb(palette.SKY);

pub const theme: ui.Theme = blk: {
    var result = ui.Theme.parse(.{
        .radius = RADIUS,
        // Smallest first: labels, body text (the default, `sm`), headings, then two larger steps.
        .font_size = .{ 11, 12, 14, 16, 20 },
        .scrollbar_thickness = SCROLLBAR_THICKNESS,
        .scrollbar_min_thumb = 24,
        .scrollbar_corner_radius = SCROLLBAR_THICKNESS / 2,
    });
    // form.applyAccent replaces primary, accented and on_primary with the profile's accent.
    result.primary = color_convert.fromArgb(palette.ACCENT);
    result.accented = color_convert.fromArgb(palette.ACCENT_HOVER);
    result.secondary = PURPLE;
    result.success = SUCCESS;
    result.info = SKY;
    result.warning = CAUTION;
    result.@"error" = ERROR;
    result.on_primary = INK_DARK;
    result.on_secondary = INK_DARK;
    result.on_success = INK_DARK;
    result.on_info = INK_DARK;
    result.on_warning = INK_DARK;
    result.on_error = WHITE;
    result.bg = BACKGROUND;
    result.elevated = PANEL;
    result.muted = SURFACE;
    result.inverted = BACKGROUND;
    result.text = TEXT;
    result.highlighted = TEXT;
    result.toned = BORDER_STRONG;
    result.dimmed = MUTED;
    result.scrollbar_track_color = BACKGROUND;
    result.scrollbar_thumb_color = BORDER;
    result.scrollbar_thumb_hover_color = BORDER_STRONG;
    break :blk result;
};

pub const FONT_REGULAR = "regular";
pub const FONT_SEMIBOLD = "semibold";
pub const FONT_REGULAR_DATA = fonts.GEIST_REGULAR_DATA;
pub const FONT_SEMIBOLD_DATA = fonts.GEIST_SEMIBOLD_DATA;

pub const CONTROL_HEIGHT = 28;
/// The theme's `.md` corner radius.
const RADIUS = 6;
/// A tag's, swatch's or small mark's corners.
const SMALL_RADIUS = 3;
/// The window's own corners, where it draws its frame.
pub const WINDOW_RADIUS = dialog_window.CORNER_RADIUS;
const ABOVE_MODAL = ui.Layer.fromIndex(ui.Layer.modal.z + 1);

// palette.zig restates these in the panels' own types, so they're checked rather than shared.
comptime {
    std.debug.assert(CONTROL_HEIGHT == palette.CONTROL_HEIGHT);
    std.debug.assert(RADIUS == palette.RADIUS);
    std.debug.assert(SMALL_RADIUS == palette.SMALL_RADIUS);
    std.debug.assert(WINDOW_RADIUS == palette.WINDOW_RADIUS);
    std.debug.assert(HEADER_HEIGHT == palette.TITLE_BAR_HEIGHT);
    std.debug.assert(CAPTION_BUTTON_WIDTH == palette.CAPTION_BUTTON_WIDTH);
}
comptime {
    // Else Save would look like a button that removes something, or a message that it worked.
    for (ACCENT_PRESETS) |accent| {
        for ([_]u32{ palette.DESTRUCTIVE, palette.ERROR, palette.SUCCESS, palette.CAUTION }) |status| std.debug.assert(accent != status);
    }
}
/// How far a section's text and controls sit in from its card's sides.
pub const SECTION_EDGE = 12;
/// Between sections: wider than a section's own gaps, so the space does the grouping.
const SECTION_GAP = 18;
/// Between two cards side by side, and a tab's notice and what's under it.
const CARD_GAP = 12;
/// Either side of a tab, its heading and the footer; the scrollbar draws inside the right one, so cards don't shift when a tab scrolls.
pub const PAGE_MARGIN = 24;
/// Above a tab's first heading, for a picker beside it to hang into.
const PAGE_TOP_MARGIN = 12;
/// Under a tab's last card.
pub const PAGE_BOTTOM_MARGIN = 16;
const CARD_BORDER_WIDTH = 1;
const SCROLLBAR_THICKNESS = 6;
/// Just clears the scrollbar, since a pane's rows already sit a row's inset in from its edge.
pub const ROW_SCROLLBAR_GUTTER = SCROLLBAR_THICKNESS + 2;
pub const LABEL_WIDTH = 190;

/// The card under a section's heading; its sides are a row's inset short of SECTION_EDGE, so a row's hover fill reaches past its text.
pub const section: Style = .{
    .width = .grow(),
    .direction = .column,
    .gap = 8,
    .padding = .xy(SECTION_EDGE - ROW_INSET, 8),
    .background = .{ .color = PANEL },
    .border_width = .all(CARD_BORDER_WIDTH),
    .border_color = .{ .color = CARD_BORDER },
    .radius = .md,
};

/// A section's heading and its card; widgets.openSection gives it the card's height.
pub const section_block: Style = .{ .width = .grow(), .direction = .column, .gap = 8 };
/// The heading and description over the card, flush with its edge.
pub const section_intro: Style = .{ .width = .grow(), .direction = .column, .gap = 2 };
/// A heading, then any All Profiles tag, then any picker at the right.
pub const section_title_row: Style = .{ .width = .grow(), .direction = .row, .@"align" = .center, .gap = 8 };
/// Around a heading's picker, at the heading's height; a row, since knots lets a child overhang only across its parent's direction.
pub const heading_picker_holder: Style = .{ .direction = .row, .@"align" = .center, .overflow = .visible };
/// Hanging only above the heading, whose card starts right under it.
pub const card_picker_holder: Style = heading_picker_holder.with(.{ .@"align" = .end });

/// The sidebar's width in English; form.zig widens it for a longer translation's labels.
pub const SIDEBAR_WIDTH = 208;
pub const SIDEBAR_MAX_WIDTH = 260;
/// knots can't size a rail to stretched children, so form.zig measures its labels instead.
pub const sidebar: Style = .{
    .width = .fixed(SIDEBAR_WIDTH),
    .height = .grow(),
    .direction = .column,
    .background = .{ .color = CHROME },
    .border_width = .edges(0, 1, 0, 0),
    .border_color = .{ .color = DIVIDER },
};
/// The tabs, scrolling above the sidebar's foot.
pub const sidebar_tabs: Style = .{
    .width = .grow(),
    .height = .grow(),
    .direction = .column,
    .gap = 2,
    .padding = .xy(SIDEBAR_INSET, 6),
    .overflow = .scroll_y,
};
const SIDEBAR_INSET = 8;
/// The settings mode control over the profile button.
pub const sidebar_foot: Style = .{
    .width = .grow(),
    .direction = .column,
    .gap = 8,
    .padding = .all(SIDEBAR_INSET),
    .border_width = .edges(1, 0, 0, 0),
    .border_color = .{ .color = DIVIDER },
};

/// A sidebar tab: holds the glyph and label; the active one is lit by its fill, accent glyph and brighter label.
pub const tab_item: Style = .{
    .width = .grow(),
    .height = .fixed(29),
    .justify = .start,
    .@"align" = .center,
    .gap = 9,
    .padding = .xy(8, 0),
    .background = .transparent,
    .foreground = .{ .color = TEXT_SECONDARY },
    .font = FONT_SEMIBOLD,
    .radius = .md,
    .hover = &.{ .background = .{ .color = SURFACE }, .foreground = .{ .color = TEXT }, .state_layer = 0 },
    .active = &.{ .state_layer = 0 },
};
pub const tab_item_active: Style = tab_item.with(.{
    .background = .{ .color = SURFACE_ALT },
    .foreground = .{ .color = TEXT },
    .hover = &.{ .state_layer = 0 },
});
/// The small heading over a group of tabs, lined up with their glyphs.
pub const tab_category: Style = .{ .width = .grow(), .padding = .init(10, 8, 4, 8) };
pub const tab_category_text: Style = .{ .font = FONT_SEMIBOLD, .font_size = .xs, .foreground = .{ .color = MUTED } };
/// A step above tab_category_text, so a tab reads ahead of the heading it's under; its glyph stays muted, so the name leads.
pub const tab_label: Style = .{ .width = .grow(), .font = FONT_SEMIBOLD, .foreground = .{ .color = TEXT_SECONDARY } };
pub const tab_label_lit: Style = tab_label.with(.{ .foreground = .{ .color = TEXT } });
pub const tab_glyph: Style = .{ .width = .fixed(glyphs.TAB_SIZE), .height = .fixed(glyphs.TAB_SIZE) };
/// Off after the name of a tab whose feature is switched off.
pub const tab_note: Style = .{ .font_size = .xs, .foreground = .{ .color = MUTED } };

/// The open tab's name and what it's for, over its settings and out of their scroll pane.
pub const page_head: Style = .{
    .width = .grow(),
    .height = .{ .kind = .fit, .min = 54 },
    .direction = .row,
    .@"align" = .center,
    .gap = 14,
    .padding = .init(PAGE_TOP_MARGIN, PAGE_MARGIN, 0, PAGE_MARGIN),
};
pub const page_head_text: Style = .{ .width = .grow(), .direction = .column, .gap = 1 };
/// The tab's name, and the switch of the feature it's about.
pub const page_title_row: Style = .{ .direction = .row, .@"align" = .center, .gap = 12 };
pub const page_title: Style = .{ .font = FONT_SEMIBOLD, .font_size = .xl, .foreground = .{ .color = TEXT } };
/// A control at the right of the tab's name, after its label.
pub const page_head_control: Style = .{ .direction = .row, .@"align" = .center, .gap = 10 };
pub const page_head_label: Style = .{ .foreground = .{ .color = TEXT_SECONDARY } };
pub const page_description: Style = .{ .width = .grow(), .wrap = true, .foreground = .{ .color = HINT_TEXT } };
/// The open tab's pages, at the right of its name.
pub const page_picker: Style = .{ .direction = .row, .@"align" = .center, .gap = 4 };
pub const page_link: Style = .{
    .height = .fixed(CONTROL_HEIGHT),
    .padding = .xy(11, 0),
    .background = .transparent,
    .foreground = .{ .color = TEXT_SECONDARY },
    .font = FONT_SEMIBOLD,
    .radius = .md,
    .hover = &.{ .background = .{ .color = PANEL }, .state_layer = 0 },
    .active = &.{ .state_layer = 0 },
};
/// Lit like the sidebar's open tab.
pub const page_link_open: Style = page_link.with(.{
    .background = .{ .color = SURFACE_ALT },
    .foreground = .{ .color = TEXT },
    .hover = &.{ .state_layer = 0 },
});

const page_scroll_pane: Style = .{
    .width = .grow(),
    .height = .grow(),
    .direction = .column,
    .padding = .xy(PAGE_MARGIN, 0),
    .overflow = .scroll_y,
};
/// A tab's notices, then its columns; the bottom padding is on the column, not the pane, so their heights can be compared directly.
pub const page_scroll: ScrollPane = .{
    .pane = &page_scroll_pane,
    .scrolling = &page_scroll_pane,
    .content = &.{ .width = .grow(), .direction = .column, .gap = CARD_GAP, .padding = .init(PAGE_TOP_MARGIN, 0, PAGE_BOTTOM_MARGIN, 0) },
};
/// page_scroll for a tab that isOneColumn, its sections kept as far apart as a detail pane's.
pub const one_column_scroll: ScrollPane = .{
    .pane = &page_scroll_pane,
    .scrolling = &page_scroll_pane,
    .content = &.{ .width = .grow(), .direction = .column, .gap = SECTION_GAP, .padding = .init(PAGE_TOP_MARGIN, 0, PAGE_BOTTOM_MARGIN, 0) },
};
/// The tab's content when the tab fills it itself; with no right margin, card_columns' detail pane can put its scrollbar where page_scroll's is.
pub const content_fill: Style = .{ .width = .grow(), .height = .grow(), .direction = .column, .gap = SECTION_GAP, .padding = .init(PAGE_TOP_MARGIN, 0, PAGE_BOTTOM_MARGIN, PAGE_MARGIN) };
/// The right margin of content_fill's other sections and notices; card_columns' detail pane keeps its own.
pub const fill_tab_inset: Style = .{ .width = .grow(), .direction = .column, .padding = .init(0, PAGE_MARGIN, 0, 0) };
/// card_columns' heading in content_fill, kept in like fill_tab_inset.
pub const section_intro_inset: Style = section_intro.with(.{ .padding = fill_tab_inset.padding });

/// Between widgets.openColumns' two columns.
pub const COLUMN_GAP = 20;
/// Under this, a row's label and hint are left too little room beside its controls, so the columns stack.
pub const MIN_COLUMN_WIDTH = 364;
/// MIN_COLUMN_WIDTH for the column beside widgets.openUnevenColumns' picture, whose rows have only switches.
pub const MIN_UNEVEN_COLUMN_WIDTH = 280;
/// MIN_COLUMN_WIDTH for widgets.openNarrowColumns, whose rows have short labels and controls.
pub const MIN_NARROW_COLUMN_WIDTH = 264;
pub const page_columns: Style = .{ .width = .grow(), .direction = .row, .@"align" = .start, .gap = COLUMN_GAP };
pub const page_columns_stacked: Style = page_columns.with(.{ .direction = .column, .gap = page_column.gap });
pub const page_column: Style = .{ .width = .grow(), .direction = .column, .gap = 16 };
/// A column the search left nothing in; it takes no room, so the other starts where it would.
pub const page_column_hidden: Style = .{ .position = .absolute, .offset = .{ 0, 0 }, .width = .fixed(0), .direction = .column };

/// widgets.openCard's card, whose rows touch: a row's hover fills it from one divider to the next.
pub const card: Style = section.with(.{ .gap = 0, .padding = .xy(SECTION_EDGE - ROW_INSET, 0) });
/// After a card's heading on its line, lowered to sit on the heading's baseline.
pub const card_hint_box: Style = .{ .width = .grow(), .padding = .init(2, 0, 0, 0) };
/// Laid over an aligned row in openCard's card; the divider above it is its own top border.
pub const card_row: Style = .{
    .height = .{ .kind = .fit, .min = 44 },
    .padding = .all(ROW_INSET),
    .border_color = .{ .color = DIVIDER },
};
/// Plain text in a card in place of rows, e.g. the credits, inset like a row's label.
pub const card_text_box: Style = .{ .width = .grow(), .direction = .column, .gap = 8, .padding = .xy(ROW_INSET, 10) };
pub const card_text: Style = .{ .width = .grow(), .wrap = true, .foreground = .{ .color = TEXT } };
/// A row's label over its hint.
pub const row_text: Style = .{ .direction = .column };
pub const row_hint: Style = hint.with(.{ .foreground = .{ .color = ROW_HINT_TEXT } });
/// row_hint as wide as its words, among other things on its line.
pub const row_hint_short: Style = .{ .font_size = .xs, .foreground = .{ .color = ROW_HINT_TEXT } };
pub const row_hint_warning: Style = hint.with(.{ .foreground = .{ .color = ERROR } });
/// Around a glyph before a row's label, set in from the row's hover fill and a little off the label.
pub const row_glyph_box: Style = .{ .padding = .xy(4, 0) };
pub const row_glyph: Style = .{ .width = .fixed(glyphs.ICON_SIZE), .height = .fixed(glyphs.ICON_SIZE) };

/// Fits a character's name and hotkey and the buttons under them in English; widgets widens it for longer names and translations.
pub const ROSTER_WIDTH = 240;
pub const ROSTER_MAX_WIDTH = 264;
/// A list's card beside the selected item's details.
pub const roster: Style = section.with(.{ .width = .fixed(ROSTER_WIDTH), .height = .grow(), .gap = 2, .padding = .all(7), .overflow = .hidden });
/// A roster's rows, scrolling above its footer.
pub const roster_rows: Style = .{ .width = .grow(), .height = .grow(), .direction = .column, .gap = 2, .overflow = .scroll_y };
pub const roster_rows_fit: Style = .{ .width = .grow(), .direction = .column, .gap = 2 };
/// The scrollbar draws over its pane, so the gutter keeps it off the rows' badges and markers.
pub const roster_scroll: ScrollPane = .{
    .pane = &roster_rows,
    .scrolling = &roster_rows.with(.{ .padding = .init(0, ROW_SCROLLBAR_GUTTER, 0, 0) }),
    .content = &roster_rows_fit,
};
/// Under a roster's rows: what the list is, where that needs saying, then its add buttons.
pub const roster_footer: Style = .{ .width = .grow(), .direction = .column, .gap = 8, .padding = .init(4, 0, 0, 0) };
/// Ruled off from a roster's rows, with settings all of them share.
pub const roster_shared: Style = .{
    .width = .grow(),
    .direction = .column,
    .padding = .init(ROW_INSET + 1, 0, 0, 0),
    .border_width = .edges(1, 0, 0, 0),
    .border_color = .{ .color = DIVIDER },
};
pub const roster_shared_label: Style = .{ .width = .grow(), .padding = .xy(ROW_INSET, 0) };
pub const roster_note: Style = .{ .width = .grow(), .padding = .xy(ROW_INSET, 0) };
pub const roster_buttons: Style = .{ .width = .grow(), .direction = .row, .@"align" = .center, .gap = 6 };

const ROSTER_ROW_HEIGHT = 32;
const ROSTER_ROW_PADDING_Y = 5;
/// A Button so the whole row is clickable; inset like the sidebar's tabs.
pub const roster_row: Style = .{
    .width = .grow(),
    .height = .{ .kind = .fit, .min = ROSTER_ROW_HEIGHT },
    .justify = .start,
    .gap = 9,
    .padding = .xy(8, ROSTER_ROW_PADDING_Y),
    .background = .transparent,
    .foreground = .{ .color = TEXT_SECONDARY },
    .radius = .md,
    .hover = &.{ .background = .{ .color = SURFACE }, .foreground = .{ .color = TEXT }, .state_layer = 0 },
    .active = &.{ .state_layer = 0 },
};
pub const roster_row_selected: Style = roster_row.with(.{
    .background = .{ .color = SURFACE_ALT },
    .foreground = .{ .color = TEXT },
    .hover = &.{ .state_layer = 0 },
});

/// A row's name over what's said of it, making the row as tall as a card's.
pub const roster_lines: Style = .{ .width = .grow(), .direction = .column, .padding = .xy(0, 2) };

/// Wraps: knots doesn't clip text, so a long name would otherwise run under the row's badge.
pub const roster_name: Style = .{ .width = .grow(), .wrap = true };
pub const roster_name_selected: Style = roster_name.with(.{ .font = FONT_SEMIBOLD });
/// A row's name while what it stands for is switched off.
pub const roster_name_off: Style = roster_name.with(.{ .foreground = .{ .color = MUTED } });
/// widgets.openEmptyBench: centred in the space a list and its details would fill, leaving the page's right margin.
pub const empty_bench: Style = .{ .width = .grow(), .height = .grow(), .direction = .column, .justify = .center, .@"align" = .center, .gap = 8, .padding = .init(0, PAGE_MARGIN, 0, 0) };
pub const empty_bench_actions: Style = .{ .direction = .row, .gap = 8, .padding = .init(8, 0, 0, 0) };

const OVERVIEW_STEP_SIZE = 26;
/// A Get Started step's number in a ring, or its check once it's done.
pub const overview_step: Style = .{
    .width = .fixed(OVERVIEW_STEP_SIZE),
    .height = .fixed(OVERVIEW_STEP_SIZE),
    .justify = .center,
    .@"align" = .center,
    .border_width = .all(1),
    .border_color = .{ .color = BORDER_STRONG },
    .radius = .{ .fixed = OVERVIEW_STEP_SIZE / 2 },
};
pub const overview_step_done: Style = overview_step.with(.{ .border_color = .{ .color = SUCCESS } });
/// Padded so a step stands taller than a setting.
pub const overview_step_text: Style = .{ .width = .grow(), .direction = .column, .padding = .xy(0, 8) };
pub const overview_step_title: Style = .{ .font = FONT_SEMIBOLD, .foreground = .{ .color = TEXT } };
pub const overview_step_number: Style = .{ .font = FONT_SEMIBOLD, .foreground = .{ .color = TEXT_SECONDARY } };
pub const overview_empty_text: Style = .{ .width = .grow(), .wrap = true, .foreground = .{ .color = MUTED } };
/// A group's name over its logged-in count, as wide in every row so the faces line up down the list.
pub const overview_group_names: Style = .{ .width = .fixed(OVERVIEW_GROUP_NAMES_WIDTH), .direction = .column, .padding = .xy(0, 7) };
pub const OVERVIEW_GROUP_NAMES_WIDTH = 132;
pub const overview_group_name: Style = .{ .font = FONT_SEMIBOLD, .foreground = .{ .color = TEXT } };
pub const overview_group_count: Style = .{ .font_size = .xs, .foreground = .{ .color = ROW_HINT_TEXT } };
pub const overview_faces: Style = .{ .width = .grow(), .direction = .row, .@"align" = .center, .gap = 4 };
pub const FACE_SIZE = 22;
/// What faces.show draws in lists.
pub const face_small: Face = faceSized(FACE_SIZE, 5);
/// At the top of the character's own details.
pub const face_large: Face = faceSized(58, RADIUS);
/// A cycle key's name before its caps.
pub const cycle_key: Style = .{ .direction = .row, .@"align" = .center, .gap = 2 };
/// A group's row less its two keys' caps: the row's insets and gaps, the group's name and the keys' own.
pub const OVERVIEW_GROUP_KEYS_MARGIN = OVERVIEW_GROUP_NAMES_WIDTH + 140;
/// Inside a card, around a screen preview.
pub const overview_screen: Style = .{ .width = .grow(), .direction = .column, .padding = .xy(2, 8) };

/// Setup's mark for a thumbnail being placed: a check, else an empty ring.
pub const SETUP_MARK_SIZE = 16;
pub const setup_mark_box: Style = .{ .width = .fixed(SETUP_MARK_SIZE), .height = .fixed(SETUP_MARK_SIZE), .justify = .center, .@"align" = .center };
pub const setup_mark_ring: Style = .{
    .width = .fixed(SETUP_MARK_SIZE - 2),
    .height = .fixed(SETUP_MARK_SIZE - 2),
    .radius = .{ .fixed = (SETUP_MARK_SIZE - 2) / 2 },
    .border_width = .all(1),
    .border_color = .{ .color = BORDER_STRONG },
};
pub const setup_mark_label: Style = .{ .font = FONT_SEMIBOLD, .foreground = .{ .color = TEXT } };

/// Around a roster row's key caps, which may overhang it, so a row with a hotkey is no taller than the rest.
pub const roster_keys: Style = .{ .height = .fixed(ROSTER_ROW_HEIGHT - 2 * ROSTER_ROW_PADDING_Y), .direction = .row, .@"align" = .center };
const ROSTER_GRIP_SIZE = glyphs.TAB_SIZE;
/// A dragged roster row's grip, as wide as its dots so they start where the other rosters' names do.
pub const ROSTER_GRIP_WIDTH = 6;
pub const roster_grip_box: Style = .{ .width = .fixed(ROSTER_GRIP_WIDTH), .height = .fixed(ROSTER_GRIP_SIZE) };
pub const roster_grip: Style = .{
    .position = .absolute,
    .offset = .{ -(ROSTER_GRIP_SIZE - ROSTER_GRIP_WIDTH) / 2, 0 },
    .width = .fixed(ROSTER_GRIP_SIZE),
    .height = .fixed(ROSTER_GRIP_SIZE),
};

/// widgets.dragHandle: no fill of its own, so it reads as part of its row.
pub const drag_handle: Style = .{
    .direction = .row,
    .@"align" = .center,
    .padding = .xy(2, 4),
    .background = .transparent,
    .radius = .sm,
    .hover = &.{ .background = .{ .color = SURFACE }, .state_layer = 0 },
    .active = &.{ .state_layer = 0 },
};
pub const DRAG_GRIP_SIZE = 12;
pub const drag_grip: Style = .{ .width = .fixed(DRAG_GRIP_SIZE), .height = .fixed(DRAG_GRIP_SIZE) };

/// Reaches content_fill's right edge; its padding is the tab's margin, which the scrollbar draws over as it does page_scroll's.
const detail_scroll_pane: Style = .{
    .width = .grow(),
    .height = .grow(),
    .direction = .column,
    .padding = .init(0, PAGE_MARGIN, 0, 0),
    .overflow = .scroll_y,
};

pub const text_input: Style = .{
    .width = .grow(),
    .height = .fixed(CONTROL_HEIGHT),
    .padding = .xy(8, 4),
    .background = .{ .color = SURFACE },
    .border_color = .{ .color = BORDER_STRONG },
    .radius = .md,
    .hover = &.{ .border_color = .accent },
    .focus = &.{ .border_color = .accent },
};

/// A text box's or dropdown's width in an aligned row, fixed so a growing label can't squeeze it.
const ALIGNED_CONTROL_WIDTH = 230;
pub const text_input_aligned: Style = text_input.with(.{ .width = .fixed(ALIGNED_CONTROL_WIDTH) });
/// A tooltip's trigger around a folder path's box, which takes the width its Browse button leaves.
pub const path_trigger: Style = .{ .width = .grow() };
/// A row label's tooltip, wider than knots' 260; on PANEL, as `.elevated` darkens inside a popover.
pub const row_tooltip: Style = .{
    .width = .{ .kind = .fit, .max = 360 },
    // Otherwise a disabled group's veil in a modal covers it.
    .layer = ABOVE_MODAL,
    .background = .{ .color = PANEL },
    .border_color = .{ .color = BORDER_STRONG },
    .foreground = .{ .color = TEXT },
};
/// Wider than knots' 260, so a full path rarely wraps.
pub const path_tooltip: Style = .{ .width = .{ .kind = .fit, .max = 480 } };

pub const heading: Style = .{ .font = FONT_SEMIBOLD, .font_size = .md, .foreground = .{ .color = TEXT } };

/// Set apart by the space above it; the row after it starts a new run with no divider.
pub const subheading_box: Style = .{ .width = .grow(), .padding = .init(16, ROW_INSET, 0, ROW_INSET) };
pub const subheading: Style = .{ .font = FONT_SEMIBOLD, .foreground = .{ .color = TEXT } };

/// No italics: Geist ships them as a separate face we don't embed.
pub const hint: Style = .{ .font_size = .xs, .foreground = .{ .color = HINT_TEXT }, .wrap = true, .width = .grow() };
/// Around a hint that goes with rows, so it starts where their labels do; knots ignores a Text's own padding.
pub const hint_box: Style = .{ .width = .grow(), .padding = .xy(ROW_INSET, 0) };
/// hint_box for a modal, whose rows aren't inset.
pub const modal_hint_box: Style = .{ .width = .grow() };
/// A hint that always shows, warning that a setting won't take effect.
pub const hint_warning: Style = hint.with(.{ .foreground = .{ .color = CAUTION } });

/// A warning in CAUTION, whatever the accent: widgets.boxedText's outline, around notice_text.
pub const notice: Style = .{
    .width = .grow(),
    .padding = .xy(10, 6),
    .border_width = .all(1),
    .border_color = .{ .color = CAUTION },
    .radius = .md,
};
pub const notice_text: Style = .{ .width = .grow(), .wrap = true, .foreground = .{ .color = CAUTION } };
pub const note: Style = notice.with(.{ .padding = .all(11), .border_color = .{ .color = BORDER_STRONG } });
pub const note_text: Style = notice_text.with(.{ .foreground = .{ .color = TEXT_SECONDARY } });
/// Padded less round its button, which its own height keeps clear of the outline.
pub const notice_with_button: Style = notice.with(.{ .direction = .row, .@"align" = .center, .gap = 10, .padding = .init(5, 5, 5, 12) });
pub const notice_button: Style = plain_button.with(.{
    .height = .fixed(26),
    .background = .transparent,
    .border_color = .{ .color = CAUTION },
    .foreground = .{ .color = CAUTION },
    .hover = &.{ .background = .{ .color = SURFACE_ALT }, .border_color = .{ .color = CAUTION }, .state_layer = 0 },
});

/// Flush with the section's heading, unlike hint_box.
pub const section_hint_box: Style = .{ .width = .grow() };

pub const label: Style = .{ .width = .fixed(LABEL_WIDTH), .wrap = true, .foreground = .{ .color = TEXT } };
/// Grows to push the row's controls to its right edge.
pub const label_aligned: Style = label.with(.{ .width = .grow() });
/// widgets.separator's rule, coloured like the dividers between aligned rows.
pub const separator: Style = .{ .width = .grow(), .height = .fixed(1), .background = .{ .color = DIVIDER } };
/// Takes a row's spare width, pushing what follows it to the right edge.
pub const spacer: Style = .{ .width = .grow() };
/// As tall as a control, so a checkbox row spaces like one with a box in it.
pub const aligned_row: Style = .{
    .width = .grow(),
    .height = .{ .kind = .fit, .min = CONTROL_HEIGHT },
    .direction = .row,
    .@"align" = .center,
    .gap = 8,
};
/// widgets.openWrappingBinding's row once its controls don't fit beside the label: they go under it, at the right edge.
pub const aligned_row_wrapped: Style = aligned_row.with(.{ .direction = .column, .@"align" = .end, .gap = 4 });
/// widgets.openStackedBinding's row: its controls are under the label, across the whole row.
pub const stacked_row: Style = aligned_row.with(.{ .direction = .column, .@"align" = .stretch, .gap = 6 });
pub const stacked_controls: Style = .{ .width = .grow(), .direction = .row, .@"align" = .center, .gap = 8 };
/// Fits its content, so it measures the same beside the label or under it.
pub const row_controls: Style = .{ .width = .fit(), .direction = .row, .@"align" = .center, .gap = 8 };
/// Padding matches the section's gap, so the divider sits midway between rows.
pub const row_divider: Style = .{
    .width = .grow(),
    .padding = .init(ROW_DIVIDER_SPACE, 0, 0, 0),
    .border_width = .edges(1, 0, 0, 0),
    .border_color = .{ .color = DIVIDER },
};
/// A detail pane's row: label column, then controls straight after.
pub const binding_row: Style = .{ .width = .grow(), .direction = .row, .@"align" = .center, .gap = 8 };
/// A row's sides inside its hover highlight, so the label doesn't touch the highlight's edge.
pub const ROW_INSET = 6;
const ROW_DIVIDER_SPACE = 8;

/// widgets.toggleSwitch's track, the same on or off: only its knob takes the accent, so a column of on switches stays quiet.
pub const switch_track: Style = .{
    .width = .fixed(SWITCH_WIDTH),
    .height = .fixed(SWITCH_HEIGHT),
    .padding = .all(SWITCH_INSET),
    .justify = .start,
    .background = .{ .color = SURFACE },
    .border_width = .all(1),
    .border_color = .{ .color = BORDER_STRONG },
    .radius = .{ .fixed = SWITCH_HEIGHT / 2 },
    .hover = &.{ .border_color = .accent, .state_layer = 0 },
    .active = &.{ .state_layer = 0 },
    .transition = .{ .duration_ms = SWITCH_ANIMATION_MS },
};
pub const switch_knob_off: Style = .{
    .width = .fixed(SWITCH_KNOB),
    .height = .fixed(SWITCH_KNOB),
    .background = .{ .color = MUTED },
    .radius = .{ .fixed = SWITCH_KNOB / 2 },
    .transition = .{ .duration_ms = SWITCH_ANIMATION_MS },
};
pub const switch_knob_on: Style = switch_knob_off.with(.{ .background = .accent });
pub const SWITCH_ANIMATION_MS = 200;
pub const SWITCH_TRAVEL = SWITCH_WIDTH - 2 * SWITCH_INSET - SWITCH_KNOB;
pub const SWITCH_WIDTH = 30;
const SWITCH_HEIGHT = 16;
const SWITCH_INSET = 2;
const SWITCH_KNOB = SWITCH_HEIGHT - 2 * SWITCH_INSET;

pub const slider_box: Style = .{ .width = .grow(), .padding = .xy(8, 0) };
/// Fixed, so it doesn't share the row's spare width with a growing label.
pub const slider_box_aligned: Style = .{ .width = .fixed(160), .padding = .xy(8, 0) };
/// Beside a % box and its reset button, in a column of cards.
pub const slider_box_short: Style = slider_box_aligned.with(.{ .width = .fixed(126) });
/// In an inspector's narrower rows.
pub const slider_box_inspector: Style = slider_box_aligned.with(.{ .width = .fixed(86) });
/// Takes the room the rest of its row leaves.
pub const slider_box_filling: Style = slider_box_aligned.with(.{ .width = .grow() });

const SEGMENTED_PADDING = 2;
pub const segmented: Style = .{
    .direction = .row,
    .gap = 2,
    .padding = .all(SEGMENTED_PADDING),
    .background = .{ .color = SURFACE },
    .border_width = .all(1),
    .border_color = .{ .color = BORDER_STRONG },
    .radius = .md,
};
pub const segment: Style = .{
    // Inside segmented's padding, so the whole control is as tall as an input.
    .height = .fixed(CONTROL_HEIGHT - 2 * SEGMENTED_PADDING),
    .padding = .xy(10, 0),
    .background = .transparent,
    // The control's radius less its padding, so the corners nest.
    .radius = .{ .fixed = RADIUS - SEGMENTED_PADDING },
    // BORDER rather than SURFACE_ALT, which sits too close to the control's SURFACE to show.
    .hover = &.{ .background = .{ .color = BORDER }, .state_layer = 0 },
    .active = &.{ .state_layer = 0 },
};
pub const segment_selected: Style = segment.with(.{
    .background = .accent,
    .hover = &.{ .state_layer = 0 },
});
/// Set on the label itself: knots' button label otherwise takes the theme's on-accent ink, which the accent can wash out.
pub const segment_label: Style = .{
    .foreground = .{ .color = TEXT_SECONDARY },
    .hover = &.{ .foreground = .{ .color = TEXT } },
};
pub const segment_label_selected: Style = .{ .font = FONT_SEMIBOLD, .foreground = .{ .color = INK_DARK } };
pub const segmented_filling: Style = segmented.with(.{ .width = .grow() });
/// Padded less than segment, since a narrow column is where these go.
pub const segment_filling: Style = segment.with(.{ .width = .grow(), .padding = .xy(4, 0) });
pub const segment_filling_selected: Style = segment_selected.with(.{ .width = .grow(), .padding = segment_filling.padding });

/// Shared by number boxes with and without a unit inside, so their left edges line up; a unit box widens past it for a long unit.
pub const NUMBER_WIDTH = 64;
/// A unit box's usual room for its number and the box's own edges; bind.numberRoom narrows it for a small whole number.
pub const UNIT_FIELD_NUMBER_ROOM = 48;
/// The box's border and padding around its number, with a little room for the caret.
pub const UNIT_FIELD_EDGES = 24;
pub const number_input: Style = text_input.with(.{ .width = .fixed(NUMBER_WIDTH) });
/// A number box with its unit inside, e.g. "85 %": this field draws the box, around unit_field_input and the unit.
pub const unit_field: Style = .{
    .width = .fixed(NUMBER_WIDTH),
    .height = .fixed(CONTROL_HEIGHT),
    .direction = .row,
    .@"align" = .center,
    .padding = .init(0, 8, 0, 0),
    .background = .{ .color = SURFACE },
    .border_width = .all(1),
    .border_color = .{ .color = BORDER_STRONG },
    .radius = .md,
};
pub const unit_field_focused: Style = unit_field.with(.{ .border_color = .accent });
pub const unit_field_input: Style = number_input.with(.{
    .width = .grow(),
    .padding = .init(4, 2, 4, 8),
    .background = .transparent,
    .border_width = .zero,
});

/// No fill: the track is one colour either side of the thumb.
pub const slider_track: Style = .{ .height = .fixed(6), .background = .{ .color = BORDER }, .radius = .md };
pub const slider_fill: Style = .{ .background = .{ .color = BORDER } };
/// knots grows the knob and draws a halo around it on hover and drag, both scaled from this width, so it's kept small.
pub const slider_thumb: Style = .{ .width = .fixed(12), .background = .accent };

pub const select: Style = .{
    .width = .fixed(ALIGNED_CONTROL_WIDTH),
    .height = .fixed(CONTROL_HEIGHT),
    .padding = .xy(8, 4),
    .font_size = .sm,
    .background = .{ .color = SURFACE },
    .border_color = .{ .color = BORDER_STRONG },
    .radius = .md,
    .hover = &.{ .border_color = .accent },
};

pub const checkbox: Style = .{ .gap = 6 };
/// On the label, not the checkbox: a custom foreground there restarts the box's transition every frame, so knots never stops redrawing.
pub const checkbox_label: Style = .{ .foreground = .{ .color = TEXT } };
pub const checkbox_box: Style = .{
    .width = .fixed(14),
    .height = .fixed(14),
    .background = .transparent,
    .border_color = .{ .color = BORDER_STRONG },
    .radius = .{ .fixed = SMALL_RADIUS },
};

pub const color_picker: Style = .{
    .width = .fit(),
    .padding = .xy(4, 3),
    .background = .{ .color = SURFACE },
    .border_color = .{ .color = BORDER_STRONG },
    .radius = .md,
    .hover = &.{ .border_color = .accent },
};
pub const color_swatch: Style = .{ .width = .fixed(20), .height = .fixed(20) };
/// color_picker_swatch's colour, filling it inside its 1px border, with the corners nested in its own.
pub const color_swatch_fill: Style = .{ .width = .fixed(CONTROL_HEIGHT - 2), .height = .fixed(CONTROL_HEIGHT - 2), .radius = .{ .fixed = RADIUS - 1 } };
/// widgets.optionalColorCell, two to a color_cells row.
pub const color_cell: Style = .{ .width = .grow(), .height = .fixed(38), .direction = .row, .@"align" = .center, .gap = 4 };
pub const color_cell_label: Style = .{ .width = .grow(), .wrap = true, .foreground = .{ .color = TEXT } };
/// Equal halves, whatever their labels' lengths.
pub const color_cells: Style = .{ .width = .grow(), .direction = .row, .gap = 22 };
/// Rows of color_cells in a card, divided from the settings above them.
pub const color_grid: Style = .{ .width = .grow(), .direction = .column, .padding = .xy(ROW_INSET, 3), .border_width = .edges(1, 0, 0, 0), .border_color = .{ .color = DIVIDER } };
/// A picker drawn as just its swatch, centred, without the hex its popup still shows.
pub const color_picker_swatch: Style = color_picker.with(.{
    .width = .fixed(CONTROL_HEIGHT),
    .height = .fixed(CONTROL_HEIGHT),
    .padding = .all(0),
    .justify = .center,
});
/// Several colours under one label, each with its caption.
pub const swatch_lines: Style = .{ .width = .grow(), .direction = .column, .gap = 8 };
pub const swatch_line: Style = .{ .direction = .row, .gap = 20 };
/// A swatch over its caption.
pub const swatch_cell: Style = .{ .direction = .column, .@"align" = .center, .gap = 3 };
/// So a picker inside a prompt opens over it rather than under it.
pub const color_popup: Style = .{ .layer = ABOVE_MODAL };
/// So a dropdown inside a prompt opens over it rather than under it.
pub const select_popup: Style = .{ .layer = ABOVE_MODAL };

pub const footer: Style = .{
    .width = .grow(),
    .direction = .row,
    .@"align" = .center,
    .gap = 8,
    .height = .fixed(46),
    .padding = .xy(PAGE_MARGIN, 0),
    .background = .{ .color = CHROME },
    .border_width = .edges(1, 0, 0, 0),
    .border_color = .{ .color = DIVIDER },
};

/// Half the bundled bitmap's size, so it stays sharp at 200% scaling.
pub const logo: Style = .{ .width = .fixed(96), .height = .fixed(96) };
/// The logo beside the app's name, over the About card's rows.
pub const about_brand: Style = .{ .width = .grow(), .direction = .row, .@"align" = .center, .gap = 20, .padding = .xy(12, 16) };
pub const about_brand_text: Style = .{ .width = .grow(), .direction = .column, .gap = 4 };
pub const about_name: Style = .{ .font = FONT_SEMIBOLD, .font_size = .xl, .foreground = .{ .color = TEXT } };
pub const about_description: Style = .{ .width = .grow(), .wrap = true, .foreground = .{ .color = HINT_TEXT } };

pub const hint_plain: Style = .{ .font_size = .xs, .foreground = .{ .color = MUTED } };

pub const link: Style = .{
    .padding = .all(0),
    .background = .transparent,
    .foreground = .accent,
    .font_size = .xs,
    .radius = .none,
    .hover = &.{ .foreground = .highlighted, .state_layer = 0 },
    .active = &.{ .state_layer = 0 },
};

pub const thanks_row: Style = .{ .width = .grow(), .direction = .row, .gap = 12 };
/// One of three equal columns.
pub const thanks_name: Style = .{ .width = .grow(), .foreground = .{ .color = HINT_TEXT } };

/// Prompts and popups keep clear of it, since it draws over them.
pub const HEADER_HEIGHT = 36;
/// The window's title bar: the brand, then the window's buttons flush with its top and right edges.
pub const header: Style = .{
    .width = .grow(),
    .height = .fixed(HEADER_HEIGHT),
    .direction = .row,
    .@"align" = .center,
    .gap = 8,
    .padding = .init(0, 0, 0, 12),
    // Over a prompt's backdrop, so the window can still be moved and closed like with Windows' own title bar.
    .layer = .chrome,
    .background = .{ .color = CHROME },
    .border_width = .edges(0, 0, 1, 0),
    .border_color = .{ .color = DIVIDER },
};
const CAPTION_BUTTON_WIDTH = 46;
/// Minimize and maximize, as wide as Windows' own.
pub const caption_button: Style = .{
    .width = .fixed(CAPTION_BUTTON_WIDTH),
    .height = .grow(),
    .padding = .all(0),
    .background = .transparent,
    .radius = .none,
    .hover = &.{ .background = .{ .color = SURFACE }, .state_layer = 0 },
    .active = &.{ .background = .{ .color = SURFACE_ALT }, .state_layer = 0 },
};
pub const caption_close_button: Style = caption_button.with(.{
    .hover = &.{ .background = .{ .color = DESTRUCTIVE }, .state_layer = 0 },
    .active = &.{ .background = .{ .color = DESTRUCTIVE }, .state_layer = 0.2 },
});
pub const caption_glyph: Style = .{ .width = .fixed(glyphs.ICON_SIZE), .height = .fixed(glyphs.ICON_SIZE) };

pub const app_mark: Style = .{ .width = .fixed(18), .height = .fixed(18) };
pub const brand: Style = .{ .direction = .row, .@"align" = .center, .gap = 8 };
pub const brand_name: Style = .{ .font = FONT_SEMIBOLD, .font_size = .md, .foreground = .{ .color = TEXT } };

/// Opens the profile menu; as tall as the footer's buttons beside it.
pub const profile_button: Style = .{
    .width = .grow(),
    .height = .fixed(CONTROL_HEIGHT),
    .justify = .start,
    .gap = 8,
    .padding = .xy(8, 0),
    .background = .{ .color = SURFACE },
    .border_width = .all(1),
    .border_color = .{ .color = BORDER_STRONG },
    .radius = .md,
    // Clips a name too long for the sidebar at the button's edge, rather than letting it spill over the content.
    .overflow = .hidden,
    .hover = &.{ .border_color = .accent, .state_layer = 0 },
    .active = &.{ .state_layer = 0 },
};
pub const profile_button_open: Style = profile_button.with(.{ .border_color = .accent });
pub const profile_name: Style = .{ .width = .grow(), .foreground = .{ .color = TEXT } };
/// knots' select sizes its chevron to 10px at the dialog's text size.
pub const SELECT_CHEVRON_SIZE = 10;
pub const select_chevron: Style = .{ .width = .fixed(SELECT_CHEVRON_SIZE), .height = .fixed(SELECT_CHEVRON_SIZE) };
const PROFILE_SWATCH_SIZE = 12;
/// A profile's accent colour beside its name; the caller sets its colour.
pub const profile_swatch: Style = .{ .width = .fixed(PROFILE_SWATCH_SIZE), .height = .fixed(PROFILE_SWATCH_SIZE), .radius = .{ .fixed = SMALL_RADIUS } };

pub const MENU_BORDER = 1;
/// widgets.openMenu's panel, which it gives the width its caller measured.
pub const menu: Style = .{
    .padding = .all(6),
    .background = .{ .color = PANEL },
    .border_width = .all(MENU_BORDER),
    .border_color = .{ .color = BORDER_STRONG },
    .radius = .md,
};
/// The small heading over a menu's entries, lined up with their glyphs.
pub const menu_caption: Style = .{ .width = .grow(), .padding = .init(6, 8, 4, 8) };
/// A menu entry: a Button, so the whole row is clickable; as tall as the panels' menu rows.
pub const menu_item: Style = .{
    .width = .grow(),
    .justify = .start,
    .height = .fixed(CONTROL_HEIGHT),
    .@"align" = .center,
    .gap = 8,
    .padding = .xy(8, 0),
    .background = .transparent,
    .radius = .md,
    .hover = &.{ .background = .{ .color = SURFACE }, .state_layer = 0 },
    .active = &.{ .state_layer = 0 },
};
/// The running profile, lit like a roster's selected row.
pub const menu_item_current: Style = menu_item.with(.{ .background = .{ .color = SURFACE_ALT }, .hover = &.{ .state_layer = 0 } });
pub const menu_item_disabled: Style = menu_item.with(.{ .hover = &.{ .state_layer = 0 } });
/// Around a disabled menu entry, so the tooltip saying why spans the whole entry.
pub const menu_item_tip: Style = .{ .width = .grow() };
pub const menu_label: Style = .{ .width = .grow(), .foreground = .{ .color = TEXT_SECONDARY } };
pub const menu_label_lit: Style = menu_label.with(.{ .foreground = .{ .color = TEXT } });
pub const menu_label_current: Style = menu_label_lit.with(.{ .font = FONT_SEMIBOLD });
pub const menu_label_danger: Style = menu_label.with(.{ .foreground = .{ .color = DESTRUCTIVE } });
pub const menu_label_disabled: Style = menu_label.with(.{ .foreground = .{ .color = BORDER_STRONG } });
/// Around a separator between a menu's groups of entries.
pub const menu_divider: Style = .{ .width = .grow(), .padding = .xy(2, 4) };
pub const menu_glyph: Style = .{ .width = .fixed(glyphs.ICON_SIZE), .height = .fixed(glyphs.ICON_SIZE) };
/// Around a profile's swatch, so its name lines up with the labels of the entries with glyphs.
pub const menu_swatch_box: Style = menu_glyph.with(.{ .justify = .center, .@"align" = .center });

/// Under a field whose value can't be used, saying why.
pub const field_error: Style = hint.with(.{ .foreground = .{ .color = ERROR } });
/// The accents offered beside the rainbow picker when naming a profile; the first is Config's default.
pub const ACCENT_PRESETS = [_]u32{ palette.ACCENT, 0xFF5EC9C9, 0xFF7FB3D9, 0xFFA988D1, 0xFFA3C95E, 0xFFE88C62, 0xFFD97AA0 };
pub const accent_choices: Style = .{ .direction = .row, .@"align" = .center, .gap = 6 };
const ACCENT_RING_SIZE = 24;
const ACCENT_SWATCH_SIZE = 16;
/// Centres each accent choice so the rings line up; lit in the accent while chosen.
pub const accent_ring: Style = .{
    .width = .fixed(ACCENT_RING_SIZE),
    .height = .fixed(ACCENT_RING_SIZE),
    .justify = .center,
    .@"align" = .center,
    .border_width = .all(1),
    .border_color = .transparent,
    .radius = .md,
};
pub const accent_ring_chosen: Style = accent_ring.with(.{ .border_color = .accent });
/// A preset accent inside its ring; the caller sets its colour.
pub const accent_preset: Style = .{
    .width = .fixed(ACCENT_SWATCH_SIZE),
    .height = .fixed(ACCENT_SWATCH_SIZE),
    .padding = .all(0),
    .radius = .{ .fixed = SMALL_RADIUS },
    .hover = &.{ .state_layer = 0 },
    .active = &.{ .state_layer = 0 },
};
/// The picker for any other accent, drawn the size of a preset; it shows a rainbow rather than the colour.
pub const accent_custom: Style = color_picker.with(.{
    .width = .fixed(ACCENT_SWATCH_SIZE),
    .height = .fixed(ACCENT_SWATCH_SIZE),
    .padding = .all(0),
    .justify = .center,
    .border_width = .all(0),
    .radius = .{ .fixed = SMALL_RADIUS },
});
pub const accent_custom_fill: Style = .{
    .width = .fixed(ACCENT_SWATCH_SIZE),
    .height = .fixed(ACCENT_SWATCH_SIZE),
    .radius = .{ .fixed = SMALL_RADIUS },
};

/// A square plain button holding a drawn icon.
pub const icon_button: Style = plain_button.with(.{ .width = .fixed(CONTROL_HEIGHT), .padding = .all(0), .justify = .center });
/// icon_button without its box, until its row lights it.
pub const icon_button_quiet: Style = icon_button.with(.{ .background = .transparent, .border_color = .transparent });
/// icon_button for what removes something, reddening under the pointer.
pub const icon_button_danger: Style = icon_button.with(.{ .hover = danger_button.hover });
pub const icon_button_disabled: Style = disabled_button.with(.{ .width = .fixed(CONTROL_HEIGHT), .padding = .all(0), .justify = .center });

pub const danger_button: Style = plain_button.with(.{
    .hover = &.{
        .background = .{ .color = SURFACE },
        .border_color = .{ .color = DESTRUCTIVE },
        .foreground = .{ .color = DESTRUCTIVE },
        .state_layer = 0,
    },
});

pub const modal_actions: Style = .{ .width = .grow(), .direction = .row, .@"align" = .center, .gap = 8, .justify = .end };

/// Wraps in the room the footer's buttons leave, so a long message can't push them out of the window.
pub const status_info: Style = .{ .width = .grow(), .wrap = true, .foreground = .{ .color = TEXT_SECONDARY } };
pub const status_success: Style = status_info.with(.{ .foreground = .{ .color = SUCCESS } });
pub const status_failure: Style = status_info.with(.{ .foreground = .{ .color = ERROR } });

/// The footer's unsaved-changes dot and label: unboxed, so it reads as status rather than a button.
pub const unsaved_chip: Style = .{
    .direction = .row,
    .@"align" = .center,
    .gap = 6,
};
pub const unsaved_text: Style = .{ .foreground = .accent };
pub const unsaved_dot: Style = .{ .font_size = .xs, .foreground = .accent };

/// Quieter than a plain button until hovered, by its fill alone; its label matches every other button's.
pub const outline_button: Style = plain_button.with(.{
    .background = .transparent,
    .hover = &.{ .background = .{ .color = SURFACE }, .border_color = .accent, .state_layer = 0 },
});

/// A button on a heading's line, shorter than one in a row.
pub const heading_button: Style = plain_button.with(.{ .height = .fixed(24), .padding = .xy(9, 0), .gap = 6 });

pub const plain_button: Style = .{
    .height = .fixed(CONTROL_HEIGHT),
    .padding = .xy(12, 0),
    .background = .{ .color = SURFACE },
    .border_width = .all(1),
    .border_color = .{ .color = BORDER_STRONG },
    .foreground = .{ .color = TEXT },
    .radius = .md,
    .hover = &.{ .background = .{ .color = SURFACE_ALT }, .border_color = .accent, .state_layer = 0 },
    .active = &.{ .state_layer = 0 },
};

/// Picked in code for a disabled button: knots' own disabled variant doesn't dim it.
pub const disabled_button: Style = .{
    .height = .fixed(CONTROL_HEIGHT),
    .padding = .xy(12, 0),
    .background = .transparent,
    .border_width = .all(1),
    .border_color = .{ .color = BORDER },
    .foreground = .{ .color = MUTED },
    .radius = .md,
    .hover = &.{ .state_layer = 0 },
    .active = &.{ .state_layer = 0 },
};

const MODAL_PADDING = 16;
/// Not scrolled: its wrapped text can measure a fraction over and show a scrollbar.
pub const modal: Style = .{
    .width = .fixed(360),
    .gap = 12,
    .padding = .all(MODAL_PADDING),
    .overflow = .visible,
    .background = .{ .color = PANEL },
    .border_color = .{ .color = BORDER },
    .radius = .md,
};

/// Between a prompt and the window's edges, or the title bar above it.
const MODAL_MARGIN = 24;
/// Blurs the dialog behind on top of knots' dimming, so the modal reads as in front.
pub const modal_backdrop: Style = .{
    .backdrop = .{ .blur = 3 },
    .padding = .init(HEADER_HEIGHT + MODAL_MARGIN, MODAL_MARGIN, MODAL_MARGIN, MODAL_MARGIN),
};
/// The window's height no prompt can use: the title bar, the margins and the prompt's own padding.
pub const MODAL_CHROME_HEIGHT = HEADER_HEIGHT + 2 * MODAL_MARGIN + 2 * MODAL_PADDING;

pub const modal_text: Style = .{ .foreground = .{ .color = TEXT_SECONDARY }, .wrap = true, .width = .grow() };
/// The update prompt's release notes, a line apart.
pub const release_notes: Style = .{ .width = .grow(), .direction = .column, .gap = 4 };

pub const primary_button: Style = .{
    .height = .fixed(CONTROL_HEIGHT),
    .padding = .xy(12, 0),
    .background = .transparent,
    .border_width = .all(1),
    .border_color = .accent,
    .foreground = .accent,
    .radius = .md,
    // Lit like a plain button rather than filled: thin dark text on the accent renders faint.
    .hover = &.{ .background = .{ .color = SURFACE }, .border_color = .accented, .foreground = .accented, .state_layer = 0 },
    .active = &.{ .state_layer = 0 },
};
pub const danger_primary_button: Style = primary_button.with(.{
    .border_color = .{ .color = DESTRUCTIVE },
    .foreground = .{ .color = DESTRUCTIVE },
    .hover = &.{
        .background = .{ .color = DESTRUCTIVE_FILL_HOVER },
        .border_color = .{ .color = DESTRUCTIVE_FILL_HOVER },
        .foreground = .{ .color = WHITE },
        .state_layer = 0,
    },
});

pub const muted_text: Style = .{ .foreground = .{ .color = MUTED } };
/// A number box's unit, since MUTED is too faint on the box's fill.
pub const unit_text: Style = .{ .foreground = .{ .color = HINT_TEXT } };

/// Stands in on a preview for each character's or system's own colour while a "unique colors" setting is on.
pub const UNIQUE_SAMPLE: u32 = 0xFF5EC9C9;
/// How faded a preview's text is while it's turned off, so it can still be clicked to turn it back on.
pub const OFF_TEXT_OPACITY = 0.35;
/// Behind a turned-off chip's text, so it reads over the preview image.
pub const CHIP_OFF_FILL: Color = .{ .value = .{ 0, 0, 0, 0.55 } };
/// The dashes of a turned-off chip's outline.
pub const CHIP_DASH_LENGTH = 3;

/// openGroup's column.
pub const group: Style = .{ .width = .grow(), .direction = .column, .gap = 8 };
pub const group_fill: Style = group.with(.{ .height = .grow() });
/// openGroup's column in openCard's card, whose rows touch.
pub const card_group: Style = group.with(.{ .gap = 0 });
/// openInlineGroup's run of controls within a row.
pub const group_inline: Style = .{ .direction = .row, .@"align" = .center, .gap = 8 };
pub const group_inline_fill: Style = group_inline.with(.{ .width = .grow() });
/// Strong enough that the controls under the veil read as disabled.
const GROUP_VEIL_ALPHA = 0.7;
/// Veils a disabled group: knots' opacity wouldn't fade its children's boxes and borders.
pub const group_veil: Style = .{
    .position = .absolute,
    .offset = .{ 0, 0 },
    .padding = .all(0),
    .background = .{ .color = .{ .value = .{ PANEL.value[0], PANEL.value[1], PANEL.value[2], GROUP_VEIL_ALPHA } } },
    .radius = .none,
};
/// group_veil over whole cards, whose gaps show the tab's background.
pub const group_veil_background: Style = group_veil.with(.{
    .background = .{ .color = .{ .value = .{ BACKGROUND.value[0], BACKGROUND.value[1], BACKGROUND.value[2], GROUP_VEIL_ALPHA } } },
});

/// A remove button waiting for its second click.
pub const confirm_button: Style = plain_button.with(.{
    .background = .{ .color = DESTRUCTIVE_FILL },
    .border_color = .{ .color = DESTRUCTIVE_FILL_HOVER },
    .foreground = .{ .color = WHITE },
    .hover = &.{ .background = .{ .color = DESTRUCTIVE_FILL_HOVER }, .foreground = .{ .color = WHITE }, .state_layer = 0 },
});
pub const button_text: Style = .{ .foreground = .{ .color = TEXT } };
/// Lines up stacked buttons like Copy to All over Clear All; client_windows.zig widens it for longer translations.
pub const full_width_button: Style = plain_button.with(.{ .width = .grow() });
pub const list: Style = .{ .width = .grow(), .direction = .column, .gap = 8 };
/// What an empty list says, growing to push a button after it to the right edge.
pub const empty_list_text: Style = .{ .width = .grow(), .wrap = true, .foreground = .{ .color = MUTED } };

/// Centres a Placement tab screen preview in its section.
pub const screen_map_row: Style = .{ .width = .grow(), .direction = .row, .justify = .center };
/// Laid over a monitor on a screen preview, centring its number and details; ScreenMap.show sets its offset and size.
pub const monitor_label: Style = .{ .position = .absolute, .direction = .column, .justify = .center, .@"align" = .center, .gap = 1 };
pub const monitor_label_text: Style = .{ .font_size = .{ .px = 13 }, .foreground = .{ .color = MUTED } };
/// A monitor's size and Primary under its number, a step quieter.
pub const monitor_detail_text: Style = .{ .font_size = .xs, .foreground = .{ .color = BORDER_STRONG } };
/// A thumbnail space's name in its box on a screen preview; ScreenMap.show sets its offset.
pub const space_name: Style = .{ .position = .absolute, .font_size = .sm, .foreground = .{ .color = TEXT } };
pub const space_name_off: Style = space_name.with(.{ .foreground = .{ .color = HINT_TEXT } });
/// Whose thumbnail a box is, in its corner.
pub const spot_name: Style = space_name.with(.{ .font_size = .xs });
/// spot_name for a character that isn't logged in.
pub const spot_name_off: Style = spot_name.with(.{ .foreground = .{ .color = MUTED } });
/// A panel's name in its dashed box, a step quieter than a space's.
pub const panel_name: Style = space_name.with(.{ .font_size = .xs, .foreground = .{ .color = TEXT_SECONDARY } });

/// A small thumbnail preview at the top of its settings' card, centred on a dark strip.
pub const preview_strip: Style = .{ .width = .grow(), .padding = .init(ROW_INSET, 0, 0, 0) };
pub const preview_strip_fill: Style = .{
    .width = .grow(),
    .height = .fixed(132),
    .direction = .row,
    .justify = .center,
    .@"align" = .center,
    .background = .{ .color = BACKGROUND },
    .radius = .{ .fixed = RADIUS - 1 },
    .overflow = .hidden,
};
/// The largest a thumbnail is drawn in a preview_strip.
pub const PREVIEW_STRIP_ROOM = [2]f32{ 320, 112 };
/// A saved window position: where it is on the monitors, beside what it's for and its buttons.
pub const saved_position: Style = .{ .width = .grow(), .direction = .row, .@"align" = .center, .gap = 14, .padding = .xy(ROW_INSET, 10) };
pub const saved_position_map: Style = .{ .width = .fixed(162) };
pub const saved_position_text: Style = .{ .width = .grow(), .direction = .column };
pub const saved_position_place: Style = .{ .width = .grow(), .wrap = true, .foreground = .{ .color = TEXT } };
pub const saved_position_buttons: Style = .{ .direction = .row, .gap = 6, .padding = .init(8, 0, 0, 0) };
pub const stage_row: Style = .{ .width = .grow(), .justify = .center };

/// A preview tab: the live preview over its parts, beside the picked part's settings, which keep their width.
pub const preview_bench: Style = .{ .width = .grow(), .height = .grow(), .direction = .row, .gap = PREVIEW_BENCH_GAP, .padding = fill_tab_inset.padding };
pub const PREVIEW_BENCH_GAP = CARD_GAP;
/// The preview's side is given this much before the settings beside it get their full width.
pub const PREVIEW_MIN_WIDTH = 446;
pub const INSPECTOR_WIDTH = 364;
pub const INSPECTOR_MIN_WIDTH = 300;
pub const preview_side: Style = .{ .width = .grow(), .height = .grow(), .direction = .column, .gap = CARD_GAP };
/// Recessed in CHROME, so every preview sits on the same ground.
pub const preview_stage: Style = .{
    .width = .grow(),
    .height = .grow(),
    .direction = .column,
    .background = .{ .color = CHROME },
    .border_width = .all(CARD_BORDER_WIDTH),
    .border_color = .{ .color = CARD_BORDER },
    .radius = .md,
    .overflow = .hidden,
};
/// What to do with the preview, then its own controls.
pub const preview_stage_head: Style = .{ .width = .grow(), .height = .fixed(36), .direction = .row, .@"align" = .center, .gap = 12, .padding = .init(0, 6, 0, SECTION_EDGE) };
pub const preview_stage_hint: Style = hint;
/// The name of a control in preview_stage_head.
pub const preview_stage_label: Style = .{ .font_size = .xs, .foreground = .{ .color = HINT_TEXT } };
/// A setting's name over what it applies to, before its control at the right of preview_stage_head.
pub const preview_stage_setting: Style = .{ .direction = .column, .@"align" = .end };
pub const preview_scene: Style = .{ .width = .grow(), .height = .grow(), .direction = .row, .justify = .center, .@"align" = .center, .overflow = .hidden };
/// A client behind a panel's preview, faint enough to leave the panel standing out.
pub const PREVIEW_BACKDROP_OPACITY = 0.35;
/// Over the scene while what it previews is off.
pub const preview_veil: Style = group_veil.with(.{ .background = .{ .color = .{ .value = .{ CHROME.value[0], CHROME.value[1], CHROME.value[2], GROUP_VEIL_ALPHA } } } });
/// Pictures side by side on the scene.
pub const preview_pictures: Style = .{ .direction = .row, .@"align" = .center, .gap = 22 };
/// Smaller pictures, one under the other.
pub const preview_examples: Style = .{ .direction = .column, .gap = 12 };
/// A picture over its caption.
pub const preview_captioned: Style = .{ .direction = .column, .@"align" = .start, .gap = 4 };
/// preview_captioned, clicked to edit what sets the picture apart.
pub const preview_example: Style = preview_captioned.with(.{
    .justify = .start,
    .padding = .all(0),
    .radius = .none,
    .background = .transparent,
    .hover = &.{ .state_layer = 0 },
    .active = &.{ .state_layer = 0 },
});
pub const preview_caption: Style = hint_plain;
/// Under a picture's texts, clicked to edit the picture; the stage sets its size.
pub const preview_picture_button: Style = .{
    .position = .absolute,
    .padding = .all(0),
    .radius = .none,
    .background = .transparent,
    .hover = &.{ .state_layer = 0 },
    .active = &.{ .state_layer = 0 },
};
/// A preview's parts, in columns that share its width.
pub const preview_parts: Style = section.with(.{ .direction = .row, .@"align" = .start, .gap = 6, .padding = .all(6) });
pub const preview_part_column: Style = .{ .direction = .column };
/// Rows that scroll past about six, as thumbnail spaces can run to many; the button under them stays put.
pub const preview_part_scroll: ScrollPane = .{
    .pane = &preview_part_pane,
    .scrolling = &preview_part_pane.with(.{ .padding = .init(0, ROW_SCROLLBAR_GUTTER, 0, 0) }),
    .content = &.{ .width = .grow(), .direction = .column },
};
const preview_part_pane: Style = .{ .width = .grow(), .height = .{ .kind = .fit, .max = 176 }, .direction = .column, .overflow = .scroll_y };
pub const preview_part_foot: Style = .{ .padding = .init(7, 2, 2, 2) };
/// Before a row's switch, or in its place, saying what's become of it.
pub const part_row_note: Style = hint_plain;
pub const part_row_note_warning: Style = part_row_note.with(.{ .foreground = .{ .color = CAUTION } });
pub const preview_part_heading: Style = .{ .padding = .init(5, 8, 5, 8) };
pub const preview_part_heading_text: Style = .{ .font = FONT_SEMIBOLD, .font_size = .xs, .foreground = .{ .color = MUTED } };
/// The picked part's settings, scrolling under its name.
pub const inspector: Style = section.with(.{ .width = .fixed(INSPECTOR_WIDTH), .height = .grow(), .gap = 0, .padding = .all(0), .overflow = .hidden });
/// A part's name and what it is, then its switch.
pub const inspector_head: Style = .{
    .width = .grow(),
    .direction = .row,
    .@"align" = .start,
    .gap = 10,
    .padding = .xy(SECTION_EDGE, 10),
    .border_width = .edges(0, 0, 1, 0),
    .border_color = .{ .color = DIVIDER },
};
pub const inspector_head_text: Style = .{ .width = .grow(), .direction = .column, .gap = 2 };
pub const inspector_scroll: ScrollPane = .{
    .pane = &inspector_rows,
    .scrolling = &inspector_rows,
    .content = &.{ .width = .grow(), .direction = .column },
};
const inspector_rows: Style = .{ .width = .grow(), .height = .grow(), .direction = .column, .padding = .xy(SECTION_EDGE - ROW_INSET, 0), .overflow = .scroll_y };
/// Round a notice there, so its outline lines up with the rows' texts.
pub const inspector_notice_inset: Style = .{ .width = .grow(), .direction = .column, .padding = .init(10, ROW_INSET, 4, ROW_INSET) };
/// Under rows, saying more of them than a hint can.
pub const card_note: Style = .{ .width = .grow(), .direction = .column, .@"align" = .start, .gap = 4, .padding = .all(ROW_INSET), .border_width = .edges(1, 0, 0, 0), .border_color = .{ .color = DIVIDER } };
pub const card_note_links: Style = .{ .direction = .row, .gap = 14 };
/// A heading among a card's rows, whose own border divides it from those above.
pub const card_subheading_box: Style = .{ .width = .grow(), .padding = .init(12, ROW_INSET, 5, ROW_INSET), .border_width = .edges(1, 0, 0, 0), .border_color = .{ .color = DIVIDER } };
/// position_pad.show's nine places.
pub const position_pad: Style = .{
    .direction = .column,
    .gap = 3,
    .padding = .all(3),
    .background = .{ .color = SURFACE },
    .border_width = .all(1),
    .border_color = .{ .color = BORDER_STRONG },
    .radius = .md,
};
pub const position_pad_row: Style = .{ .direction = .row, .gap = 3 };
pub const position_cell: Style = .{
    .width = .fixed(18),
    .height = .fixed(9),
    .padding = .all(0),
    .background = .{ .color = BORDER },
    .radius = .{ .fixed = 2 },
    .hover = &.{ .background = .{ .color = BORDER_STRONG }, .state_layer = 0 },
    .active = &.{ .state_layer = 0 },
};
pub const position_cell_selected: Style = position_cell.with(.{ .background = .accent, .hover = &.{ .state_layer = 0 } });

/// The Mouse tab's marks to pick from, beside a sample thumbnail.
pub const mark_tiles: Style = .{ .width = .grow(), .direction = .column, .gap = 6 };
pub const mark_tile_line: Style = .{ .width = .grow(), .direction = .row, .gap = 6 };
pub const mark_tile_gap: Style = .{ .width = .grow() };
/// Two lines of these are as tall as the sample beside them.
pub const mark_tile: Style = .{
    .width = .grow(),
    .height = .fixed(35),
    .direction = .row,
    .justify = .center,
    .@"align" = .center,
    .padding = .all(0),
    .background = .{ .color = SURFACE },
    .border_width = .all(1),
    .border_color = .{ .color = BORDER_STRONG },
    .radius = .md,
    .hover = &.{ .background = .{ .color = BORDER }, .state_layer = 0 },
    .active = &.{ .state_layer = 0 },
};
pub const mark_tile_selected: Style = mark_tile.with(.{ .background = .accent, .border_color = .accent, .hover = &.{ .state_layer = 0 } });
pub const mark_tile_name_box: Style = .{};

/// A section card holding a preview bench, which pads its own parts.
pub const bench_section: Style = section.with(.{ .padding = .all(0), .gap = 0, .overflow = .hidden });
/// Settings above a bench, e.g. a master switch, padded like a section's rows and ruled off from the bench.
pub const bench_intro: Style = .{
    .width = .grow(),
    .direction = .column,
    .gap = 8,
    .padding = .xy(SECTION_EDGE - ROW_INSET, 8),
    .border_width = .edges(0, 0, 1, 0),
    .border_color = .{ .color = CARD_BORDER },
};
/// The stage over the parts list and the selected part's settings.
pub const bench: Style = .{ .width = .grow(), .direction = .column };
/// The parts list beside the selected part's settings; stretched, so the rule between them runs the bench's height.
pub const bench_desk: Style = .{
    .width = .grow(),
    .direction = .row,
    .@"align" = .stretch,
    .border_width = .edges(1, 0, 0, 0),
    .border_color = .{ .color = CARD_BORDER },
};
/// Recessed in CHROME, so every preview sits on the same ground.
pub const bench_stage: Style = .{
    .width = .grow(),
    .direction = .column,
    .gap = 10,
    .padding = .init(6, 12, 16, 12),
    .background = .{ .color = CHROME },
};
pub const bench_tools: Style = .{ .width = .grow(), .direction = .row, .@"align" = .center, .gap = 6 };
pub const bench_tools_text: Style = .{ .width = .grow(), .font_size = .xs, .foreground = .{ .color = MUTED } };
/// The stage's Show Off switch: unboxed until hovered or on.
pub const bench_eye: Style = .{
    .height = .fixed(22),
    .direction = .row,
    .@"align" = .center,
    .gap = 5,
    .padding = .xy(7, 0),
    .background = .transparent,
    .border_width = .all(1),
    .border_color = .transparent,
    .foreground = .{ .color = MUTED },
    .font_size = .xs,
    .radius = .sm,
    .hover = &.{ .border_color = .{ .color = BORDER }, .foreground = .{ .color = TEXT_SECONDARY }, .state_layer = 0 },
    .active = &.{ .state_layer = 0 },
};
pub const bench_eye_on: Style = bench_eye.with(.{
    .background = .{ .color = PANEL },
    .border_color = .{ .color = BORDER },
    .foreground = .{ .color = TEXT },
});
pub const bench_eye_glyph: Style = .{ .width = .fixed(glyphs.TAB_SIZE), .height = .fixed(glyphs.TAB_SIZE) };
/// Wide enough for the longest part's name and its switch in English; panel_preview widens it for longer translations.
pub const PART_LIST_WIDTH = 196;
pub const PART_LIST_MAX_WIDTH = 250;
/// A preview's parts, one per row, like a roster.
pub const part_list: Style = .{
    .width = .fixed(PART_LIST_WIDTH),
    .direction = .column,
    .gap = 2,
    .padding = .xy(6, 8),
    .border_width = .edges(0, 1, 0, 0),
    .border_color = .{ .color = CARD_BORDER },
};
/// Between two groups of parts.
pub const part_list_divider: Style = .{ .width = .grow(), .height = .fixed(1), .background = .{ .color = DIVIDER } };
/// A part's name and its on switch; the name is part_row_button.
pub const part_row: Style = .{
    .width = .grow(),
    .direction = .row,
    .@"align" = .center,
    .gap = 6,
    .padding = .init(0, 6, 0, 0),
    .radius = .md,
};
pub const part_row_selected: Style = part_row.with(.{ .background = .{ .color = SURFACE_ALT } });
pub const part_row_lit: Style = part_row.with(.{ .background = .{ .color = SURFACE } });
/// Styled like roster_row, but part_row_lit lights the whole row instead.
pub const part_row_button: Style = .{
    .width = .grow(),
    .height = .fixed(CONTROL_HEIGHT),
    .direction = .row,
    .@"align" = .center,
    .justify = .start,
    .gap = 8,
    .padding = .xy(6, 0),
    .background = .transparent,
    .radius = .md,
    .hover = &.{ .state_layer = 0 },
    .active = &.{ .state_layer = 0 },
};
/// The preview's header as the Panel part, whose outline is drawn on the whole frame instead.
pub const panel_header_part: Style = .{
    .width = .grow(),
    .justify = .start,
    .padding = .all(0),
    .background = .transparent,
    .hover = &.{ .state_layer = 0 },
    .active = &.{ .state_layer = 0 },
};
pub const part_row_label: Style = .{ .width = .grow(), .foreground = .{ .color = TEXT_SECONDARY } };
pub const part_row_label_off: Style = part_row_label.with(.{ .foreground = .{ .color = MUTED } });
pub const part_row_label_selected: Style = part_row_label.with(.{ .font = FONT_SEMIBOLD, .foreground = .{ .color = TEXT } });
pub const PART_DOT_SIZE = 7;
/// A shown part's dot; panel_preview fills it with the part's colour.
pub const part_dot: Style = .{ .width = .fixed(PART_DOT_SIZE), .height = .fixed(PART_DOT_SIZE), .radius = .{ .fixed = @as(f32, PART_DOT_SIZE) / 2 } };
/// An off part's dot, hollow.
pub const part_dot_off: Style = part_dot.with(.{ .border_width = .all(1), .border_color = .{ .color = BORDER_STRONG } });
/// The selected part's settings, beside the parts list; padded like a section card.
pub const bench_inspector: Style = .{
    .width = .grow(),
    .direction = .column,
    .gap = 8,
    .padding = .init(10, SECTION_EDGE - ROW_INSET, 12, SECTION_EDGE - ROW_INSET),
};

/// Marks a built-in space, or a section shared by every profile; a radius of half its height makes it a pill.
pub const outline_tag: Style = .{
    .padding = .xy(8, 2),
    .border_width = .all(1),
    .border_color = .{ .color = BORDER_STRONG },
    .radius = .{ .fixed = 9 },
};
/// A space's Holds grid of hotkey group pills; the dialog sets its rows.
pub const GROUP_CHIP_HEIGHT = 26;
pub const group_chip_rows: Style = .{ .width = .grow(), .direction = .column, .gap = GROUP_CHIP_GAP };
pub const group_chip_row: Style = .{ .direction = .row, .gap = GROUP_CHIP_GAP };
pub const GROUP_CHIP_GAP = 6;
/// A hotkey group's pill; a held one is outlined in the accent rather than filled, so it doesn't weigh like a selected button.
pub const group_chip: Style = .{
    .height = .fixed(GROUP_CHIP_HEIGHT),
    .direction = .row,
    .@"align" = .center,
    .gap = 6,
    .padding = .xy(10, 0),
    .background = .transparent,
    .border_width = .all(1),
    .border_color = .{ .color = BORDER },
    .radius = .{ .fixed = GROUP_CHIP_HEIGHT / 2 },
    .hover = &.{ .border_color = .accent, .state_layer = 0 },
    .active = &.{ .state_layer = 0 },
};
pub const group_chip_held: Style = group_chip.with(.{ .background = .{ .color = SURFACE_ALT }, .border_color = .accent });
pub const group_chip_check: Style = .{ .width = .fixed(GROUP_CHIP_CHECK_SIZE), .height = .fixed(GROUP_CHIP_CHECK_SIZE) };
pub const GROUP_CHIP_CHECK_SIZE = 12;
pub const group_chip_label: Style = .{ .foreground = .{ .color = MUTED } };
pub const group_chip_label_held: Style = .{ .font = FONT_SEMIBOLD, .foreground = .{ .color = TEXT } };

/// One of the eight ways a thumbnail space fills; they share their row's width.
pub const fill_order: Style = icon_button;
pub const fill_order_selected: Style = fill_order.with(.{ .background = .accent, .border_color = .accent, .hover = &.{ .state_layer = 0 } });
pub const FILL_ORDER_GAP = 5;
pub const fill_order_row: Style = .{ .direction = .row, .gap = FILL_ORDER_GAP };

/// A text on the thumbnail preview, which sets its place, padding and background from the text's settings.
pub const overlay_text: Style = .{
    .position = .absolute,
    .border_width = .all(1),
    .border_color = .transparent,
    .hover = &.{ .border_color = .accent, .state_layer = 0 },
    .active = &.{ .state_layer = 0 },
};

/// An icon button with a text glyph, e.g. × to clear a region.
pub const icon_button_danger_text: Style = icon_button.with(.{
    .foreground = .{ .color = MUTED },
    .font_size = .{ .px = 15 },
    .hover = &.{
        .background = .{ .color = SURFACE },
        .border_color = .{ .color = DESTRUCTIVE },
        .foreground = .{ .color = DESTRUCTIVE },
        .state_layer = 0,
    },
});
pub const icon_button_disabled_text: Style = icon_button_disabled.with(.{ .font_size = .{ .px = 15 } });
pub const icon_button_confirm: Style = confirm_button.with(.{ .width = .fixed(CONTROL_HEIGHT), .padding = .all(0), .justify = .center });

/// A section's card made bare, holding its own carded list beside a column of carded subsections.
pub const card_columns: Style = .{ .width = .grow(), .height = .grow(), .direction = .row, .gap = CARD_GAP };
/// widgets.openBench's list beside the selected item's details.
pub const list_bench: Style = .{ .width = .grow(), .height = .grow(), .direction = .row, .gap = LIST_BENCH_GAP };
pub const LIST_BENCH_GAP = CARD_GAP;
/// The details: a head card, then cards in columns, scrolling apart from the list.
pub const list_bench_detail: ScrollPane = .{
    .pane = &detail_scroll_pane,
    .scrolling = &detail_scroll_pane,
    .content = &.{ .width = .grow(), .direction = .column, .gap = CARD_GAP },
};
/// The selected item's name, and whatever else tells it from the rest, over its cards.
pub const bench_head: Style = section.with(.{ .direction = .row, .@"align" = .start, .gap = 14, .padding = .all(SECTION_EDGE + CARD_BORDER_WIDTH) });
/// A head card's fields, side by side or, in a narrow window, one under the other.
pub const bench_head_fields: Style = .{ .width = .grow(), .direction = .row, .@"align" = .start, .gap = 14 };
pub const bench_head_fields_stacked: Style = bench_head_fields.with(.{ .direction = .column, .@"align" = .stretch, .gap = 10 });
/// bench_head for one short field, its other parts on the line of the field's box.
pub const bench_head_short: Style = bench_head.with(.{ .@"align" = .end });
/// A name among bench_head_short's parts.
pub const bench_head_name: Style = .{ .width = .{ .kind = .grow, .max = 260 } };
/// What's said of the item after its name, in line with the name's box.
pub const bench_head_summary: Style = .{ .width = .grow(), .height = .fixed(CONTROL_HEIGHT), .direction = .row, .@"align" = .center, .gap = 12 };
/// Details narrower than this stack their head card's fields.
pub const MIN_HEAD_FIELDS_WIDTH = 560;
/// widgets.openField's label over its control over its hint.
pub const field: Style = .{ .width = .grow(), .direction = .column, .@"align" = .start, .gap = 4 };
pub const field_label: Style = .{ .foreground = .{ .color = TEXT } };
/// A roster row's small trailing text, e.g. a filter's Disabled.
pub const roster_badge: Style = .{ .font_size = .xs, .foreground = .{ .color = MUTED } };
/// Lighter, since MUTED is too faint on a selected row's fill.
pub const roster_badge_selected: Style = roster_badge.with(.{ .foreground = .{ .color = HINT_TEXT } });
pub const roster_badge_warning: Style = roster_badge.with(.{ .foreground = .{ .color = CAUTION } });
pub const inline_label: Style = .{ .foreground = .{ .color = TEXT } };
pub const select_fill: Style = select.with(.{ .width = .grow() });

pub const text_link_row: Style = .{ .width = .grow(), .direction = .row, .@"align" = .center, .gap = 4 };

/// A card's column headings, over the rows of a table.
pub const table_header: Style = .{ .width = .grow(), .height = .fixed(28), .direction = .row, .@"align" = .center, .padding = .xy(ROW_INSET, 0) };
pub const table_heading: Style = .{ .font_size = .xs, .foreground = .{ .color = MUTED } };
pub const table_heading_name: Style = table_heading.with(.{ .width = .grow() });
pub const table_heading_volume: Style = table_heading.with(.{ .width = .fixed(TABLE_VOLUME_WIDTH) });
/// Ends its heading where the prices under it end.
pub const table_heading_price_box: Style = .{ .width = .fixed(PRICE_INPUT_WIDTH), .direction = .row, .justify = .end, .padding = .xy(PRICE_INPUT_PADDING, 0) };
/// A table's rows, scrolling under its headings; the card's own rows are inset the same.
pub const table_rows: Style = .{ .width = .grow(), .direction = .column, .overflow = .scroll_y };
/// The scrollbar draws over the rows' right inset, so they keep their width while they scroll.
pub const table_scroll: ScrollPane = .{ .pane = &table_rows, .scrolling = &table_rows, .content = &.{ .width = .grow(), .direction = .column } };
pub const table_row: Style = .{
    .width = .grow(),
    .height = .fixed(29),
    .direction = .row,
    .@"align" = .center,
    .padding = .xy(ROW_INSET, 0),
    .border_width = .edges(1, 0, 0, 0),
    .border_color = .{ .color = DIVIDER },
    .hover = &.{ .background = .{ .color = ROW_HOVER }, .state_layer = 0 },
};
pub const table_name: Style = .{ .width = .grow(), .foreground = .{ .color = TEXT } };
pub const table_volume: Style = .{ .width = .fixed(TABLE_VOLUME_WIDTH), .foreground = .{ .color = MUTED } };
const TABLE_VOLUME_WIDTH = 110;
pub const PRICE_INPUT_WIDTH = 130;
const PRICE_INPUT_PADDING = 8;
/// Without a box until hovered, so a column of them reads as a table.
pub const price_input: Style = text_input.with(.{
    .width = .fixed(PRICE_INPUT_WIDTH),
    .height = .fixed(24),
    .padding = .xy(PRICE_INPUT_PADDING, 2),
    .background = .transparent,
    .border_color = .transparent,
});

/// The alerts table's card, beside the selected alert's settings; its rows are inset like a card's.
pub const alert_table: Style = card.with(.{ .height = .grow(), .overflow = .hidden });
pub const ALERT_TABLE_WIDTH = 404;
pub const ALERT_TABLE_MAX_WIDTH = 440;
/// Each category's headings scroll with its rows.
pub const alert_table_scroll: ScrollPane = .{
    .pane = &table_rows.with(.{ .height = .grow() }),
    .scrolling = &table_rows.with(.{ .height = .grow() }),
    .content = table_scroll.content,
};
/// The chat rules' table over what the selected one listens for, which scroll together.
pub const alert_rules_column: Style = .{ .height = .grow(), .direction = .column };
pub const alert_rules_scroll: ScrollPane = .{
    .pane = &table_rows.with(.{ .height = .grow() }),
    .scrolling = &table_rows.with(.{ .height = .grow(), .padding = .init(0, ROW_SCROLLBAR_GUTTER, 0, 0) }),
    .content = &page_column,
};
pub const alert_header: Style = table_header;
/// Set apart from the rows of the category above it.
pub const alert_header_next: Style = table_header.with(.{ .height = .fixed(38), .padding = .init(10, ROW_INSET, 0, ROW_INSET) });
pub const alert_header_title: Style = .{ .width = .grow(), .foreground = .{ .color = TEXT_SECONDARY } };
/// Its name's button starts at the row's edge, so the name lines up with the heading over it.
pub const alert_row: Style = table_row.with(.{ .padding = .init(0, ROW_INSET, 0, 0) });
pub const ALERT_COLUMN_WIDTH = 60;
/// A switch under its column's heading.
pub const alert_cell: Style = .{ .width = .fixed(ALERT_COLUMN_WIDTH), .direction = .row, .justify = .center, .@"align" = .center };
pub const alert_name_button: Style = roster_row.with(.{ .height = .fixed(24), .padding = .xy(ROW_INSET, 0) });
pub const alert_name_button_selected: Style = roster_row_selected.with(.{ .height = .fixed(24), .padding = .xy(ROW_INSET, 0) });
pub const alert_name: Style = .{ .foreground = .{ .color = TEXT_SECONDARY } };
pub const alert_name_selected: Style = .{ .font = FONT_SEMIBOLD, .foreground = .{ .color = TEXT } };
pub const alert_name_off: Style = .{ .foreground = .{ .color = MUTED } };
/// Beside the picture of the selected alert.
pub const alert_head_text: Style = .{ .width = .grow(), .direction = .column, .gap = 8 };
pub const alert_head_title: Style = .{ .width = .grow(), .direction = .row, .@"align" = .center, .gap = 8 };
pub const alert_head_name: Style = heading.with(.{ .width = .grow(), .wrap = true });
/// A text box, after its state's name where the alert has two.
pub const alert_text_line: Style = .{ .width = .grow(), .direction = .row, .@"align" = .center, .gap = 8 };
/// What a Sound File row holds besides the file's name: its insets, the Browse and × buttons and the gaps.
pub const SOUND_FILE_MARGIN = 2 * ROW_INSET + 80 + CONTROL_HEIGHT + 2 * aligned_row.gap.?;

/// The label of a row in Links You Can Use, one width so the links line up.
pub const example_link_label: Style = .{ .width = .fixed(EXAMPLE_LINK_LABEL_WIDTH), .wrap = true, .foreground = .{ .color = TEXT } };
pub const example_link: Style = .{ .width = .grow(), .foreground = .{ .color = MUTED } };
const EXAMPLE_LINK_LABEL_WIDTH = 128;
/// What the row holds besides its link: the label, the copy button, the gaps and the insets.
pub const EXAMPLE_LINK_MARGIN = EXAMPLE_LINK_LABEL_WIDTH + CONTROL_HEIGHT + 2 * aligned_row.gap.? + 2 * ROW_INSET;

/// Several labelled controls on one line.
pub const inline_row: Style = .{ .width = .grow(), .direction = .row, .@"align" = .center, .gap = 8 };
/// Small buttons that insert a {placeholder} into the text box above them.
pub const chip_lines: Style = .{ .width = .grow(), .direction = .column, .gap = 4 };
pub const chip_line: Style = .{ .direction = .row, .@"align" = .center, .gap = 4 };
pub const placeholder_chip: Style = plain_button.with(.{ .height = .fixed(22), .padding = .xy(6, 0), .font_size = .xs });

/// Laid over a typed hotkey's box in an aligned row: wide enough for a long combo.
pub const hotkey_width_aligned: Style = .{ .width = .{ .kind = .fit, .min = 130 } };
pub const hotkey_prompt: Style = .{ .foreground = .{ .color = MUTED } };
pub const HOTKEY_REMOVE_SIZE = 14;
/// How far the remove badge reaches past its combo's top-right corner.
pub const HOTKEY_REMOVE_OVERHANG = 3;
/// Removes one combo: a round badge laid over its corner, so it doesn't read as another key cap; the field sets its offset.
pub const hotkey_remove: Style = .{
    .position = .absolute,
    .width = .fixed(HOTKEY_REMOVE_SIZE),
    .height = .fixed(HOTKEY_REMOVE_SIZE),
    .padding = .all(0),
    .justify = .center,
    .font_size = .xs,
    .foreground = .{ .color = TEXT_SECONDARY },
    .background = .{ .color = SURFACE_ALT },
    .border_width = .all(1),
    .border_color = .{ .color = BORDER_STRONG },
    .radius = .{ .fixed = HOTKEY_REMOVE_SIZE / 2 },
    .hover = &.{
        .foreground = .{ .color = WHITE },
        .background = .{ .color = DESTRUCTIVE_FILL },
        .border_color = .{ .color = DESTRUCTIVE_FILL },
        .state_layer = 0,
    },
    .active = &.{ .state_layer = 0 },
};
/// A hotkey's combos and buttons at the row's right edge; as tall as a control, so the row keeps its height when a full hotkey loses its +.
pub const hotkey_row: Style = inline_row.with(.{ .justify = .end, .height = .{ .kind = .fit, .min = CONTROL_HEIGHT } });
/// hotkey_row in an aligned row, whose growing label already pushes it right.
pub const hotkey_row_fit: Style = hotkey_row.with(.{ .width = .fit() });
/// hotkey_row while a combo is typed in, so its box can fill a detail pane's row.
pub const hotkey_row_typing: Style = hotkey_row.with(.{ .justify = .start });
/// Around the + after a hotkey's combos: set further off than the row's gap, so it reads as an action rather than another combo.
pub const hotkey_add_gap: Style = .{ .padding = .init(0, 0, 0, 8) };
/// One of a pair's two keys, wide enough for most that the pairs' columns line up from row to row.
pub const hotkey_pair_cell: Style = .{ .width = .{ .kind = .fit, .min = 116 }, .direction = .row, .@"align" = .center, .justify = .end };
/// Names the columns over a card's pairs, set in like their rows.
pub const hotkey_pair_head: Style = .{ .width = .grow(), .direction = .row, .justify = .end, .gap = row_controls.gap, .padding = .init(8, ROW_INSET, 0, ROW_INSET) };
pub const hotkey_pair_head_text: Style = .{ .font_size = .xs, .foreground = .{ .color = MUTED } };
pub const keyboard_margin: Style = .{ .width = .grow(), .direction = .column, .gap = 8, .padding = .xy(ROW_INSET, SECTION_EDGE) };
/// The keys drawn on it are placed from its top left corner.
pub const keyboard: Style = .{ .direction = .column };
pub const keyboard_key: Style = .{
    .direction = .row,
    .@"align" = .center,
    .justify = .center,
    .background = .{ .color = PANEL },
    .border_width = .all(1),
    .border_color = .{ .color = BORDER },
    .radius = .sm,
};
pub const keyboard_key_taken: Style = keyboard_key.with(.{ .background = .{ .color = SURFACE_ALT }, .border_color = .accent });
pub const keyboard_key_conflict: Style = keyboard_key.with(.{ .background = .{ .color = ERROR_TINT }, .border_color = .{ .color = ERROR } });
/// Small enough for a key's longest short name, e.g. PrtSc.
pub const keyboard_text: Style = .{ .font_size = .{ .px = 10 }, .foreground = .{ .color = MUTED } };
pub const keyboard_text_taken: Style = keyboard_text.with(.{ .foreground = .{ .color = TEXT } });
pub const keyboard_text_conflict: Style = keyboard_text.with(.{ .foreground = .{ .color = ERROR } });
pub const hotkey_edit_on: Style = icon_button.with(.{ .background = .{ .color = SUCCESS }, .border_color = .{ .color = SUCCESS } });
pub const keycaps: Keycaps = keycapsSized(.{
    .font_size = .xs,
    .gap = 3,
    .cap_padding_x = 5,
    .cap_padding_y = 3,
    .combo_padding_x = 6,
    .combo_gap = hotkey_row.gap.?,
});
/// For the character list, and for a hotkey whose combos would overrun its row at full size.
pub const keycaps_compact: Keycaps = keycapsSized(.{
    .font_size = .{ .px = 9 },
    .gap = 2,
    .cap_padding_x = 4,
    .cap_padding_y = 2,
    .combo_padding_x = 3,
    .combo_gap = 4,
});

/// A plain button with widgets.glyphButton's glyph before its label, e.g. Add or Pick Running Window, at its natural width.
pub const add_button: Style = plain_button.with(.{ .gap = 6 });
/// The roster's own add button, add_button across its footer.
pub const roster_add: Style = add_button.with(.{ .width = .grow(), .justify = .center });
/// A list inside a card, its rows touching like the card's settings.
pub const item_rows: Style = .{ .width = .grow(), .direction = .column };
/// One of item_rows, as tall as a setting.
pub const item_row: Style = card_row.with(.{ .width = .grow(), .direction = .row, .@"align" = .center, .gap = 10 });
/// Every item_row but the first.
pub const item_row_divided: Style = item_row.with(.{ .border_width = .edges(1, 0, 0, 0) });
/// A row's place in the list, its digits ending where the others' do.
pub const item_number: Style = .{ .width = .fixed(14), .direction = .row, .justify = .end };
pub const item_lines: Style = .{ .width = .grow(), .direction = .column };
pub const item_name: Style = .{ .width = .grow(), .wrap = true, .foreground = .{ .color = TEXT } };
/// The box and button that add to item_rows, under them.
pub const item_add_row: Style = .{ .width = .grow(), .direction = .row, .@"align" = .center, .gap = 6, .padding = .init(8, ROW_INSET, 8, ROW_INSET), .border_color = .{ .color = DIVIDER } };
pub const item_add_row_divided: Style = item_add_row.with(.{ .border_width = .edges(1, 0, 0, 0) });
/// Over a dragged row's own style; ReorderList sets its width and place.
pub const lifted_row: Style = .{
    .position = .absolute,
    .background = .{ .color = SURFACE_ALT },
    .border_width = .all(1),
    .border_color = .accent,
    .radius = .md,
    .hover = &.{ .background = .{ .color = SURFACE_ALT }, .state_layer = 0 },
};
/// Where a dragged row would land; ReorderList sets its height.
pub const reorder_gap: Style = .{ .width = .grow(), .background = .{ .color = SURFACE }, .radius = .md };

/// Laid out of sight: absolute so it takes no room, and clipped to nothing.
pub const section_hidden: Style = .{
    .position = .absolute,
    .offset = .{ 0, 0 },
    .width = .fixed(0),
    .height = .fixed(0),
    .overflow = .hidden,
};

pub const FIND_BOX_WIDTH = 340;
const FIND_BOX_HEIGHT = 27;
/// The settings search's box, drawn around find_input as unit_field is around its number; find_box.zig centres it in the title bar.
pub const find_box: Style = .{
    .position = .absolute,
    .width = .fixed(FIND_BOX_WIDTH),
    .height = .fixed(FIND_BOX_HEIGHT),
    .direction = .row,
    .@"align" = .center,
    .gap = 6,
    .padding = .init(0, 2, 0, 9),
    .background = .{ .color = FIND_BOX_FILL },
    .border_width = .all(1),
    .border_color = .{ .color = CARD_BORDER },
    .radius = .md,
};
/// A step above the title bar's CHROME, quieter than a setting's text box.
const FIND_BOX_FILL = color_convert.fromArgb(0xFF17181A);
/// How far the box sits from the title bar's top, over the bar's own bottom border.
pub const FIND_BOX_TOP = (HEADER_HEIGHT - 1 - FIND_BOX_HEIGHT) / 2;
pub const find_box_focused: Style = find_box.with(.{ .border_color = .accent });
pub const find_input: Style = text_input.with(.{ .height = .fixed(FIND_BOX_HEIGHT - 2), .padding = .xy(2, 2), .background = .transparent, .border_width = .zero });
/// The × that ends a search, small enough for the box.
pub const find_clear: Style = icon_button_quiet.with(.{ .width = .fixed(FIND_BOX_HEIGHT - 6), .height = .fixed(FIND_BOX_HEIGHT - 6), .radius = .sm });
pub const find_count: Style = .{ .font_size = .xs, .foreground = .{ .color = HINT_TEXT } };
pub const find_count_none: Style = find_count.with(.{ .foreground = .{ .color = ERROR } });

pub const SUGGEST_LIST_PADDING = 2;
pub const SUGGEST_LIST_BORDER = 1;
pub const SUGGEST_ROW_PADDING_Y = 4;
/// Open clients' names offered under a name box; suggest.zig sets its place and size.
pub const suggest_list: Style = .{
    .direction = .column,
    .padding = .all(SUGGEST_LIST_PADDING),
    .overflow = .scroll_y,
    // So it draws over the rows it covers and takes their clicks.
    .layer = .dropdown,
    .background = .{ .color = SURFACE },
    .border_width = .all(SUGGEST_LIST_BORDER),
    .border_color = .{ .color = BORDER_STRONG },
    .radius = .md,
};
pub const suggest_row: Style = .{
    .width = .grow(),
    .justify = .start,
    .padding = .xy(8, SUGGEST_ROW_PADDING_Y),
    .background = .transparent,
    .foreground = .{ .color = TEXT_SECONDARY },
    .radius = .sm,
    // Like a segment's hover, on suggest_list's SURFACE.
    .hover = &.{ .background = .{ .color = BORDER }, .foreground = .{ .color = TEXT }, .state_layer = 0 },
    .active = &.{ .state_layer = 0 },
};

/// The Import dialog's file line before a file is picked.
pub const import_file_none: Style = label_aligned.with(.{ .foreground = .{ .color = MUTED } });
/// Set apart by the space above it, like subheading_box.
pub const import_sections_heading: Style = .{ .width = .grow(), .direction = .row, .@"align" = .center, .gap = 12, .padding = .init(16, 0, 0, 0) };
/// The Import dialog's sections, two to a row.
pub const import_section_grid: Style = .{ .width = .grow(), .direction = .column, .gap = 6 };
/// import_section_grid under a group's checkbox, indented past it.
pub const import_section_grid_grouped: Style = import_section_grid.with(.{ .padding = .init(0, 0, 0, 20) });
pub const import_section_pair: Style = .{ .width = .grow(), .direction = .row, .gap = 8 };
pub const import_section_cell: Style = .{ .width = .grow() };
/// A group of the Import dialog's sections: its checkbox over its grid.
pub const import_section_group: Style = .{ .width = .grow(), .direction = .column, .gap = 6, .padding = .init(6, 0, 0, 0) };

pub const MODAL_WIDE_WIDTH = 520;
/// Room for the Import dialog's lists, scrolling once they outgrow the window.
pub const modal_wide: Style = modal.with(.{ .width = .fixed(MODAL_WIDE_WIDTH), .overflow = .scroll_y });
/// modal_wide whose notes scroll in a widgets.openModalScroll pane instead, so its buttons stay in sight.
pub const modal_notes: Style = modal_wide.with(.{ .overflow = .hidden });
/// widgets.openModalScroll's pane, which it gives a height.
pub const modal_scroll: ScrollPane = .{
    .pane = &modal_scroll_pane,
    .scrolling = &modal_scroll_pane.with(.{ .padding = .init(0, ROW_SCROLLBAR_GUTTER, 0, 0) }),
    .content = &.{ .width = .grow(), .direction = .column, .gap = modal.gap.? },
};
const modal_scroll_pane: Style = .{ .width = .grow(), .direction = .column, .overflow = .scroll_y };

/// Modal text that sits on a line with something after it, e.g. a link.
pub const modal_text_inline: Style = .{ .foreground = .{ .color = TEXT_SECONDARY } };
pub const setup_buttons: Style = .{ .direction = .row, .gap = 8 };
pub const setup_status: Style = .{ .direction = .row, .@"align" = .center, .gap = 8 };
/// Flush with the prompt's text and buttons.
pub const setup_member_row: Style = .{ .width = .grow(), .direction = .row, .@"align" = .center, .gap = 6, .padding = .xy(0, 2) };
pub const setup_member_name: Style = .{ .width = .grow(), .foreground = .{ .color = TEXT } };

/// The styles a hotkey's combos are drawn with, in one size.
pub const Keycaps = struct {
    /// One combo: its caps then its remove button, with no box, since caps already read as keys.
    combo: Style,
    /// While hovered or focused, like a lit settings row.
    combo_lit: Style,
    /// A Button, so the caps can be clicked or tabbed to and replaced.
    caps: Style,
    /// The heavier bottom edge reads as a key rather than a chip.
    cap: Style,
    /// A cap of a combo bound to something else too.
    cap_conflict: Style,
    text: Style,
    modifier_text: Style,
    conflict_text: Style,
    plus: Style,
    /// Between a hotkey's combos, since any one of them triggers it.
    @"or": Style,
    /// What the styles above were built from, so the field can work out how wide they lay out.
    size: KeycapSize,
};
pub const KeycapSize = struct {
    font_size: ui.FontSize.Input,
    /// Between a combo's caps and its + signs.
    gap: f32,
    cap_padding_x: f32,
    cap_padding_y: f32,
    combo_padding_x: f32,
    /// Between the combos, their "or"s and the field's buttons.
    combo_gap: f32,
};

/// How faces.show draws a portrait, in one size.
pub const Face = struct { box: Style, portrait: Style, ring: Style };

/// widgets.openScrollPane's looks: the pane, the pane with its scrollbar gutter, and the column inside it.
pub const ScrollPane = struct { pane: *const Style, scrolling: *const Style, content: *const Style };

fn faceSized(comptime size: f32, comptime radius: f32) Face {
    const box: Style = .{ .width = .fixed(size), .height = .fixed(size) };
    return .{
        .box = box,
        .portrait = box,
        .ring = box.with(.{ .position = .absolute, .offset = .{ 0, 0 }, .border_width = .all(1), .border_color = .{ .color = SUCCESS }, .radius = .{ .fixed = radius } }),
    };
}

fn keycapsSized(comptime size: KeycapSize) Keycaps {
    const combo: Style = .{
        .direction = .row,
        .@"align" = .center,
        .gap = size.gap,
        .height = .fixed(CONTROL_HEIGHT - 4),
        .padding = .xy(size.combo_padding_x, 0),
        .background = .transparent,
        .radius = .md,
    };
    const cap: Style = .{
        .padding = .xy(size.cap_padding_x, size.cap_padding_y),
        .background = .{ .color = SURFACE_ALT },
        .border_width = .edges(1, 1, 3, 1),
        .border_color = .{ .color = BORDER_STRONG },
        .radius = .md,
    };
    const text: Style = .{ .font_size = size.font_size, .foreground = .{ .color = TEXT } };
    const dim_text = text.with(.{ .foreground = .{ .color = MUTED } });
    return .{
        .combo = combo,
        .combo_lit = combo.with(.{ .background = .{ .color = SURFACE } }),
        .caps = .{
            .direction = .row,
            .@"align" = .center,
            .gap = size.gap,
            .padding = .all(0),
            .background = .transparent,
            .hover = &.{ .state_layer = 0 },
            .active = &.{ .state_layer = 0 },
        },
        .cap = cap,
        .cap_conflict = cap.with(.{ .background = .{ .color = ERROR_TINT }, .border_color = .{ .color = ERROR } }),
        .text = text,
        .modifier_text = dim_text,
        .conflict_text = text.with(.{ .foreground = .{ .color = ERROR } }),
        .plus = dim_text,
        .@"or" = dim_text,
        .size = size,
    };
}
