//! The detached Intel Panel's look: its range filter, distance pills, faded old reports and row sizes; no I/O.
const std = @import("std");
const geometry = @import("../util/geometry.zig");
const types = @import("../config/types.zig");
const list_look = @import("list_look.zig");
const palette = @import("../palette.zig");
const segmented = @import("segmented.zig");
const theme_mod = @import("theme.zig");
const color = @import("../util/color.zig");

const Rect = geometry.Rect;
const IntelRange = types.IntelRange;
const Theme = theme_mod.Theme;

pub const HEADER_TEXT = "Intel";
/// Before the range filter.
pub const RANGE_LABEL = "Within";
pub const CLEAR_TEXT = "clear";
/// Fits pillText's, filterText's and emptyText's longest results.
pub const TEXT_MAX = 48;
/// Between a row's pill, its text and its age.
pub const ROW_GAP: i32 = 9;
pub const PILL_MIN_WIDTH: i32 = 30;
pub const PILL_PADDING_X: i32 = 6;
/// Inside the clear tag.
pub const TAG_PADDING_X: i32 = 5;
/// A notice's lines past this many are left out.
pub const NOTICE_MAX_LINES = 5;
pub const NOTICE_PADDING: i32 = 8;
/// Between the notice's box and the panel's edges.
const NOTICE_MARGIN: i32 = 8;
/// Between the range label and the segments.
pub const LABEL_GAP: i32 = 8;
/// A report this old is drawn faded.
pub const OLD_AFTER_MS: u64 = 10 * std.time.ms_per_min;
const BAR_PADDING_Y: i32 = 8;
const NEAR_JUMPS = 1;
const MID_JUMPS = 5;
const NEAR_FILL_PERCENT = 20;
const MID_FILL_PERCENT = 16;
const CLEAR_FILL_PERCENT = 14;
/// How much of an old report's colour is left.
const OLD_PERCENT = 55;

const NEAR_TEXT: u32 = 0xFFFFB4A8;
const MID_TEXT: u32 = 0xFFF2E088;
const MID_BASE: u32 = palette.CAUTION;
const CLEAR_COLOR: u32 = 0xFF5EC98F;

/// The filter's segments, left to right.
pub const RANGE_ORDER = [_]IntelRange{ .one_jump, .five_jumps, .ten_jumps, .all };
pub const RANGE_COUNT = RANGE_ORDER.len;

/// A coloured label and what's behind it.
pub const Swatch = struct { text: u32, fill: u32 };

/// Where the range filter's parts sit.
pub const RangeLayout = struct {
    /// The segmented control's bar, round the segments.
    bar: Rect,
    /// In RANGE_ORDER.
    segments: [RANGE_COUNT]Rect,
    /// Below the bar's divider, where the rows start.
    bottom: i32,

    pub fn rangeAt(self: *const RangeLayout, x: i32, y: i32) ?IntelRange {
        for (self.segments, RANGE_ORDER) |segment, range| {
            if (segment.containsPoint(.{ .x = x, .y = y })) return range;
        }
        return null;
    }
};

/// A row grows with the font, and is never shorter than its pill needs.
pub fn rowHeight(theme: *const Theme, font_size: i32) i32 {
    return @max(theme.rows.pill_height + theme.rows.pill_margin, list_look.rowHeight(theme, font_size));
}

/// `label_widths` are in RANGE_ORDER; `left` is the control's left edge, and `top` is where the strip it sits in starts.
pub fn layOutRange(label_widths: [RANGE_COUNT]i32, left: i32, top: i32) RangeLayout {
    var layout: RangeLayout = undefined;
    var widths: [RANGE_COUNT]i32 = undefined;
    for (label_widths, &widths) |label_width, *width| width.* = segmented.buttonWidth(label_width);
    const bar_top = top + BAR_PADDING_Y;
    layout.bar = .fromSized(.{
        .left = left,
        .top = bar_top,
        .width = segmented.barWidth(&widths, segmented.GAP, 0),
        .height = palette.CONTROL_HEIGHT,
    });
    segmented.placeButtons(layout.bar, &widths, segmented.GAP, null, 0, &layout.segments);
    layout.bottom = layout.bar.bottom + BAR_PADDING_Y + 1;
    return layout;
}

pub fn rangeLabel(range: IntelRange) []const u8 {
    return switch (range) {
        .one_jump => "1j",
        .five_jumps => "5j",
        .ten_jumps => "10j",
        .all => "All",
    };
}

/// A report `jumps` away shows in `range`; one no client can reach shows only in All.
pub fn isWithin(range: IntelRange, jumps: ?u8) bool {
    const limit: u8 = switch (range) {
        .one_jump => 1,
        .five_jumps => 5,
        .ten_jumps => 10,
        .all => return true,
    };
    const distance = jumps orelse return false;
    return distance <= limit;
}

/// E.g. "3j"; "-" when no client can reach it.
pub fn pillText(buffer: *[TEXT_MAX]u8, jumps: ?u8) []const u8 {
    const distance = jumps orelse return "-";
    return std.mem.print(buffer, "{d}j", .{distance}) catch unreachable;
}

