//! Draws the rows history_look.build works out, for the History Panel and the map's Intel card, and the intel lists' distance headings.
const std = @import("std");
const clock = @import("../platform/clock.zig");
const text_mod = @import("../platform/text.zig");
const geometry = @import("../util/geometry.zig");
const notifications_mod = @import("../config/notifications.zig");
const notification = @import("../notifications/notification.zig");
const history = @import("../notifications/history.zig");
const universe = @import("../map/universe.zig");
const glyphs = @import("glyphs.zig");
const history_look = @import("history_look.zig");
const intel_groups = @import("intel_groups.zig");
const list_look = @import("list_look.zig");
const panel_chrome = @import("panel_chrome.zig");
const panel_look = @import("panel_look.zig");
const theme_mod = @import("theme.zig");
const pixel_buffer = @import("../util/pixel_buffer.zig");

const Rect = geometry.Rect;
const Row = history_look.Row;
const Names = history_look.Names;
const Canvas = pixel_buffer.Canvas;
const Font = text_mod.Font;
const Theme = theme_mod.Theme;
const Writer = panel_chrome.Writer;

pub const INTEL_EMPTY_TEXT = "No intel yet";
/// Granularity of the timestamp text baked into the render signature, so it doesn't redraw every scan tick.
const TIMESTAMP_BUCKET_MS: u64 = 15_000;

/// Where a two-line row is drawn, from its top-left text corner to `right`.
pub const StackedArea = struct {
    left: i32,
    top: i32,
    right: i32,
    line_gap: i32,
    shows_timestamp: bool,
    /// When off, the first line takes the name colour rather than the lead's.
    shows_leads: bool,

    pub fn width(self: StackedArea) i32 {
        return self.right - self.left;
    }
};

/// A History Panel row's fonts, and the heights of the lines they draw.
pub const HistoryText = struct {
    name_font: Font,
    message_font: Font,
    small_font: Font,
    name_height: i32,
    small_height: i32,
};

/// Where an expanded row's names break onto lines.
pub const NameLines = struct {
    /// Byte ranges into Names.text(), start then end.
    spans: [history_look.MAX_NAME_LINES][2]usize = undefined,
    count: usize = 0,
};

/// Where a History row is drawn and the state it shows.
pub const HistoryPlace = struct {
    /// The whole row, across the panel.
    box: Rect,
    /// The first line's height, the same as a folded row's.
    line_height: i32,
    is_new: bool,
    is_hovered: bool,
    shows_timestamp: bool,
    /// A merged row's characters; null for one entry.
    names: ?*const Names = null,
    /// Set while expanded.
    name_lines: ?NameLines = null,
};

/// Where drawDistanceHeadings draws.
pub const HeadingArea = struct {
    left: i32,
    right: i32,
    /// How far the list is scrolled.
    offset: i32,
    rule_color: u32,
};

/// What an entry's row shows that its history's revision doesn't cover, for a render signature; `now` is null without timestamps.
pub fn hashEntry(hasher: *std.hash.Wyhash, theme: *const Theme, entry: *const history.Entry, notifications: *const notifications_mod.Notifications, now: ?clock.Ticks) void {
    const message_color = messageColor(theme, notifications, entry);
    hasher.update(std.mem.asBytes(&message_color));
    const hashed_at = now orelse return;
    const bucket = hashed_at.elapsedSince(entry.timestamp) / TIMESTAMP_BUCKET_MS;
    hasher.update(std.mem.asBytes(&bucket));
}

/// The row's lead, else its system, over the rest of its message, with its distance, any merged count and its age on the first line.
pub fn drawStacked(writer: *Writer, text: panel_chrome.Text, entries: []const history.Entry, row: Row, notifications: *const notifications_mod.Notifications, area: StackedArea, now: clock.Ticks) void {
    const entry = &entries[row.first_index];
    var message = entry.text();
    var heading: []const u8 = message;
    var heading_color = writer.theme.colors.text;
    var distance: []const u8 = "";
    if (entry.lead) |lead| {
        heading = message[0..lead.length];
        if (area.shows_leads) heading_color = lead.color;
        const after_system = history_look.splitAfterSystem(message[lead.length..]);
        distance = after_system.distance;
        message = after_system.message;
    } else if (entry.system) |system| {
        heading = universe.systemName(system);
    } else {
        message = "";
    }

    var heading_right = area.right;
    writer.select(text.small_font);
    const small_top = area.top + @divTrunc(text.name_height - text.small_height, 2);
    if (area.shows_timestamp) {
        var time_buffer: [panel_look.TIME_TEXT_MAX]u8 = undefined;
        drawMutedBefore(writer, panel_look.relativeTime(&time_buffer, now.elapsedSince(entry.timestamp)), area.left, &heading_right, small_top);
    }
    if (row.count > 1) {
        var count_buffer: [history_look.COUNT_TEXT_MAX]u8 = undefined;
        drawMutedBefore(writer, history_look.mergedText(&count_buffer, row.count), area.left, &heading_right, small_top);
    }

    writer.select(text.name_font);
    const heading_width = writer.drawFitted(heading, area.left, area.top, heading_color, heading_right - area.left);
    if (distance.len > 0) {
        const distance_left = area.left + heading_width + history_look.TEXT_GAP;
        writer.select(text.small_font);
        _ = writer.drawFitted(distance, distance_left, small_top, writer.theme.colors.muted, heading_right - distance_left);
        writer.select(text.name_font);
    }
    if (message.len == 0) return;
    _ = writer.drawFitted(message, area.left, area.top + text.name_height + area.line_gap, messageColor(writer.theme, notifications, entry), area.width());
}

