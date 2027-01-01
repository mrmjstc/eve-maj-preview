//! The bench the preview tabs share: a live preview over a grid of its parts, beside the picked part's settings; main thread only.
const std = @import("std");
const ui = @import("ui");
const palette = @import("../../../palette.zig");
const style = @import("../style.zig");
const widgets = @import("../widgets.zig");
const color_convert = @import("../color_convert.zig");
const panel_preview = @import("panel_preview.zig");
const picture = @import("thumbnails/picture.zig");
const lang = @import("../../../lang/lang.zig");
const window_mod = @import("../window.zig");

const Button = ui.component.Button;
const Rect = ui.component.Rect;
const Text = ui.component.Text;
const Part = panel_preview.Part;
const Window = window_mod.Window;

/// Where a part's row in the grid and its settings start among the keys made from a picker's, past the parts' own on the stage.
const GRID_INDEX = 1000;
const SECTION_INDEX = 2000;
/// What a settings row's Ref is indexed by, past other tabs' indices for the same settings, as the search draws every tab in one frame.
const SETTINGS_INDEX = 10;
/// Between the stage's edges and what it previews.
pub const SCENE_MARGIN: f32 = 16;
/// A small thumbnail or panel is enlarged no more than this.
pub const MAX_ENLARGEMENT: f32 = 1.6;
/// What a grid row's width holds besides its name and switch.
const ROW_SURROUND = blk: {
    const padding = style.part_row_button.padding.?;
    break :blk padding.left() + style.PART_DOT_SIZE + style.part_row_button.gap.? + padding.right() + style.part_row.padding.?.right();
};
const SWITCH_ROOM = style.part_row.gap.? + style.SWITCH_WIDTH;

/// A part's switch is drawn in the grid and, once it's picked, over its settings.
pub const SwitchPlace = enum {
    grid,
    settings,

    /// What the switch's Ref is indexed by, so the two don't share a key.
    pub fn refIndex(self: SwitchPlace) usize {
        return switch (self) {
            .grid => SETTINGS_INDEX - 2,
            .settings => SETTINGS_INDEX - 1,
        };
    }
};

/// The caller draws the stage and what's in it, then Picker.grid and Picker.inspect, and closes it.
pub const Bench = struct {
    key: ui.Key,
    outer: Rect,
    side: Rect,
    stage: Rect,
    /// What's open in the stage: its head, then its scene.
    row: Rect,
    /// The scene's size, zero until laid out.
    room: [2]f32 = .{ 0, 0 },
    side_width: f32,
    settings_width: f32,

    /// The stage's head is open after `hint`, in English, for controls at its right end; the search finds their names here.
    pub fn open(window: *Window, context: *ui.Frame, key: ui.Key, hint: []const u8) !Bench {
        const settings_width = std.math.clamp(window.widgets.pageWidth() - style.PREVIEW_MIN_WIDTH - style.PREVIEW_BENCH_GAP, style.INSPECTOR_MIN_WIDTH, style.INSPECTOR_WIDTH);
        const bench: Bench = .{
            .key = key,
            .outer = .{ .key = key, .style = &style.preview_bench },
            .side = .{ .key = key.indexed(1), .style = &style.preview_side },
            .stage = .{ .key = key.indexed(2), .style = &style.preview_stage },
            .row = .{ .key = key.indexed(3), .style = &style.preview_stage_head },
            .side_width = window.widgets.pageWidth() - settings_width - style.PREVIEW_BENCH_GAP,
            .settings_width = settings_width,
        };
        _ = try bench.outer.open(context);
        _ = try bench.side.open(context);
        _ = try bench.stage.open(context);
        _ = try bench.row.open(context);
        window.search.captureSection(bench.stage.key.hash());
        try context.e(Text{ .selectable = false, .key = key.indexed(4), .content = lang.text(hint), .style = &style.preview_stage_hint });
        return bench;
    }

    /// Ends the stage's head; what's drawn next is centred in `room`.
    pub fn openScene(self: *Bench, context: *ui.Frame) !void {
        try self.row.close(context);
        const ui_state = context.ui();
        self.row = .{ .key = self.key.indexed(5), .style = &style.preview_scene };
        _ = try ui_state.state.getOrCreate(.measured, ui_state.allocator, self.row.key.hash());
        const box = widgets.measuredBox(ui_state, self.row.key);
        // Not laid out yet, so draw once more knowing the room there is.
        if (box.h() == 0) context.requestRedraw();
        self.room = .{ box.w(), box.h() };
        _ = try self.row.open(context);
    }

    /// How much a panel of `size` is scaled to fill the scene; 1 until that's laid out.
    pub fn scaleFor(self: *const Bench, size: [2]f32) f32 {
        if (self.room[1] == 0) return 1;
        return @min(MAX_ENLARGEMENT, (self.room[0] - 2 * SCENE_MARGIN) / size[0], (self.room[1] - 2 * SCENE_MARGIN) / size[1]);
    }

    /// A dimmed client behind a panel's preview, as the panel sits over the game.
    pub fn backdrop(self: *const Bench, window: *Window, context: *ui.Frame) !void {
        if (self.room[1] > 0) try picture.backdrop(window, context, self.key.indexed(6), self.room, style.PREVIEW_BACKDROP_OPACITY);
    }

    /// `is_on`: false dims the scene, while what it previews is switched off.
    pub fn closeStage(self: *const Bench, context: *ui.Frame, is_on: bool) !void {
        if (!is_on) {
            const veil = try context.arena().create(ui.Style);
            veil.* = style.preview_veil.with(.{ .width = .fixed(self.room[0]), .height = .fixed(self.room[1]) });
            try context.e(Rect{ .key = self.key.indexed(7), .style = veil });
        }
        try self.row.close(context);
        try self.stage.close(context);
    }

    pub fn close(self: *const Bench, context: *ui.Frame) !void {
        try self.outer.close(context);
    }
};

