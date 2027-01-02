//! Tables of settings in a card: each row's controls in columns under shared headings, sized to fit the chosen language; main thread only.
const std = @import("std");
const ui = @import("ui");
const style = @import("../style.zig");
const widgets = @import("../widgets.zig");
const lang = @import("../../../lang/lang.zig");
const window_mod = @import("../window.zig");

const Rect = ui.component.Rect;
const Text = ui.component.Text;
const Window = window_mod.Window;

/// Between two columns, at the least and the most.
const MIN_GAP: f32 = 10;
const MAX_GAP: f32 = 34;
/// Keys the cells past what a row keys under its own key.
const CELL_INDEX = 200;

/// `Column`: an enum of the columns after the first, which holds each row's name.
/// `Column.heading`: in English, empty for none.
pub fn Table(comptime Column: type) type {
    return struct {
        widths: std.EnumArray(Column, f32),
        gap: f32,

        const Self = @This();

        /// `control_widths`: each column's widest control.
        /// `name_width`: the widest of the first column, which takes what the others leave of `room`.
        pub fn measure(context: *ui.Frame, control_widths: std.EnumArray(Column, f32), name_width: f32, room: f32) !Self {
            const columns = comptime std.enums.values(Column);
            var full = control_widths;
            var narrow = control_widths;
            var full_width: f32 = 0;
            var narrow_width: f32 = 0;
            for (columns) |column| {
                const heading = lang.text(column.heading());
                const full_cell = full.getPtr(column);
                full_cell.* = @ceil(@max(full_cell.*, try widgets.textWidth(context, heading, &style.table_heading)));
                full_width += full_cell.*;
                const narrow_cell = narrow.getPtr(column);
                var words = std.mem.tokenizeScalar(u8, heading, ' ');
                while (words.next()) |word| narrow_cell.* = @ceil(@max(narrow_cell.*, try widgets.textWidth(context, word, &style.table_heading)));
                narrow_width += narrow_cell.*;
            }
            const count: f32 = @floatFromInt(columns.len);
            const has_full_room = name_width + full_width + count * MIN_GAP <= room;
            const spare = room - name_width - if (has_full_room) full_width else narrow_width;
            return .{
                .widths = if (has_full_room) full else narrow,
                .gap = std.math.clamp(@floor(spare / count), MIN_GAP, MAX_GAP),
            };
        }

        /// What the columns leave the names of `room`.
        pub fn nameRoom(self: *const Self, room: f32) f32 {
            var left = room;
            for (self.widths.values) |width| left -= width + self.gap;
            return left;
        }

        /// `name_heading`: over the first column, in English.
        pub fn header(self: *const Self, window: *Window, context: *ui.Frame, key: ui.Key, name_heading: []const u8) !void {
            const header_style = try context.arena().create(ui.Style);
            header_style.* = style.settings_table_header.with(.{ .gap = self.gap });
            const line = Rect{ .key = key, .style = header_style };
            _ = try line.open(context);
            try context.e(Text{ .selectable = false, .key = key.indexed(1), .content = lang.text(name_heading), .style = &style.table_heading_name });
            for (std.enums.values(Column)) |column| {
                const heading = lang.text(column.heading());
                window.search.captureText(heading);
                const cell = try self.openCell(context, key, column);
                var lines: std.mem.TokenIterator(u8, .scalar) = std.mem.tokenizeScalar(u8, heading, ' ');
                var line_index: usize = 0;
                while (try nextLine(context, &lines, self.widths.get(column))) |content| : (line_index += 1) {
                    try context.e(Text{ .selectable = false, .key = cell.key.indexed(line_index), .content = content, .style = &style.table_heading });
                }
                try cell.close(context);
            }
            try line.close(context);
        }

        /// In the row keyed `key`, with its control under the column's heading; the caller closes it.
        pub fn openCell(self: *const Self, context: *ui.Frame, key: ui.Key, column: Column) !Rect {
            const cell_style = try context.arena().create(ui.Style);
            cell_style.* = style.settings_table_cell.with(.{ .width = .fixed(self.widths.get(column)) });
            const cell = Rect{ .key = key.indexed(CELL_INDEX).indexed(@backingInt(column)), .style = cell_style };
            _ = try cell.open(context);
            return cell;
        }

        /// In place of a control: what the row has there instead, already translated.
        pub fn textCell(self: *const Self, context: *ui.Frame, key: ui.Key, column: Column, shown: []const u8) !void {
            const cell = try self.openCell(context, key, column);
            try context.e(Text{ .selectable = false, .key = cell.key.indexed(1), .content = shown, .style = &style.muted_text });
            try cell.close(context);
        }

        /// In place of a control the row has no use for.
        pub fn emptyCell(self: *const Self, context: *ui.Frame, key: ui.Key, column: Column) !void {
            try self.textCell(context, key, column, "\u{2013}");
        }
    };
}

/// As many of the words as fit in `width`, at least one; null once they're used up.
fn nextLine(context: *ui.Frame, words: *std.mem.TokenIterator(u8, .scalar), width: f32) !?[]const u8 {
    var line = words.next() orelse return null;
    while (words.peek()) |word| {
        const longer = try context.arena().print("{s} {s}", .{ line, word });
        if (try widgets.textWidth(context, longer, &style.table_heading) > width) break;
        line = longer;
        _ = words.next();
    }
    return line;
}