/// Breaks after a name's comma where the line would pass `width`; the small font must be selected.
pub fn wrapNames(writer: *Writer, names: []const u8, width: i32) NameLines {
    var lines: NameLines = .{};
    var start: usize = 0;
    while (start < names.len and lines.count < history_look.MAX_NAME_LINES) {
        var end = names.len;
        const is_last_line = lines.count + 1 == history_look.MAX_NAME_LINES;
        if (!is_last_line and writer.width(names[start..]) > width) {
            end = start;
            var search = start;
            while (std.mem.findPos(u8, names, search, ", ")) |separator| {
                if (writer.width(names[start .. separator + 1]) > width) break;
                end = separator + 1;
                search = separator + 2;
            }
            // A name too long for a line by itself takes the line, cut short.
            if (end == start) end = if (std.mem.findPos(u8, names, start, ", ")) |separator| separator + 1 else names.len;
        }
        lines.spans[lines.count] = .{ start, end };
        lines.count += 1;
        start = end;
        while (start < names.len and names[start] == ' ') start += 1;
    }
    return lines;
}

/// A row `line_height` tall, plus `name_line_count` lines of names under it.
pub fn historyRowHeight(line_height: i32, small_height: i32, name_line_count: usize) i32 {
    if (name_line_count == 0) return line_height;
    return line_height + @as(i32, @intCast(name_line_count)) * (small_height + history_look.NAME_LINE_GAP) + history_look.NAMES_PADDING_BOTTOM;
}

