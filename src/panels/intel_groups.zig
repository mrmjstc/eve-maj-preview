//! Where the intel lists' rows sit, in order or grouped under a heading for each distance; no I/O.
const std = @import("std");
const history = @import("../notifications/history.zig");
const history_look = @import("history_look.zig");
const intel_look = @import("intel_look.zig");
const list_look = @import("list_look.zig");
const theme_mod = @import("theme.zig");

const Distance = history.Distance;
const Row = history_look.Row;
const Theme = theme_mod.Theme;

pub const Heading = struct {
    /// Means nothing while the group is empty.
    top: i32 = 0,
    /// 0 for a group with no heading.
    row_count: usize = 0,
};

/// In the order they're listed.
pub const Headings = std.EnumArray(Distance, Heading);
const RowCounts = std.EnumArray(Distance, usize);

pub const Shape = struct {
    /// Where the first row or heading starts.
    top: i32 = 0,
    row_height: i32,
};

/// Where every row and heading sits, counted from the list's own top, so what doesn't fit its panel can be scrolled to.
pub const Placement = struct {
    shape: Shape,
    row_count: usize,
    headings: Headings = .initFill(.{}),
    /// Where the last row ends.
    bottom: i32,

    pub const empty: Placement = .inOrder(0, .{ .row_height = 0 });

    /// Without headings.
    pub fn inOrder(row_count: usize, shape: Shape) Placement {
        return .{ .shape = shape, .row_count = row_count, .bottom = shape.top + heightOf(row_count, shape) };
    }

    /// For rows sorted by sortRows.
    pub fn grouped(row_counts: RowCounts, shape: Shape) Placement {
        var placement: Placement = .inOrder(0, shape);
        for (std.enums.values(Distance)) |distance| {
            const row_count = row_counts.get(distance);
            if (row_count == 0) continue;
            placement.headings.set(distance, .{ .top = placement.bottom, .row_count = row_count });
            placement.row_count += row_count;
            placement.bottom += list_look.GROUP_HEADING_HEIGHT + heightOf(row_count, shape);
        }
        return placement;
    }

    pub fn hasHeadings(self: *const Placement) bool {
        return for (self.headings.values) |heading| {
            if (heading.row_count > 0) break true;
        } else false;
    }

    /// `row_index` must be below row_count.
    pub fn rowTop(self: *const Placement, row_index: usize) i32 {
        var top = self.shape.top + heightOf(row_index, self.shape);
        var earlier_count: usize = 0;
        for (self.headings.values) |heading| {
            if (heading.row_count > 0 and earlier_count <= row_index) top += list_look.GROUP_HEADING_HEIGHT;
            earlier_count += heading.row_count;
        }
        return top;
    }

    /// The row at `y`; null on a heading and past the ends.
    pub fn rowAt(self: *const Placement, y: i32) ?usize {
        for (0..self.row_count) |row_index| {
            const row_top = self.rowTop(row_index);
            if (y < row_top) return null;
            if (y < row_top + self.shape.row_height) return row_index;
        }
        return null;
    }

    /// Whether the next row follows straight on, with no heading between them.
    pub fn hasRowBelow(self: *const Placement, row_index: usize) bool {
        return row_index + 1 < self.row_count and self.rowTop(row_index + 1) == self.rowTop(row_index) + self.shape.row_height;
    }

    /// Where the last whole row within `room` ends, of the first `max_rows`; the first row's end if even that doesn't fit, and 0 without rows.
    pub fn fittedHeight(self: *const Placement, room: i32, max_rows: usize) i32 {
        var height: i32 = 0;
        for (0..@min(self.row_count, max_rows)) |row_index| {
            const row_bottom = self.rowTop(row_index) + self.shape.row_height;
            if (row_index > 0 and row_bottom > room) break;
            height = row_bottom;
        }
        return height;
    }

    fn heightOf(row_count: usize, shape: Shape) i32 {
        return @as(i32, @intCast(row_count)) * shape.row_height;
    }
};

/// Nearest distance first, keeping the order of the rows at each; `rows` index `entries`.
pub fn sortRows(rows: []Row, entries: []const history.Entry) void {
    std.mem.sort(Row, rows, entries, isNearer);
}

/// How many are at each distance; `rows` index `entries`.
pub fn countRows(rows: []const Row, entries: []const history.Entry) RowCounts {
    var row_counts: RowCounts = .initFill(0);
    for (rows) |row| row_counts.getPtr(entries[row.first_index].distance()).* += 1;
    return row_counts;
}

pub fn headingText(distance: Distance) []const u8 {
    return switch (distance) {
        .within_one => "WITHIN 1 JUMP",
        .two_to_three => "2\u{2013}3 JUMPS",
        .four_to_five => "4\u{2013}5 JUMPS",
        .six_to_ten => "6\u{2013}10 JUMPS",
        .over_ten => "OVER 10 JUMPS",
        .unknown => "UNKNOWN DISTANCE",
    };
}

