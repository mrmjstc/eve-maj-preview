//! Draws and measures the Map Panel's legend card, one section per legend.
const std = @import("std");
const overlay_bitmap = @import("../../platform/overlay_bitmap.zig");
const geometry = @import("../../util/geometry.zig");
const panel_chrome = @import("../panel_chrome.zig");
const look = @import("look.zig");
const text_mod = @import("text.zig");

const OverlayBitmap = overlay_bitmap.OverlayBitmap;
const Rect = geometry.Rect;
const Writer = panel_chrome.Writer;

/// Each legend as a section of one card, in the map's bottom left and above `avoid` where it would cover it.
pub fn drawLegends(bitmap: *const OverlayBitmap, writer: *Writer, legends: []const text_mod.Legend, areas: look.Areas, text: panel_chrome.Text, avoid: Rect) void {
    const card = legendBox(writer, legends, areas, text, avoid) orelse return;
    const row_height = text.name_height + look.LEGEND_ROW_GAP;
    look.drawCard(bitmap.canvas(), writer.theme, card);
    var y = card.top;
    for (legends, 0..) |*legend, index| {
        if (index > 0) look.drawLegendDivider(bitmap.canvas(), writer.theme, card, y);
        drawLegendSection(bitmap, writer, legend, text, card, y, row_height);
        y += legendHeight(legend, text, row_height);
    }
}

/// Bottom left, above `avoid` where they'd meet; null without legends, without room, or once `avoid` takes the bottom left itself.
pub fn legendBox(writer: *Writer, legends: []const text_mod.Legend, areas: look.Areas, text: panel_chrome.Text, avoid: Rect) ?Rect {
    const row_height = text.name_height + look.LEGEND_ROW_GAP;
    var box_height: i32 = 0;
    for (legends) |*legend| box_height += legendHeight(legend, text, row_height);
    const box_width = cardWidth(writer, legends, text);
    const area = areas.body;
    const left = area.left + look.CARD_MARGIN;
    // A narrow window's toggle bar takes the corner, and stacking the legends above it would cover the map.
    if (avoid.left <= left) return null;
    var top = area.bottom - look.CARD_MARGIN - box_height;
    if (left + box_width > avoid.left and top + box_height > avoid.top) top = @min(top, avoid.top - look.CARD_GAP - box_height);
    if (legends.len == 0 or top < area.top or left + box_width > area.right) return null;
    return .fromSized(.{ .left = left, .top = top, .width = box_width, .height = box_height });
}

/// The widest legend and the card's padding; leaves `writer` holding the name font.
pub fn cardWidth(writer: *Writer, legends: []const text_mod.Legend, text: panel_chrome.Text) i32 {
    var content_width: i32 = 0;
    for (legends) |*legend| content_width = @max(content_width, legendWidth(writer, legend, text));
    writer.select(text.name_font);
    return content_width + 2 * look.LEGEND_PADDING_X;
}

/// Its uppercase heading, its ramp, then its rows: a swatch, a name, and any value flush right.
fn drawLegendSection(bitmap: *const OverlayBitmap, writer: *Writer, legend: *const text_mod.Legend, text: panel_chrome.Text, card: Rect, top: i32, row_height: i32) void {
    const canvas = bitmap.canvas();
    const left = card.left + look.LEGEND_PADDING_X;
    const right = card.right - look.LEGEND_PADDING_X;
    var y = top + look.LEGEND_PADDING_Y;

    var heading_buffer: [panel_chrome.MAX_TEXT_LENGTH]u8 = undefined;
    writer.select(text.small_font);
    writer.drawSpaced(headingText(&heading_buffer, legend), left, y, writer.theme.colors.muted, look.LEGEND_HEADING_SPACING);
    y += text.small_height + look.LEGEND_HEADING_GAP;

    writer.select(text.name_font);
    if (legend.ramp_count > 0) {
        const low_width = writer.width(legend.ramp_low.slice());
        writer.draw(legend.ramp_low.slice(), left, y, writer.theme.colors.muted);
        look.drawRamp(canvas, left + low_width + look.LEGEND_SWATCH_GAP, y, text.name_height, legend.rampSlice());
        writer.draw(legend.ramp_high.slice(), left + low_width + 2 * look.LEGEND_SWATCH_GAP + look.LEGEND_RAMP_WIDTH, y, writer.theme.colors.muted);
        y += row_height;
    }
    for (legend.rows[0..legend.row_count]) |*row| {
        look.drawLegendSwatch(canvas, writer.theme, left, y, text.name_height, row.swatch, row.is_area);
        const name_left = left + look.LEGEND_SWATCH_SIZE + look.LEGEND_SWATCH_GAP;
        var name_right = right;
        if (row.value.length > 0) {
            const value_width = writer.width(row.value.slice());
            writer.draw(row.value.slice(), right - value_width, y, writer.theme.colors.muted);
            name_right = right - value_width - look.LEGEND_VALUE_GAP;
        }
        _ = writer.drawFitted(row.text.slice(), name_left, y, writer.theme.colors.text, name_right - name_left);
        y += row_height;
    }
}

/// Leaves `writer` holding the name font.
fn legendWidth(writer: *Writer, legend: *const text_mod.Legend, text: panel_chrome.Text) i32 {
    var heading_buffer: [panel_chrome.MAX_TEXT_LENGTH]u8 = undefined;
    writer.select(text.small_font);
    var width = writer.spacedWidth(headingText(&heading_buffer, legend), look.LEGEND_HEADING_SPACING);

    writer.select(text.name_font);
    if (legend.ramp_count > 0) {
        const ramp_width = writer.width(legend.ramp_low.slice()) + writer.width(legend.ramp_high.slice()) + look.LEGEND_RAMP_WIDTH + 2 * look.LEGEND_SWATCH_GAP;
        width = @max(width, ramp_width);
    }
    for (legend.rows[0..legend.row_count]) |*row| {
        var row_width = look.LEGEND_SWATCH_SIZE + look.LEGEND_SWATCH_GAP + writer.width(row.text.slice());
        if (row.value.length > 0) row_width += look.LEGEND_VALUE_GAP + writer.width(row.value.slice());
        width = @max(width, row_width);
    }
    return width;
}

fn legendHeight(legend: *const text_mod.Legend, text: panel_chrome.Text, row_height: i32) i32 {
    const line_count: i32 = @as(i32, @intFromBool(legend.ramp_count > 0)) + @as(i32, @intCast(legend.row_count));
    const lines_height = if (line_count > 0) line_count * row_height - look.LEGEND_ROW_GAP else 0;
    return 2 * look.LEGEND_PADDING_Y + text.small_height + look.LEGEND_HEADING_GAP + lines_height;
}

/// The legend's title in capitals, as the dialog's small headings are; borrows from `buffer`.
fn headingText(buffer: *[panel_chrome.MAX_TEXT_LENGTH]u8, legend: *const text_mod.Legend) []const u8 {
    const title = legend.title.slice();
    const length = @min(title.len, buffer.len);
    return std.ascii.upperString(buffer[0..length], title[0..length]);
}
