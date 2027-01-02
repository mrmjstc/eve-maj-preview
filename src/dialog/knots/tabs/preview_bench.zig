//! The Placement tab's layout: a picture over the lists of its parts, beside the picked part's settings; main thread only.
const std = @import("std");
const ui = @import("ui");
const palette = @import("../../../palette.zig");
const style = @import("../style.zig");
const widgets = @import("../widgets.zig");
const color_convert = @import("../color_convert.zig");
const glyphs = @import("../glyphs.zig");
const preview_scene = @import("preview_scene.zig");
const lang = @import("../../../lang/lang.zig");
const window_mod = @import("../window.zig");

const Button = ui.component.Button;
const Canvas = ui.component.Canvas;
const Rect = ui.component.Rect;
const Text = ui.component.Text;
const Scene = preview_scene.Scene;
const Window = window_mod.Window;

/// Keys a picker's grid of parts.
const GRID_INDEX = 1000;
/// Keys a picker's settings, past its grid.
const SECTION_INDEX = 2000;
/// What a list's card takes from its rows' width.
const LIST_SURROUND = blk: {
    const padding = style.preview_parts.padding.?;
    break :blk padding.left() + padding.right() + 2 * style.preview_parts.border_width.?.max();
};
/// What a grid row's width holds besides its name and switch.
const ROW_SURROUND = blk: {
    const padding = style.part_row_button.padding.?;
    break :blk padding.left() + style.PART_DOT_SIZE + style.part_row_button.gap.? + padding.right() + style.part_row.padding.?.right();
};
/// What a row's switch takes, the gap before it included.
pub const SWITCH_ROOM = style.part_row.gap.? + style.SWITCH_WIDTH;

/// A reorderable row's grip, and the gap after it.
const GRIP_ROOM = style.DRAG_GRIP_SIZE + style.part_row_button.gap.?;

/// What the grid shows of a part.
pub const Look = struct {
    is_shown: bool = true,
    /// The dot's, e.g. the part's text colour.
    color: u32 = palette.TEXT_SECONDARY,
};

/// The caller draws the preview, then Picker.grid and Picker.inspect, and closes it.
pub const Bench = struct {
    key: ui.Key,
    outer: Rect,
    side: Rect,
    /// The preview's heading over its card.
    preview: Rect,
    card: Rect,
    side_width: f32,
    settings_width: f32,

    /// The caller opens the preview next.
    pub fn open(window: *Window, context: *ui.Frame, key: ui.Key) !Bench {
        const settings_width = settingsWidth(window);
        const bench: Bench = .{
            .key = key,
            .outer = .{ .key = key, .style = &style.preview_bench },
            .side = .{ .key = key.indexed(1), .style = &style.preview_side },
            .preview = .{ .key = key.indexed(2), .style = &style.section_block_fill },
            .card = .{ .key = key.indexed(3), .style = &style.preview_fill_card },
            .side_width = sideWidth(window),
            .settings_width = settings_width,
        };
        _ = try bench.outer.open(context);
        _ = try bench.side.open(context);
        return bench;
    }

    /// The caller draws in the scene, which closePreview closes; `hint`, in English, goes beside the heading.
    pub fn openPreview(self: *const Bench, context: *ui.Frame, hint: []const u8) !Scene {
        _ = try self.preview.open(context);
        try widgets.cardHeading(context, self.key.indexed(4), "Preview", hint);
        _ = try self.card.open(context);
        const ui_state = context.ui();
        const box = Rect{ .key = self.key.indexed(5), .style = &style.preview_fill_scene };
        _ = try ui_state.state.getOrCreate(.measured, ui_state.allocator, box.key.hash());
        const measured = widgets.measuredBox(ui_state, box.key);
        // Not laid out yet, so draw once more knowing the room there is.
        if (measured.h() == 0) context.requestRedraw();
        _ = try box.open(context);
        return .{ .box = box, .room = .{ measured.w(), measured.h() }, .margin = preview_scene.MARGIN };
    }

    pub fn closePreview(self: *const Bench, context: *ui.Frame, scene: *const Scene) !void {
        try scene.close(context, true);
        try self.card.close(context);
        try self.preview.close(context);
    }

    pub fn close(self: *const Bench, context: *ui.Frame) !void {
        try self.outer.close(context);
    }
};

