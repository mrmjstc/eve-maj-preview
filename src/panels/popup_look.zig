//! Where the boxes panels draw over themselves go, and how they look: tooltips, menus and their submenus; no I/O.
const std = @import("std");
const geometry = @import("../util/geometry.zig");
const glyphs = @import("glyphs.zig");
const theme_mod = @import("theme.zig");
const fixed_text = @import("../util/fixed_text.zig");
const pixel_buffer = @import("../util/pixel_buffer.zig");

const Rect = geometry.Rect;
const FixedText = fixed_text.FixedText;
const Ink = theme_mod.Ink;
const Theme = theme_mod.Theme;

/// Around a tooltip's text, and how far it keeps from what it describes.
pub const TOOLTIP_PADDING: i32 = 6;
/// Between a list's row edges and its text.
pub const POPUP_TEXT_INSET: i32 = 7;
/// For a submenu's arrow, at a menu row's right, kept on every row of a list with one so the values line up.
pub const MENU_ARROW_ROOM: i32 = 12;
/// Between a menu row's parts: its check, text, value and arrow.
pub const MENU_PART_GAP: i32 = 8;
/// Before a title's value, as before a tooltip's aside.
pub const MENU_TITLE_VALUE_GAP: i32 = 16;
/// Where a submenu arrow's point sits across its glyph.
const ARROW_TIP: i32 = 10;
/// How far a submenu lies over its parent, as Windows 11's do; less than a menu's padding, so the parent's rows stay clear.
const SUBMENU_OVERLAP: i32 = 4;
/// Between a row's parts, e.g. a search result's name, security and region.
pub const POPUP_PART_GAP = "  ";

/// The text of a notice that something failed; a red of its own, as intel's on the map is the user's to change.
pub const NOTICE_FAILURE: u32 = 0xFFFF4B3E;

/// A stretch of a row's text in its own colour, as byte offsets into it; a list's accents line up, flush right.
pub const Accent = struct {
    start: usize,
    end: usize,
    color: u32,
};

pub const RowRole = enum {
    item,
    /// A section's label rather than something to press: small and muted.
    heading,
    /// What the menu is about, like a tooltip's title: its own font, with its accent and value.
    title,
};

pub const PopupRow = struct {
    text: FixedText,
    color: Ink = .text,
    /// In a menu row, the text's last stretch, set a gap after the rest.
    accent: ?Accent = null,
    /// A menu row's, flush right in the small font; empty for none.
    value: FixedText = .{},
    /// A menu row's icon, in the check mark's column and its text's colour.
    glyph: ?glyphs.Glyph = null,
    is_checked: bool = false,
    role: RowRole = .item,
    has_submenu: bool = false,
    has_rule_below: bool = false,

    /// What its pixels depend on, for a render signature.
    pub fn hash(self: *const PopupRow, hasher: *std.hash.Wyhash) void {
        // The lengths keep a text apart from the value after it.
        std.hash.autoHash(hasher, .{ self.text.length, self.value.length, self.color, self.accent, self.glyph, self.is_checked, self.role, self.has_submenu, self.has_rule_below });
        hasher.update(self.text.slice());
        hasher.update(self.value.slice());
    }
};

/// Which of a popup's first 32 rows have a rule below them; no menu has one further down.
pub const GroupEnds = std.bit_set.Static(32);

/// The size of a popup's rows, and what goes round and between them.
pub const RowSizes = struct {
    count: usize,
    width: i32,
    /// Above zero.
    height: i32,
    /// From the popup's edge to its rows.
    padding: i32,
    /// Between two groups.
    group_gap: i32 = 0,
    group_ends: GroupEnds = .empty,

    /// Rows `first` up to `end`, which share a column, and the gaps between them.
    fn heightOf(self: *const RowSizes, first: usize, end: usize) i32 {
        var height: i32 = 0;
        for (first..end) |index| {
            height += self.height;
            if (index + 1 < end and index < GroupEnds.bit_length and self.group_ends.isSet(index)) height += self.group_gap;
        }
        return height;
    }

    fn tallestColumn(self: *const RowSizes, rows_per_column: usize) i32 {
        var tallest: i32 = 0;
        var first: usize = 0;
        while (first < self.count) : (first += rows_per_column) tallest = @max(tallest, self.heightOf(first, @min(self.count, first + rows_per_column)));
        return tallest;
    }
};