/// Its category's glyph, who it's from, its message, a merged row's count and its age, then an expanded row's names.
pub fn drawHistoryRow(canvas: Canvas, writer: *Writer, text: HistoryText, entries: []const history.Entry, row: Row, notifications: *const notifications_mod.Notifications, place: HistoryPlace, now: clock.Ticks) void {
    const entry = &entries[row.first_index];
    const theme = writer.theme;
    const row_box = place.box;
    if (place.is_hovered) pixel_buffer.fillBox(canvas, list_look.rowFill(theme, row_box), theme.colors.row_hover);

    const category = notification.categoryOf(entry.notification_type);
    const left = row_box.left + theme.rows.padding_x;
    const right = row_box.right - theme.rows.padding_x;
    const tile_size = theme.rows.tile_size;
    const tile_top = row_box.top + @divTrunc(place.line_height - tile_size, 2);
    if (theme.rows.has_tile_fill) pixel_buffer.fillRoundedBox(canvas, .fromSized(.{
        .left = left,
        .top = tile_top,
        .width = tile_size,
        .height = tile_size,
    }), theme.radius, history_look.tileColor(theme, category));
    const glyph_inset = @divTrunc(tile_size - history_look.TILE_GLYPH_SIZE, 2);
    glyphs.drawSized(canvas, history_look.categoryGlyph(category), history_look.TILE_GLYPH_SIZE, left + glyph_inset, tile_top + glyph_inset, history_look.categoryColor(theme, category));

    const text_left = left + tile_size + theme.rows.tile_gap;
    const small_y = row_box.top + @divTrunc(place.line_height - text.small_height, 2);
    writer.select(text.small_font);
    var message_right = right;
    if (place.shows_timestamp) {
        var time_buffer: [panel_look.TIME_TEXT_MAX]u8 = undefined;
        drawMutedBefore(writer, panel_look.relativeTime(&time_buffer, now.elapsedSince(entry.timestamp)), text_left, &message_right, small_y);
    }
    var merged_buffer: [history_look.COUNT_TEXT_MAX]u8 = undefined;
    const merged = if (row.count > 1) history_look.mergedText(&merged_buffer, row.count) else "";
    const merged_width = if (merged.len > 0) writer.width(merged) + 2 * history_look.MERGED_PADDING_X + history_look.TEXT_GAP else 0;

    const y = row_box.top + @divTrunc(place.line_height - text.name_height, 2);
    var who_buffer: [history_look.COUNT_TEXT_MAX]u8 = undefined;
    const is_crowd = if (place.names) |names| names.count > 1 else false;
    const who = if (place.names) |names| (if (is_crowd) history_look.clientsText(&who_buffer, names.count) else names.only) else entry.characterName();
    const plain_name_color = if (place.is_new) theme.colors.active_name else theme.colors.text;
    const name_color = if (is_crowd) plain_name_color else entry.character_color orelse plain_name_color;
    const name_max = @divTrunc(@max(0, message_right - merged_width - text_left) * history_look.NAME_MAX_PERCENT, 100);
    writer.select(text.name_font);
    var x = text_left + writer.drawFitted(who, text_left, y, name_color, name_max) + theme.rows.message_gap;

    writer.select(text.message_font);
    const message_end = message_right - merged_width;
    var message = entry.text();
    if (entry.lead) |lead| {
        x += writer.drawFitted(message[0..lead.length], x, y, lead.color, message_end - x);
        message = message[lead.length..];
    }
    if (x < message_end) x += writer.drawFitted(message, x, y, messageColor(theme, notifications, entry), message_end - x);

    if (merged.len > 0) {
        writer.select(text.small_font);
        const pill_left = @min(x, message_end) + history_look.TEXT_GAP;
        const pill_width = merged_width - history_look.TEXT_GAP;
        pixel_buffer.fillRoundedBox(canvas, .fromSized(.{
            .left = pill_left,
            .top = small_y - 1,
            .width = pill_width,
            .height = text.small_height + 2,
        }), theme.small_radius, theme.colors.count_fill);
        writer.draw(merged, pill_left + history_look.MERGED_PADDING_X, small_y, theme.colors.secondary);
    }

    const names = place.names orelse return;
    const name_lines = place.name_lines orelse return;
    writer.select(text.small_font);
    for (name_lines.spans[0..name_lines.count], 0..) |span, index| {
        const line_top = row_box.top + place.line_height + @as(i32, @intCast(index)) * (text.small_height + history_look.NAME_LINE_GAP);
        _ = writer.drawFitted(names.text()[span[0]..span[1]], text_left, line_top, theme.colors.muted, right - text_left);
    }
}

/// "EARLIER" and a rule across, from `top`; `font` is the header's small font.
pub fn drawEarlier(canvas: Canvas, writer: *Writer, font: Font, top: i32, panel_width: i32) void {
    writer.select(font);
    const text_height = writer.lineHeight();
    const theme = writer.theme;
    const left = theme.padding_x;
    const right = panel_width - theme.padding_x;
    const text_width = writer.drawFitted(history_look.EARLIER_TEXT, left, top + @divTrunc(history_look.EARLIER_HEIGHT - text_height, 2), theme.colors.muted, right - left);
    const rule_left = left + text_width + history_look.EARLIER_RULE_GAP;
    const rule_top = top + @divTrunc(history_look.EARLIER_HEIGHT, 2);
    pixel_buffer.fillBox(canvas, .{ .left = rule_left, .top = rule_top, .right = right, .bottom = rule_top + 1 }, theme.colors.divider);
}

/// Those of the intel groups that have rows; the small font must be selected.
pub fn drawDistanceHeadings(canvas: Canvas, writer: *const Writer, headings: *const intel_groups.Headings, area: HeadingArea) void {
    for (std.enums.values(history.Distance)) |distance| {
        const heading = headings.get(distance);
        if (heading.row_count == 0) continue;
        const top = heading.top - area.offset;
        panel_chrome.drawGroupHeading(canvas, writer, .{
            .box = .{ .left = area.left, .top = top, .right = area.right, .bottom = top + list_look.GROUP_HEADING_HEIGHT },
            .name = intel_groups.headingText(distance),
            .color = intel_groups.headingColor(distance, writer.theme),
            .rule_color = area.rule_color,
            .row_count = heading.row_count,
        });
    }
}

/// Ends at `right` but starts no further left than `left`, then moves `right` left past it and a gap; UTF-8.
fn drawMutedBefore(writer: *Writer, text: []const u8, left: i32, right: *i32, top: i32) void {
    right.* -= writer.width(text);
    writer.draw(text, @max(left, right.*), top, writer.theme.colors.muted);
    right.* -= history_look.TEXT_GAP;
}

fn messageColor(theme: *const Theme, notifications: *const notifications_mod.Notifications, entry: *const history.Entry) u32 {
    return entry.text_color orelse history_look.messageColor(theme, notifications, entry.notification_type);
}