/// The lists of parts under the preview, side by side.
pub const Grid = struct {
    line: Rect,
    /// The bench's preview side, which ends with the grid.
    side: Rect,

    pub fn open(context: *ui.Frame, bench: *const Bench, key: ui.Key) !Grid {
        const grid: Grid = .{ .line = .{ .key = key, .style = &style.page_columns }, .side = bench.side };
        _ = try grid.line.open(context);
        return grid;
    }

    /// The caller draws the rows and closes it; `heading` and `hint`, which may be empty, are in English.
    pub fn openColumn(self: Grid, context: *ui.Frame, index: usize, heading: []const u8, hint: []const u8, width: f32) !GridColumn {
        const key = self.line.key.indexed(index);
        const column: GridColumn = .{
            .block = .{ .key = key, .style = try widgets.withWidth(context, &style.section_block, width) },
            .card = .{ .key = key.indexed(2), .style = &style.preview_parts },
            .row_width = width - LIST_SURROUND,
        };
        _ = try column.block.open(context);
        try widgets.cardHeading(context, key.indexed(1), heading, hint);
        _ = try column.card.open(context);
        return column;
    }

    pub fn close(self: Grid, context: *ui.Frame) !void {
        try self.line.close(context);
        try self.side.close(context);
    }

    /// What `column_count` columns have between them.
    pub fn columnRoom(bench: *const Bench, column_count: usize) f32 {
        return bench.side_width - style.COLUMN_GAP * @as(f32, @floatFromInt(column_count - 1));
    }
};

/// One of the grid's lists, in a card under its heading.
pub const GridColumn = struct {
    block: Rect,
    card: Rect,
    row_width: f32,

    pub fn close(self: GridColumn, context: *ui.Frame) !void {
        try self.card.close(context);
        try self.block.close(context);
    }
};

/// One of the grid's rows: a dot and a name, clicked to pick it; what the caller draws before closing it goes at its right end.
pub const GridRow = struct {
    line: Rect,
    /// The cursor is anywhere on it.
    is_lit: bool,
    is_clicked: bool,

    pub const Options = struct {
        /// Already translated.
        name: []const u8,
        look: Look,
        is_selected: bool,
        /// False greys the name, as the search doesn't match what the row picks.
        is_found: bool = true,
        /// The column's; with what follows the name, it decides where a long one is cut short.
        width: f32,
        /// What the caller draws after the name, the gap before it included.
        end_width: f32 = 0,
        /// Shows that the row can be dragged.
        has_grip: bool = false,
        /// While the row is being dragged, instead of its own look.
        lifted_style: ?*const ui.Style = null,
    };

    pub fn open(context: *ui.Frame, key: ui.Key, options: Options) !GridRow {
        const arena = context.arena();
        const ui_state = context.ui();
        _ = try ui_state.state.getOrCreate(.measured, ui_state.allocator, key.hash());
        const mouse = ui_state.input.mouse_pos;
        // Last frame's box, since knots only hovers the innermost element.
        const is_lit = ui_state.acceptsInput(key.hash()) and widgets.measuredBox(ui_state, key).contains(.{ @floatCast(mouse[0]), @floatCast(mouse[1]) });
        const line = Rect{ .key = key, .style = options.lifted_style orelse lineStyle(.{ .is_selected = options.is_selected, .is_lit = is_lit }) };
        // Interactive, so the cursor leaving the row redraws it unlit.
        _ = try ui_state.openStyled(key, .{ .base = &Rect.base.root, .user = line.style }, .{}, .{ .interactive = true });
        const button = Button{ .key = nameKey(key), .style = &style.part_row_button };
        const response = try button.openResponse(context);
        try ui_state.setAccessibilityName(response.id, options.name);
        if (response.hovered) ui_state.requestCursor(.pointer);
        const dot = try arena.create(ui.Style);
        dot.* = if (options.look.is_shown) style.part_dot.with(.{ .background = color_convert.solid(options.look.color) }) else style.part_dot_off;
        try context.e(Rect{ .key = widgets.partKey(key, .dot), .style = dot });
        if (options.has_grip) try context.e(Canvas{ .key = widgets.partKey(key, .grip), .commands = try glyphs.commands(arena, .grip, style.DRAG_GRIP_SIZE, style.MUTED.value), .style = &style.drag_grip });
        const label_style = if (options.is_selected) &style.part_row_label_selected else if (options.look.is_shown and options.is_found) &style.part_row_label else &style.part_row_label_off;
        const surround = ROW_SURROUND + options.end_width + if (options.has_grip) GRIP_ROOM else 0;
        try context.e(Text{ .selectable = false, .key = widgets.partKey(key, .label), .content = try widgets.fittedText(context, options.name, label_style, options.width - surround), .style = label_style });
        try button.close(context);
        return .{ .line = line, .is_lit = is_lit, .is_clicked = response.clicked };
    }

    pub fn close(self: GridRow, context: *ui.Frame) !void {
        try self.line.close(context);
    }

    /// The part of the row that picks it, and that a reorderable one is dragged by.
    pub fn nameKey(key: ui.Key) ui.Key {
        return key.indexed(1);
    }

    /// For a lifted row's style to build on.
    pub fn lineStyle(state: struct { is_selected: bool, is_lit: bool }) *const ui.Style {
        return if (state.is_selected) &style.part_row_selected else if (state.is_lit) &style.part_row_lit else &style.part_row;
    }
};