/// Rows over a panel, running on into more columns if the area is too short.
pub const PopupGrid = struct {
    box: Rect,
    rows: RowSizes,
    rows_per_column: usize,

    /// Beside `x`,`y`, like a tooltip.
    pub fn init(area: Rect, x: i32, y: i32, rows: RowSizes) PopupGrid {
        const shape = popupShape(area, &rows);
        return .{ .box = tooltipBox(area, x, y, shape.width, shape.height), .rows = rows, .rows_per_column = shape.rows_per_column };
    }

    /// Over `parent`'s right edge while there's room, else its left, with its first row at `row_top`.
    pub fn beside(area: Rect, parent: Rect, row_top: i32, rows: RowSizes) PopupGrid {
        const shape = popupShape(area, &rows);
        const right_left = parent.right - SUBMENU_OVERLAP;
        const wanted_left = if (right_left + shape.width <= area.right) right_left else parent.left + SUBMENU_OVERLAP - shape.width;
        const left = std.math.clamp(wanted_left, area.left, @max(area.left, area.right - shape.width));
        const top = std.math.clamp(row_top - rows.padding, area.top, @max(area.top, area.bottom - shape.height));
        return .{
            .box = .fromSized(.{ .left = left, .top = top, .width = shape.width, .height = shape.height }),
            .rows = rows,
            .rows_per_column = shape.rows_per_column,
        };
    }

    pub fn cell(self: *const PopupGrid, index: usize) Rect {
        const rows = &self.rows;
        const column = index / self.rows_per_column;
        const bottom = self.box.top + rows.padding + rows.heightOf(column * self.rows_per_column, index + 1);
        return .fromSized(.{
            .left = self.box.left + rows.padding + @as(i32, @intCast(column)) * rows.width,
            .top = bottom - rows.height,
            .width = rows.width,
            .height = rows.height,
        });
    }

    /// For the rule below row `index`, halfway down the gap after it; null at a column's end, which has no gap.
    pub fn ruleTop(self: *const PopupGrid, index: usize) ?i32 {
        const gap = self.rows.group_gap;
        // Groups without a gap run their rule along the row's own last line.
        if (gap == 0) return self.cell(index).bottom - 1;
        if ((index + 1) % self.rows_per_column == 0 or index + 1 == self.rows.count) return null;
        return self.cell(index).bottom + @divTrunc(gap - 1, 2);
    }

    /// Searched linearly, so it agrees with `cell`.
    pub fn rowAt(self: *const PopupGrid, x: i32, y: i32) ?usize {
        for (0..self.rows.count) |index| {
            if (self.cell(index).containsPoint(.{ .x = x, .y = y })) return index;
        }
        return null;
    }
};

const PopupShape = struct {
    rows_per_column: usize,
    width: i32,
    height: i32,
};

/// From a popup's top left corner to a `.title` row's text in a font `name_height` tall; a detailed tooltip's title sits there too.
pub fn titleInset(theme: *const Theme, name_height: i32) geometry.Point {
    const menus = &theme.menus;
    return .{ .x = menus.padding + menus.bare_text_left, .y = menus.padding + @divTrunc(menus.row_height - name_height, 2) };
}

/// Beside `x`,`y` while there's room, else on the other side; always inside `area`.
pub fn tooltipBox(area: Rect, x: i32, y: i32, width: i32, height: i32) Rect {
    const beside = x + TOOLTIP_PADDING * 2 + width;
    const left = if (beside <= area.right) x + TOOLTIP_PADDING * 2 else x - TOOLTIP_PADDING * 2 - width;
    const below = y + TOOLTIP_PADDING + height;
    const top = if (below <= area.bottom) y + TOOLTIP_PADDING else y - TOOLTIP_PADDING - height;
    const clamped_left = std.math.clamp(left, area.left, @max(area.left, area.right - width));
    const clamped_top = std.math.clamp(top, area.top, @max(area.top, area.bottom - height));
    return .fromSized(.{ .left = clamped_left, .top = clamped_top, .width = width, .height = height });
}

/// A box with a one-pixel border, as the dialog draws its tooltips, menus and cards.
pub fn drawBorderedBox(canvas: pixel_buffer.Canvas, box: Rect, radius: usize, fill: u32, border: u32) void {
    if (box.width() < 2 or box.height() < 2) return;
    pixel_buffer.fillRoundedBox(canvas, box, radius, border);
    pixel_buffer.fillRoundedBox(canvas, box.inset(1), radius -| 1, fill);
}

/// A menu's or tooltip's box, as the dialog draws both.
pub fn drawPopupBox(canvas: pixel_buffer.Canvas, theme: *const Theme, box: Rect) void {
    drawBorderedBox(canvas, box, theme.radius, theme.menus.fill, theme.menus.border);
}

/// Behind a menu's row under the cursor.
pub fn drawLitRow(canvas: pixel_buffer.Canvas, theme: *const Theme, row: Rect, fill: u32) void {
    var lit = row;
    lit.left += theme.menus.lit_inset;
    lit.top += theme.menus.lit_inset;
    pixel_buffer.fillRoundedBox(canvas, lit, theme.radius, fill);
}

/// A tick filling the check mark's column from `left`, around `y`.
pub fn drawCheck(canvas: pixel_buffer.Canvas, left: i32, y: i32, check_color: u32) void {
    glyphs.draw(canvas, .check, left, y - @divTrunc(glyphs.SIZE, 2), check_color);
}