/// Which of a preview's parts is picked; `Kind` is the tab's enum of parts, whose `label` and `description` are in English.
pub fn Picker(comptime Kind: type) type {
    return struct {
        part_key: ui.Key,
        selected: Kind,
        /// What the grid last offered; a part left out of it is drawn but can't be picked.
        groups: []const Group = &.{},
        /// The part whose row was lit last frame, lit on the stage too.
        lit: ?Kind = null,
        /// The header was hovered last frame, outlining the frame it picks.
        is_header_hovered: bool = false,

        const Self = @This();

        /// A column of the grid.
        pub const Group = struct {
            /// English.
            heading: []const u8,
            parts: []const Kind,
        };

        /// What the grid shows of a part.
        pub const Look = struct {
            is_shown: bool = true,
            has_switch: bool = false,
            /// The dot's, e.g. the part's text colour.
            color: u32 = palette.TEXT_SECONDARY,
        };

        pub const Looks = std.EnumArray(Kind, Look);

        const SwitchFn = fn (*Window, *ui.Frame, Kind, SwitchPlace) anyerror!void;

        /// Call before drawing: turns to the part a link leads to or the search found, and off one no longer offered.
        pub fn follow(self: *Self, window: *const Window, groups: []const Group) void {
            self.groups = groups;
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

        /// As Part.open, keyed for `part`; a click picks it.
        pub fn openPart(self: *Self, context: *ui.Frame, base: ui.Style, inset: [2]f32, part: Kind, is_shown: bool) !Part {
            const open: Part = try .open(context, self.keyOf(part), lang.text(part.label()), base, inset, self.stateOf(part, is_shown));
            if (open.is_clicked) self.select(context, part);
            return open;
        }

        /// A panel's header bar, clicked to pick `part`; its texts are in the configuration window's font in either theme.
        pub fn header(self: *Self, context: *ui.Frame, part: Kind, key: ui.Key, look: panel_preview.HeaderLook) !void {
            const button = Button{ .key = self.keyOf(part), .style = &style.panel_header_part };
            const response = try button.openResponse(context);
            try context.ui().setAccessibilityName(response.id, lang.text(part.label()));
            if (response.hovered) context.ui().requestCursor(.pointer);
            try panel_preview.headerBar(context, key, look);
            try button.close(context);
            if (response.clicked) self.select(context, part);
            if (response.hovered != self.is_header_hovered) {
                self.is_header_hovered = response.hovered;
                context.requestRedraw();
            }
        }

        pub fn offers(self: *const Self, part: Kind) bool {
            for (self.groups) |group| {
                if (std.mem.findScalar(Kind, group.parts, part) != null) return true;
            }
            return false;
        }

        /// Whether the frame around the whole preview is outlined as `part`, the one its header picks.
        pub fn isFrameOutlined(self: *const Self, part: Kind) bool {
            return self.selected == part or self.lit == part or self.is_header_hovered;
        }

        pub fn stateOf(self: *const Self, part: Kind, is_shown: bool) Part.State {
            return .{ .is_shown = is_shown, .is_selected = self.selected == part, .is_lit = self.lit == part, .shows_off = false, .is_offered = self.offers(part) };
        }

        /// State.contentOpacity for `part`.
        pub fn contentOpacity(self: *const Self, part: Kind, is_shown: bool) f32 {
            return self.stateOf(part, is_shown).contentOpacity();
        }

        pub fn keyOf(self: *const Self, part: Kind) ui.Key {
            return self.part_key.indexed(@backingInt(part));
        }

        /// The part's settings, for a Place that leads to them.
        pub fn sectionOf(self: *const Self, part: Kind) ui.Key {
            return self.part_key.indexed(SECTION_INDEX).indexed(@backingInt(part));
        }

        /// What the part's settings rows index their Refs by.
        pub fn refIndex(part: Kind) usize {
            return SETTINGS_INDEX + @as(usize, @backingInt(part));
        }

        pub fn select(self: *Self, context: *ui.Frame, part: Kind) void {
            if (self.selected == part) return;
            self.selected = part;
            context.requestRedraw();
        }

        /// The parts under the stage, a column per group, each picked by its name and turned on by the switch `draw_switch` draws; ends the bench's preview side.
        pub fn grid(self: *Self, window: *Window, context: *ui.Frame, bench: *const Bench, groups: []const Group, looks: *const Looks, comptime draw_switch: SwitchFn) !void {
            const card = Rect{ .key = self.part_key.indexed(GRID_INDEX), .style = &style.preview_parts };
            _ = try card.open(context);
            const widths = try columnWidths(context, bench, groups, looks);
            var lit_part: ?Kind = null;
            for (groups, widths, 1..) |group, width, index| {
                const column = Rect{ .key = card.key.indexed(GRID_INDEX + index), .style = try widgets.withWidth(context, &style.preview_part_column, width) };
                _ = try column.open(context);
                try widgets.boxedText(context, column.key.indexed(1), group.heading, &style.preview_part_heading, &style.preview_part_heading_text);
                for (group.parts) |part| {
                    if (try self.gridRow(window, context, part, looks.get(part), width, draw_switch)) lit_part = part;
                }
                try column.close(context);
            }
            try card.close(context);
            try bench.side.close(context);
            if (lit_part != self.lit) {
                self.lit = lit_part;
                context.requestRedraw();
            }
        }

        /// The picked part's settings, which `draw_settings` draws; every part's while the search is being indexed, so it finds them all.
        pub fn inspect(self: *Self, window: *Window, context: *ui.Frame, bench: *const Bench, groups: []const Group, looks: *const Looks, comptime draw_switch: SwitchFn, comptime draw_settings: fn (*Window, *ui.Frame, Kind) anyerror!void) !void {
            if (!window.search.isCapturing()) return self.partSettings(window, context, bench, self.selected, looks.get(self.selected).has_switch, draw_switch, draw_settings);
            for (groups) |group| {
                for (group.parts) |part| try self.partSettings(window, context, bench, part, looks.get(part).has_switch, draw_switch, draw_settings);
            }
        }

        fn partSettings(self: *const Self, window: *Window, context: *ui.Frame, bench: *const Bench, part: Kind, has_switch: bool, comptime draw_switch: SwitchFn, comptime draw_settings: fn (*Window, *ui.Frame, Kind) anyerror!void) !void {
            var inspector = try window.widgets.openInspector(context, self.sectionOf(part), part.label(), part.description(), bench.settings_width);
            if (has_switch) try namedSwitch(window, context, part, .settings, draw_switch);
            try inspector.openRows(context);
            try draw_settings(window, context, part);
            try inspector.close(context);
        }

        /// Returns whether it's lit: the cursor is anywhere in last frame's box, since knots only hovers the innermost element.
        fn gridRow(self: *Self, window: *Window, context: *ui.Frame, part: Kind, look: Look, width: f32, comptime draw_switch: SwitchFn) !bool {
            const arena = context.arena();
            const ui_state = context.ui();
            const key = self.part_key.indexed(GRID_INDEX).indexed(@backingInt(part));
            const line_key = key.indexed(4);
            _ = try ui_state.state.getOrCreate(.measured, ui_state.allocator, line_key.hash());
            const mouse = ui_state.input.mouse_pos;
            const is_lit = ui_state.acceptsInput(line_key.hash()) and widgets.measuredBox(ui_state, line_key).contains(.{ @floatCast(mouse[0]), @floatCast(mouse[1]) });
            const is_selected = self.selected == part;
            const line_style = if (is_selected) &style.part_row_selected else if (is_lit) &style.part_row_lit else &style.part_row;
            // Interactive, so the cursor leaving the row redraws it unlit.
            _ = try ui_state.openStyled(line_key, .{ .base = &Rect.base.root, .user = line_style }, .{}, .{ .interactive = true });
            const line = Rect{ .key = line_key, .style = line_style };
            const button = Button{ .key = key, .style = &style.part_row_button };
            const response = try button.openResponse(context);
            const shown = lang.text(part.label());
            try ui_state.setAccessibilityName(response.id, shown);
            if (response.hovered) ui_state.requestCursor(.pointer);
            const dot = try arena.create(ui.Style);
            dot.* = if (look.is_shown) style.part_dot.with(.{ .background = color_convert.solid(look.color) }) else style.part_dot_off;
            try context.e(Rect{ .key = widgets.partKey(key, .dot), .style = dot });
            const is_found = window.search.sectionMatches(self.sectionOf(part).hash());
            const label_style = if (is_selected) &style.part_row_label_selected else if (look.is_shown and is_found) &style.part_row_label else &style.part_row_label_off;
            try context.e(Text{ .selectable = false, .key = widgets.partKey(key, .label), .content = try widgets.fittedText(context, shown, label_style, width - rowSurround(look)), .style = label_style });
            try button.close(context);
            if (look.has_switch) try namedSwitch(window, context, part, .grid, draw_switch);
            try line.close(context);
            if (response.clicked) self.select(context, part);
            return is_lit;
        }

        /// An equal share each while every group's names fit one, else what its names need and a share of what's left over.
        fn columnWidths(context: *ui.Frame, bench: *const Bench, groups: []const Group, looks: *const Looks) ![]const f32 {
            const padding = comptime style.preview_parts.padding.?;
            const gaps = style.preview_parts.gap.? * @as(f32, @floatFromInt(groups.len - 1));
            const room = bench.side_width - padding.left() - padding.right() - gaps;
            const share = room / @as(f32, @floatFromInt(groups.len));
            const widths = try context.arena().alloc(f32, groups.len);
            var total: f32 = 0;
            var widest: f32 = 0;
            for (groups, widths) |group, *width| {
                width.* = 0;
                for (group.parts) |part| width.* = @max(width.*, @ceil(try widgets.textWidth(context, lang.text(part.label()), &style.part_row_label_selected)) + rowSurround(looks.get(part)));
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

        /// The switch named after its part, for screen readers and UI tests.
        fn namedSwitch(window: *Window, context: *ui.Frame, part: Kind, place: SwitchPlace, comptime draw_switch: SwitchFn) !void {
            const previous_name = window.widgets.useControlName(lang.text(part.label()));
            try draw_switch(window, context, part, place);
            _ = window.widgets.useControlName(previous_name);
        }

        fn rowSurround(look: Look) f32 {
            return if (look.has_switch) ROW_SURROUND + SWITCH_ROOM else ROW_SURROUND;
        }
    };
}