/// Which of a preview's parts is picked; `Kind` is the tab's enum of parts, whose `label` and `description` are in English.
pub fn Picker(comptime Kind: type) type {
    return struct {
        part_key: ui.Key,
        selected: Kind,
        /// The part whose row was lit last frame, lit on the preview too.
        lit: ?Kind = null,

        const Self = @This();

        /// A column of the grid.
        pub const Group = struct {
            /// English.
            heading: []const u8,
            /// Beside the heading, in English; empty for none.
            hint: []const u8 = "",
            parts: []const Kind,
        };

        pub const Looks = std.EnumArray(Kind, Look);

        /// Draws a part's settings.
        const SettingsFn = fn (*Window, *ui.Frame, Kind) anyerror!void;

        /// Call before drawing: turns to the part a link leads to or the search found, and off one no longer offered.
        pub fn follow(self: *Self, window: *const Window, groups: []const Group) void {
            const target: ?u64 = if (window.form.arrival) |arrival| arrival.section else null;
            var is_offered = false;
            var is_match = false;
            var first_match: ?Kind = null;
            for (groups) |group| for (group.parts) |part| {
                const id = self.sectionOf(part).hash();
                if (target == id) {
                    self.selected = part;
                    return;
                }
                const matches = window.search.sectionMatches(id);
                if (part == self.selected) {
                    is_offered = true;
                    is_match = matches;
                }
                if (matches and first_match == null) first_match = part;
            };
            if (is_offered and (is_match or first_match == null)) return;
            self.selected = first_match orelse groups[0].parts[0];
        }

        /// The part's settings, for a Place that leads to them.
        pub fn sectionOf(self: *const Self, part: Kind) ui.Key {
            return self.part_key.indexed(SECTION_INDEX).indexed(@backingInt(part));
        }

        pub fn select(self: *Self, context: *ui.Frame, part: Kind) void {
            if (self.selected == part) return;
            self.selected = part;
            context.requestRedraw();
        }

        /// The parts under the preview, a column per group, each picked by its name; ends the bench's preview side.
        pub fn grid(self: *Self, window: *Window, context: *ui.Frame, bench: *const Bench, groups: []const Group, looks: *const Looks) !void {
            const lists: Grid = try .open(context, bench, self.part_key.indexed(GRID_INDEX));
            const widths = try columnWidths(context, bench, groups);
            var lit_part: ?Kind = null;
            for (groups, widths, GRID_INDEX..) |group, width, index| {
                lit_part = try self.gridColumn(window, context, lists, index, group, width, looks) orelse lit_part;
            }
            try lists.close(context);
            self.light(context, lit_part);
        }

        /// One of grid's columns, for a tab that draws the others itself; returns the part under the cursor.
        /// `index`: unique in `lists`, and clear of the parts' own numbers.
        pub fn gridColumn(self: *Self, window: *Window, context: *ui.Frame, lists: Grid, index: usize, group: Group, width: f32, looks: *const Looks) !?Kind {
            const column = try lists.openColumn(context, index, group.heading, group.hint, width);
            var lit_part: ?Kind = null;
            for (group.parts) |part| {
                if (try self.gridRow(window, context, part, looks.get(part), column.row_width)) lit_part = part;
            }
            try column.close(context);
            return lit_part;
        }

        /// Lights `part` on the preview from the next frame.
        pub fn light(self: *Self, context: *ui.Frame, part: ?Kind) void {
            if (part == self.lit) return;
            self.lit = part;
            context.requestRedraw();
        }

        /// The picked part's settings, which `draw_settings` draws; every part's while the search is being indexed, so it finds them all.
        pub fn inspect(self: *const Self, window: *Window, context: *ui.Frame, bench: *const Bench, groups: []const Group, comptime draw_settings: SettingsFn) !void {
            if (!window.search.isCapturing()) return self.partSettings(window, context, bench, self.selected, draw_settings);
            for (groups) |group| {
                for (group.parts) |part| try self.partSettings(window, context, bench, part, draw_settings);
            }
        }

        fn partSettings(self: *const Self, window: *Window, context: *ui.Frame, bench: *const Bench, part: Kind, comptime draw_settings: SettingsFn) !void {
            const inspector = try window.widgets.openInspector(context, self.sectionOf(part), lang.text(part.label()), part.description(), bench.settings_width);
            try draw_settings(window, context, part);
            try inspector.close(context);
        }

        /// Returns whether the cursor is on it.
        fn gridRow(self: *Self, window: *Window, context: *ui.Frame, part: Kind, look: Look, width: f32) !bool {
            const row: GridRow = try .open(context, self.part_key.indexed(GRID_INDEX).indexed(@backingInt(part)), .{
                .name = lang.text(part.label()),
                .look = look,
                .is_selected = self.selected == part,
                .is_found = window.search.sectionMatches(self.sectionOf(part).hash()),
                .width = width,
            });
            try row.close(context);
            if (row.is_clicked) self.select(context, part);
            return row.is_lit;
        }

        /// An equal share each while every group's names fit one, else what its names need and a share of what's left over.
        fn columnWidths(context: *ui.Frame, bench: *const Bench, groups: []const Group) ![]const f32 {
            const room = Grid.columnRoom(bench, groups.len);
            const share = room / @as(f32, @floatFromInt(groups.len));
            const widths = try context.arena().alloc(f32, groups.len);
            var total: f32 = 0;
            var widest: f32 = 0;
            for (groups, widths) |group, *width| {
                width.* = 0;
                for (group.parts) |part| width.* = @max(width.*, @ceil(try widgets.textWidth(context, lang.text(part.label()), &style.part_row_label_selected)) + ROW_SURROUND + LIST_SURROUND);
                total += width.*;
                widest = @max(widest, width.*);
            }
            if (widest <= share) {
                @memset(widths, share);
                return widths;
            }
            for (widths) |*width| width.* = if (total <= room) width.* + (room - total) / @as(f32, @floatFromInt(groups.len)) else width.* * room / total;
            return widths;
        }
    };
}

/// How wide the preview and the lists under it are.
fn sideWidth(window: *const Window) f32 {
    return window.widgets.pageWidth() - settingsWidth(window) - style.COLUMN_GAP;
}

fn settingsWidth(window: *const Window) f32 {
    return std.math.clamp(window.widgets.pageWidth() - style.PREVIEW_MIN_WIDTH - style.COLUMN_GAP, style.INSPECTOR_MIN_WIDTH, style.INSPECTOR_WIDTH);
}