/// An arrow with its point at `right`,`y`.
pub fn drawSubmenuArrow(canvas: pixel_buffer.Canvas, theme: *const Theme, right: i32, y: i32) void {
    glyphs.draw(canvas, theme.glyphs.submenu, right - ARROW_TIP, y - @divTrunc(glyphs.SIZE, 2), theme.menus.muted);
}

fn popupShape(area: Rect, rows: *const RowSizes) PopupShape {
    const room = area.height() - 2 * rows.padding;
    var rows_per_column = @max(1, rows.count);
    while (rows_per_column > 1 and rows.tallestColumn(rows_per_column) > room) rows_per_column -= 1;
    const column_count = (@max(1, rows.count) - 1) / rows_per_column + 1;
    return .{
        .rows_per_column = rows_per_column,
        .width = @as(i32, @intCast(column_count)) * rows.width + 2 * rows.padding,
        .height = @max(rows.height, rows.tallestColumn(rows_per_column)) + 2 * rows.padding,
    };
}

const testing = std.testing;

const TEST_AREA: Rect = .{ .left = 0, .top = 20, .right = 760, .bottom = 530 };

fn testRows(count: usize) RowSizes {
    return .{ .count = count, .width = 120, .height = 20, .padding = 6 };
}

test "a popup too tall for its area runs on into another column" {
    const grid: PopupGrid = .init(.{ .left = 0, .top = 0, .right = 400, .bottom = 100 }, 10, 10, testRows(12));
    try testing.expectEqual(4, grid.rows_per_column);
    for (0..12) |index| {
        const box = grid.cell(index);
        try testing.expectEqual(index, grid.rowAt(box.left, box.top));
    }
    try testing.expectEqual(grid.cell(0).top, grid.cell(4).top);
    try testing.expect(grid.cell(4).left > grid.cell(0).left);
}

test "a gap keeps two groups apart, with their rule halfway down it" {
    var rows = testRows(3);
    rows.group_gap = 12;
    rows.group_ends.set(0);
    const grid: PopupGrid = .init(TEST_AREA, 100, 100, rows);
    try testing.expectEqual(3 * 20 + 12 + 2 * 6, grid.box.height());
    try testing.expectEqual(grid.cell(0).bottom + 12, grid.cell(1).top);
    try testing.expectEqual(grid.cell(1).bottom, grid.cell(2).top);
    try testing.expectEqual(grid.cell(0).bottom + 5, grid.ruleTop(0));
    try testing.expectEqual(null, grid.rowAt(grid.cell(0).left, grid.cell(0).bottom + 5));
}

test "a group that ends its column gets no gap or rule" {
    var rows = testRows(4);
    rows.group_gap = 12;
    rows.group_ends.set(1);
    const grid: PopupGrid = .init(.{ .left = 0, .top = 0, .right = 400, .bottom = 60 }, 10, 10, rows);
    try testing.expectEqual(2, grid.rows_per_column);
    try testing.expectEqual(2 * 20 + 2 * 6, grid.box.height());
    try testing.expectEqual(null, grid.ruleTop(1));
}

test "without a gap, a rule runs along its row's last line" {
    var rows = testRows(2);
    rows.group_ends.set(0);
    const grid: PopupGrid = .init(TEST_AREA, 100, 100, rows);
    try testing.expectEqual(grid.cell(0).bottom - 1, grid.ruleTop(0));
}

test "a popup finds no row outside itself" {
    const grid: PopupGrid = .init(TEST_AREA, 100, 100, testRows(3));
    try testing.expectEqual(null, grid.rowAt(0, 0));
}

test "a submenu opens over its parent's right edge, level with the row" {
    const parent: Rect = .{ .left = 100, .top = 100, .right = 220, .bottom = 200 };
    const grid: PopupGrid = .beside(TEST_AREA, parent, 150, testRows(3));
    try testing.expectEqual(parent.right - SUBMENU_OVERLAP, grid.box.left);
    try testing.expectEqual(150, grid.cell(0).top);
}

test "a submenu with no room on the right opens on the left, and stays inside the area" {
    const parent: Rect = .{ .left = 600, .top = 480, .right = 720, .bottom = 525 };
    const grid: PopupGrid = .beside(TEST_AREA, parent, 500, testRows(4));
    try testing.expectEqual(parent.left + SUBMENU_OVERLAP, grid.box.right);
    try testing.expect(grid.box.bottom <= TEST_AREA.bottom);
}

test "tooltipBox stays inside the area, flipping away from the edges" {
    const left_side = tooltipBox(TEST_AREA, 100, 100, 200, 80);
    try testing.expect(left_side.left > 100);
    const right_side = tooltipBox(TEST_AREA, 750, 520, 200, 80);
    try testing.expect(right_side.right <= TEST_AREA.right);
    try testing.expect(right_side.bottom <= TEST_AREA.bottom);
    try testing.expect(right_side.left >= TEST_AREA.left);
}