/// The same as the distance pill of every report under it.
pub fn headingColor(distance: Distance, theme: *const Theme) u32 {
    return intel_look.pillSwatch(theme, distance.furthestJumps()).text;
}

fn isNearer(entries: []const history.Entry, first: Row, second: Row) bool {
    return @backingInt(entries[first.first_index].distance()) < @backingInt(entries[second.first_index].distance());
}

const testing = std.testing;
const HEADING_HEIGHT = list_look.GROUP_HEADING_HEIGHT;

test "a heading takes the colour of every pill under it" {
    const theme = theme_mod.chosen(.eve_maj);
    for (0..20) |jumps| {
        const distance: Distance = .fromJumps(@intCast(jumps));
        try testing.expectEqual(intel_look.pillSwatch(theme, @intCast(jumps)).text, headingColor(distance, theme));
    }
}

test "rows are sorted nearest distance first, and each distance keeps its rows newest first" {
    var entries: [5]history.Entry = undefined;
    for (&entries, [_]?u8{ 9, null, 0, 7, 1 }) |*entry, jumps| {
        entry.* = .{ .source_window = .fromInt(1), .notification_type = .chat_intel, .intel = .{ .jumps = jumps, .is_clear = false } };
    }
    var rows: [entries.len]Row = undefined;
    for (&rows, 0..) |*row, index| row.* = .{ .window = .fromInt(1), .count = 1, .first_index = index, .last_index = index };
    sortRows(&rows, &entries);
    for (rows, [_]usize{ 2, 4, 0, 3, 1 }) |row, entry_index| try testing.expectEqual(entry_index, row.first_index);

    const row_counts = countRows(&rows, &entries);
    try testing.expectEqual(2, row_counts.get(.within_one));
    try testing.expectEqual(0, row_counts.get(.two_to_three));
    try testing.expectEqual(2, row_counts.get(.six_to_ten));
    try testing.expectEqual(1, row_counts.get(.unknown));
}

test "each group's rows follow its heading, and an empty group has none" {
    const placement: Placement = .grouped(.initDefault(0, .{ .within_one = 2, .six_to_ten = 2 }), .{ .top = 100, .row_height = 30 });
    try testing.expectEqual(4, placement.row_count);
    try testing.expect(placement.hasHeadings());
    try testing.expect(!Placement.inOrder(4, placement.shape).hasHeadings());
    const first_top = 100 + HEADING_HEIGHT;
    const second_heading_top = first_top + 2 * 30;
    const second_top = second_heading_top + HEADING_HEIGHT;
    for ([_]i32{ first_top, first_top + 30, second_top, second_top + 30 }, 0..) |row_top, row_index| try testing.expectEqual(row_top, placement.rowTop(row_index));
    try testing.expectEqual(Heading{ .top = 100, .row_count = 2 }, placement.headings.get(.within_one));
    try testing.expectEqual(Heading{ .top = second_heading_top, .row_count = 2 }, placement.headings.get(.six_to_ten));
    try testing.expectEqual(0, placement.headings.get(.two_to_three).row_count);
    try testing.expectEqual(second_top + 2 * 30, placement.bottom);
}

test "rowAt finds the row at a height, and nothing on a heading or past the ends" {
    const placement: Placement = .grouped(.initDefault(0, .{ .within_one = 1, .over_ten = 1 }), .{ .row_height = 30 });
    try testing.expectEqual(0, placement.rowAt(HEADING_HEIGHT));
    try testing.expectEqual(1, placement.rowAt(placement.bottom - 1));
    try testing.expectEqual(null, placement.rowAt(0));
    try testing.expectEqual(null, placement.rowAt(HEADING_HEIGHT + 30));
    try testing.expectEqual(null, placement.rowAt(placement.bottom));
}

test "a row has one below it only within its group" {
    const placement: Placement = .grouped(.initDefault(0, .{ .within_one = 2, .over_ten = 1 }), .{ .row_height = 30 });
    try testing.expect(placement.hasRowBelow(0));
    try testing.expect(!placement.hasRowBelow(1));
    try testing.expect(!placement.hasRowBelow(2));
}

test "fittedHeight ends at a whole row within the room and the most rows, but always shows one" {
    const placement: Placement = .grouped(.initDefault(0, .{ .within_one = 1, .over_ten = 2 }), .{ .row_height = 30 });
    try testing.expectEqual(placement.bottom, placement.fittedHeight(1000, 6));
    try testing.expectEqual(2 * HEADING_HEIGHT + 2 * 30, placement.fittedHeight(1000, 2));
    try testing.expectEqual(2 * HEADING_HEIGHT + 2 * 30, placement.fittedHeight(placement.bottom - 1, 6));
    try testing.expectEqual(HEADING_HEIGHT + 30, placement.fittedHeight(5, 6));
    try testing.expectEqual(0, Placement.empty.fittedHeight(1000, 6));
}