/// Red while a jump or less, yellow within a few, quiet past that.
pub fn pillSwatch(theme: *const Theme, jumps: ?u8) Swatch {
    const colors = &theme.colors;
    const quiet: Swatch = .{ .text = colors.muted, .fill = colors.tag };
    const distance = jumps orelse return quiet;
    if (distance <= NEAR_JUMPS) return .{ .text = NEAR_TEXT, .fill = color.mix(palette.ERROR, colors.background, NEAR_FILL_PERCENT) };
    if (distance <= MID_JUMPS) return .{ .text = MID_TEXT, .fill = color.mix(MID_BASE, colors.background, MID_FILL_PERCENT) };
    return quiet;
}

pub fn clearSwatch(theme: *const Theme) Swatch {
    return .{ .text = CLEAR_COLOR, .fill = color.mix(CLEAR_COLOR, theme.colors.background, CLEAR_FILL_PERCENT) };
}

/// `argb` as an old report draws it.
pub fn faded(theme: *const Theme, argb: u32, is_old: bool) u32 {
    return if (is_old) color.mix(argb, theme.colors.background, OLD_PERCENT) else argb;
}

/// How many of the reports the filter shows, at the bar's right.
pub fn filterText(buffer: *[TEXT_MAX]u8, shown_count: usize, total_count: usize) []const u8 {
    return std.mem.print(buffer, "{d} of {d}", .{ shown_count, total_count }) catch unreachable;
}

/// In place of the rows, when the filter leaves none.
pub fn emptyText(buffer: *[TEXT_MAX]u8, range: IntelRange) []const u8 {
    return std.mem.print(buffer, "Nothing reported within {s}", .{rangeLabel(range)}) catch unreachable;
}

/// A notice's box, along the bottom of a panel `panel` in size.
pub fn noticeBox(panel: geometry.Size, line_count: i32, line_height: i32) Rect {
    const bottom = panel.height - NOTICE_MARGIN;
    return .{
        .left = NOTICE_MARGIN,
        .top = bottom - line_count * line_height - 2 * NOTICE_PADDING,
        .right = panel.width - NOTICE_MARGIN,
        .bottom = bottom,
    };
}

/// How wide a line of the notice can be.
pub fn noticeTextWidth(panel_width: i32) i32 {
    return panel_width - 2 * (NOTICE_MARGIN + NOTICE_PADDING);
}

const testing = std.testing;
const TEST_THEME = theme_mod.chosen(.eve_maj);

test "isWithin keeps reports at the limit and drops unreachable ones unless showing all" {
    try testing.expect(isWithin(.five_jumps, 5));
    try testing.expect(!isWithin(.five_jumps, 6));
    try testing.expect(!isWithin(.ten_jumps, null));
    try testing.expect(isWithin(.all, null));
}

test "pillSwatch is loudest close by" {
    try testing.expectEqual(NEAR_TEXT, pillSwatch(TEST_THEME, 1).text);
    try testing.expectEqual(MID_TEXT, pillSwatch(TEST_THEME, 4).text);
    try testing.expectEqual(palette.MUTED, pillSwatch(TEST_THEME, 12).text);
    try testing.expectEqual(palette.MUTED, pillSwatch(TEST_THEME, null).text);
}

test "a row is never shorter than its pill needs" {
    try testing.expectEqual(28, rowHeight(TEST_THEME, 8));
    try testing.expectEqual(15, rowHeight(theme_mod.chosen(.eve), 12));
}

test "pillText counts jumps and marks an unreachable report" {
    var buffer: [TEXT_MAX]u8 = undefined;
    try testing.expectEqualStrings("3j", pillText(&buffer, 3));
    try testing.expectEqualStrings("-", pillText(&buffer, null));
}

test "layOutRange puts the segments side by side inside their bar" {
    const layout = layOutRange(@splat(20), 50, 34);
    try testing.expect(layout.segments[0].left > layout.bar.left);
    try testing.expect(layout.segments[RANGE_COUNT - 1].right < layout.bar.right);
    try testing.expect(layout.segments[1].left > layout.segments[0].right);
    try testing.expectEqual(.five_jumps, layout.rangeAt(layout.segments[1].left, layout.segments[1].top));
    try testing.expectEqual(null, layout.rangeAt(layout.segments[0].right, layout.segments[0].top));
    try testing.expect(layout.bottom > layout.bar.bottom);
}

test "an old report fades and a new one keeps its colour" {
    try testing.expectEqual(palette.TEXT, faded(TEST_THEME, palette.TEXT, false));
    try testing.expect(faded(TEST_THEME, palette.TEXT, true) != palette.TEXT);
}

test "a notice's box grows upward from the panel's bottom, and holds the width its lines wrap to" {
    const one = noticeBox(.{ .width = 340, .height = 300 }, 1, 14);
    const two = noticeBox(.{ .width = 340, .height = 300 }, 2, 14);
    try testing.expectEqual(one.bottom, two.bottom);
    try testing.expectEqual(one.top - 14, two.top);
    try testing.expectEqual(noticeTextWidth(340), one.width() - 2 * NOTICE_PADDING);
}
