//! What the previews share: the bench holding a preview, its parts list and the selected part's settings, the parts clicked to select them, and the frame and header every panel draws; main thread only.
const std = @import("std");
const ui = @import("ui");
const palette = @import("../../../palette.zig");
const theme_mod = @import("../../../panels/theme.zig");
const activity = @import("../../../config/activity.zig");
const stat_text = @import("../../../activity/stat_text.zig");
const trend_mark = @import("../../../activity/trend_mark.zig");
const glyphs = @import("../glyphs.zig");
const style = @import("../style.zig");
const widgets = @import("../widgets.zig");
const color_convert = @import("../color_convert.zig");
const lang = @import("../../../lang/lang.zig");
const window_mod = @import("../window.zig");

const Button = ui.component.Button;
const Canvas = ui.component.Canvas;
const Rect = ui.component.Rect;
const Sizing = @typeInfo(@FieldType(ui.Style, "width")).optional.child;
const Text = ui.component.Text;
const Theme = theme_mod.Theme;
const Window = window_mod.Window;

/// Where a chevron before the title starts.
const CHEVRON_PADDING_X: i32 = 9;
/// Between a header's glyphs and texts.
const HEADER_GAP: i32 = 6;
/// How much a part's outline pads what it holds, in real pixels.
pub const PART_PADDING: i32 = 3;
/// A part's outline, in real pixels.
pub const PART_BORDER: f32 = 1;
const PART_RADIUS: f32 = 3;
/// Pushes EVE's header glyphs to the right.
const HEADER_SPACER: ui.Style = .{ .width = .grow() };
const HEADER_DIVIDER: ui.Style = .{ .width = .grow(), .direction = .row };
/// Keys an inspector's settings apart from the same fields on other tabs, as the search draws every tab in one frame.
pub const INSPECTOR_INDEX = 1;
/// Where row key indices start, past the part keys', so a row's key never equals a part's.
const ROW_KEY_INDEX = 1000;
/// Each rate's sample: DPS per second, the rest per minute.
const SAMPLE_RATES: std.EnumArray(stat_text.Kind, f32) = .init(.{ .incoming_dps = 412, .outgoing_dps = 980, .mining_volume = 21.4, .mining_isk = 107_000, .bounty_isk = 636_700 });
/// What a parts list's width holds besides a row's name: the paddings, gaps, dot and switch.
const PART_NAME_SURROUND: f32 = blk: {
    const list_padding = style.part_list.padding.?;
    const button_padding = style.part_row_button.padding.?;
    const in_list = list_padding.left() + list_padding.right() + style.part_list.border_width.?.max();
    const in_button = button_padding.left() + button_padding.right() + style.PART_DOT_SIZE + style.part_row_button.gap.?;
    break :blk in_list + in_button + style.part_row.gap.? + style.SWITCH_WIDTH + style.part_row.padding.?.right();
};

/// A preview's stage across the top, then its parts list beside the selected part's settings; the caller fills it in that order and closes it.
pub const Bench = struct {
    key: ui.Key,
    outer: Rect,
    stage: ?Rect = null,
    preview_row: ?Rect = null,
    desk: ?Rect = null,
    part_list: ?Rect = null,
    inspector: ?Rect = null,
    /// The room the stage gives its preview; 0 until laid out.
    available_width: f32,

    pub fn open(context: *ui.Frame, key: ui.Key) !Bench {
        const ui_state = context.ui();
        _ = try ui_state.state.getOrCreate(.measured, ui_state.allocator, key.hash());
        const width = widgets.measuredBox(ui_state, key).w();
        // Not laid out yet, so draw once more knowing the room there is.
        if (width == 0) context.requestRedraw();
        const outer = Rect{ .key = key, .style = &style.bench };
        _ = try outer.open(context);
        const stage_padding = comptime style.bench_stage.padding.?;
        return .{ .key = key, .outer = outer, .available_width = @max(0, width - stage_padding.left() - stage_padding.right()) };
    }

    /// How much a preview `panel_width` wide shrinks to fit the stage; 1 at real size.
    pub fn scaleFor(self: *const Bench, panel_width: f32) f32 {
        return if (self.available_width > 0 and panel_width > self.available_width) self.available_width / panel_width else 1;
    }

    /// The stage's tools, then a row the caller centres its preview in and ends with closeStage; without `shows_off` there's no Show Off.
    pub fn openStage(self: *Bench, context: *ui.Frame, scale: f32, shows_off: ?*bool) !void {
        const stage = Rect{ .key = self.key.indexed(2), .style = &style.bench_stage };
        _ = try stage.open(context);
        try stageTools(context, self.key.indexed(3), scale, shows_off);
        const row = Rect{ .key = self.key.indexed(4), .style = &style.stage_row };
        _ = try row.open(context);
        self.stage = stage;
        self.preview_row = row;
    }

    /// Ends the stage, and starts the column the caller fills with Picker.partList; `list_width` is Picker.listWidth's.
    pub fn closeStage(self: *Bench, context: *ui.Frame, list_width: f32) !void {
        try self.endStage(context);
        try self.openDesk(context, &style.bench_desk, list_width);
    }

    /// Ends the stage alone, for a bench whose parts list sits on another bench.
    pub fn endStage(self: *Bench, context: *ui.Frame) !void {
        if (self.preview_row) |row| try row.close(context);
        if (self.stage) |stage| try stage.close(context);
        self.preview_row = null;
        self.stage = null;
    }

    /// Starts the column the caller fills with Picker.partList, beside the inspector to come; `list_width` is Picker.listWidth's.
    pub fn openDesk(self: *Bench, context: *ui.Frame, desk_style: *const ui.Style, list_width: f32) !void {
        const desk = Rect{ .key = self.key.indexed(6), .style = desk_style };
        _ = try desk.open(context);
        const part_list = Rect{ .key = self.key.indexed(1), .style = try widgets.withWidth(context, &style.part_list, list_width) };
        _ = try part_list.open(context);
        self.desk = desk;
        self.part_list = part_list;
    }

    /// Ends the parts list, and starts the column the caller fills with the selected part's settings.
    pub fn openInspector(self: *Bench, context: *ui.Frame) !void {
        if (self.part_list) |part_list| try part_list.close(context);
        self.part_list = null;
        const inspector = Rect{ .key = self.key.indexed(5), .style = &style.bench_inspector };
        _ = try inspector.open(context);
        self.inspector = inspector;
    }

    pub fn close(self: *const Bench, context: *ui.Frame) !void {
        if (self.inspector) |inspector| try inspector.close(context);
        if (self.desk) |desk| try desk.close(context);
        try self.outer.close(context);
    }
};

/// A preview part clicked to select it, which the caller closes; while off, State says whether it's a ghost or unseen.
pub const Part = struct {
    button: Button,
    state: State,
    inset: [2]f32,
    is_hovered: bool,
    is_clicked: bool,

    pub const State = struct {
        /// Whether the panel draws it with the current settings.
        is_shown: bool,
        is_selected: bool,
        /// Its row in the parts list is hovered.
        is_lit: bool,
        /// The stage's Show Off is on.
        shows_off: bool,
        /// Whether a click picks it; false for one whose settings the mode leaves out.
        is_offered: bool = true,

        /// Off, unselected and Show Off is off: drawn invisibly, still taking its space.
        pub fn isHidden(self: State) bool {
            return !self.is_shown and !self.is_selected and !self.shows_off;
        }

        /// Opacity for the part's contents, which its own opacity doesn't reach: none while hidden, faded while off.
        pub fn contentOpacity(self: State) f32 {
            if (self.isHidden()) return 0;
            return if (self.is_shown) 1 else style.OFF_TEXT_OPACITY;
        }
    };

    /// `name`: already translated, for screen readers.
    /// `base`: the part's layout, background and padding.
    /// `inset`: that padding's left and top, where its absolute children start.
    pub fn open(context: *ui.Frame, key: ui.Key, name: []const u8, base: ui.Style, inset: [2]f32, state: State) !Part {
        const ui_state = context.ui();
        _ = try ui_state.state.getOrCreate(.measured, ui_state.allocator, key.hash());
        const is_hidden = state.isHidden();
        const part_style = try context.arena().create(ui.Style);
        part_style.* = base.with(.{
            // A Button centres its content, which pushes a row with a growing name off its right edge.
            .justify = .start,
            .border_width = .all(PART_BORDER),
            .border_color = if (state.is_selected or state.is_lit) .accent else .transparent,
            .radius = .{ .fixed = PART_RADIUS },
            .opacity = if (is_hidden) 0 else 1,
            .hover = if (is_hidden or !state.is_offered) &.{ .state_layer = 0 } else &.{ .border_color = .accent, .state_layer = 0 },
            .active = &.{ .state_layer = 0 },
        });
        const button = Button{ .key = key, .style = part_style };
        const response = try button.openResponse(context);
        try ui_state.setAccessibilityName(response.id, name);
        if (response.hovered and !is_hidden and state.is_offered) ui_state.requestCursor(.pointer);
        return .{ .button = button, .state = state, .inset = inset, .is_hovered = response.hovered, .is_clicked = response.clicked and state.is_offered };
    }

    pub fn close(self: Part, context: *ui.Frame) !void {
        const is_outlined = self.is_hovered or self.state.is_selected or self.state.is_lit;
        if (!self.state.is_shown and !self.state.isHidden() and !is_outlined) {
            const box = widgets.measuredBox(context.ui(), self.button.key);
            // First frame: not laid out yet, so draw once more with its real size.
            if (box.w() == 0) {
                context.requestRedraw();
            } else {
                try widgets.dashedOutline(context, widgets.partKey(self.button.key, .outline), .{ box.w(), box.h() }, self.inset);
            }
        }
        try self.button.close(context);
    }
};

/// What a preview's header shows.
pub const HeaderLook = struct {
    theme: *const Theme,
    /// Borrowed for the draw.
    title: []const u8,
    /// Muted after the title; borrowed for the draw, empty for none.
    count: []const u8 = "",
    scale: f32,
};

/// Which of a preview's parts is selected, and the parts list that picks one; `Kind` is the tab's enum of parts, with a `label` in English.
pub fn Picker(comptime Kind: type) type {
    return struct {
        part_key: ui.Key,
        selected: Kind,
        /// The section holding the parts list, scrolled to when a part is clicked on the preview; null when the preview sits in it.
        settings_section: ?ui.Key = null,
        /// The stage's Show Off: off parts are drawn as ghosts.
        shows_off: bool = false,
        /// The part whose row was lit last frame, lit on the preview too.
        lit: ?Kind = null,
        /// The header was hovered last frame, outlining the frame it selects.
        is_header_hovered: bool = false,

        const Self = @This();

        /// One part's row in the parts list.
        pub const Row = struct {
            part: Kind,
            /// English; translated when drawn.
            label: []const u8,
            is_shown: bool,
            /// The dot's colour, e.g. the part's text colour.
            color: u32,
            /// A rule goes above it.
            starts_group: bool = false,
        };

        /// As Part.open, keyed for `part`; a click picks it.
        pub fn openPart(self: *Self, window: *Window, context: *ui.Frame, base: ui.Style, inset: [2]f32, part: Kind, is_shown: bool) !Part {
            const open: Part = try .open(context, self.keyOf(part), lang.text(part.label()), base, inset, self.stateOf(part, is_shown));
            if (open.is_clicked) try self.pick(window, context, part);
            return open;
        }

        /// A panel's header bar, clicked to pick `part`; its texts are in the configuration window's font in either theme.
        pub fn header(self: *Self, window: *Window, context: *ui.Frame, part: Kind, key: ui.Key, look: HeaderLook) !void {
            const button = Button{ .key = self.keyOf(part), .style = &style.panel_header_part };
            const response = try button.openResponse(context);
            try context.ui().setAccessibilityName(response.id, lang.text(part.label()));
            if (response.hovered) context.ui().requestCursor(.pointer);
            try headerBar(context, key, look);
            try button.close(context);
            if (response.clicked) try self.pick(window, context, part);
            if (response.hovered != self.is_header_hovered) {
                self.is_header_hovered = response.hovered;
                context.requestRedraw();
            }
        }

        /// Whether the frame around the whole preview is outlined as `part`, the one its header selects.
        pub fn isFrameOutlined(self: *const Self, part: Kind) bool {
            return self.selected == part or self.lit == part or self.is_header_hovered;
        }

        pub fn stateOf(self: *const Self, part: Kind, is_shown: bool) Part.State {
            return .{ .is_shown = is_shown, .is_selected = self.selected == part, .is_lit = self.lit == part, .shows_off = self.shows_off };
        }

        /// State.contentOpacity for `part`.
        pub fn contentOpacity(self: *const Self, part: Kind, is_shown: bool) f32 {
            return self.stateOf(part, is_shown).contentOpacity();
        }

        pub fn keyOf(self: *const Self, part: Kind) ui.Key {
            return self.part_key.indexed(@backingInt(part));
        }

        pub fn select(self: *Self, context: *ui.Frame, part: Kind) void {
            if (self.selected == part) return;
            self.selected = part;
            context.requestRedraw();
        }

        /// Selects a part clicked on the preview, and scrolls to settings_section even when it was already selected.
        pub fn pick(self: *Self, window: *Window, context: *ui.Frame, part: Kind) !void {
            self.select(context, part);
            const section = self.settings_section orelse return;
            try window.widgets.scrollTabToSection(context, section.hash());
        }

        /// Fits the longest of `rows`' names in the chosen language, within style's limits.
        pub fn listWidth(context: *ui.Frame, rows: []const Row) !f32 {
            var widest: f32 = 0;
            for (rows) |row| widest = @max(widest, try widgets.textWidth(context, lang.text(row.label), &style.part_row_label_selected));
            return std.math.clamp(@ceil(widest + PART_NAME_SURROUND), style.PART_LIST_WIDTH, style.PART_LIST_MAX_WIDTH);
        }

        /// One row per part: its dot and name, which select it, then the switch `draw_switch` draws for it, named after the part.
        pub fn partList(self: *Self, window: *Window, context: *ui.Frame, rows: []const Row, comptime draw_switch: fn (*Window, *ui.Frame, Kind) anyerror!void) !void {
            const name_room = try listWidth(context, rows) - PART_NAME_SURROUND;
            var lit_part: ?Kind = null;
            for (rows, 0..) |row, index| {
                if (index > 0 and row.starts_group) try context.e(Rect{ .key = self.rowKey(row.part).indexed(3), .style = &style.part_list_divider });
                if (try self.partRow(window, context, row, name_room, draw_switch)) lit_part = row.part;
            }
            if (lit_part != self.lit) {
                self.lit = lit_part;
                context.requestRedraw();
            }
        }

        /// Returns whether it's lit: the cursor is anywhere in last frame's box, since knots only hovers the innermost element.
        fn partRow(self: *Self, window: *Window, context: *ui.Frame, row: Row, name_room: f32, comptime draw_switch: fn (*Window, *ui.Frame, Kind) anyerror!void) !bool {
            const arena = context.arena();
            const ui_state = context.ui();
            const key = self.rowKey(row.part);
            const line_key = key.indexed(4);
            _ = try ui_state.state.getOrCreate(.measured, ui_state.allocator, line_key.hash());
            const mouse = ui_state.input.mouse_pos;
            const is_lit = widgets.measuredBox(ui_state, line_key).contains(.{ @floatCast(mouse[0]), @floatCast(mouse[1]) });
            const is_selected = self.selected == row.part;
            const line_style = if (is_lit) &style.part_row_lit else if (is_selected) &style.part_row_selected else &style.part_row;
            // Interactive, so the cursor leaving the row redraws it unlit.
            _ = try ui_state.openStyled(line_key, .{ .base = &Rect.base.root, .user = line_style }, .{}, .{ .interactive = true });
            const line = Rect{ .key = line_key, .style = line_style };
            const button = Button{ .key = key, .style = &style.part_row_button };
            const response = try button.openResponse(context);
            const shown = lang.text(row.label);
            window.search.captureText(shown);
            try ui_state.setAccessibilityName(response.id, shown);
            if (response.hovered) ui_state.requestCursor(.pointer);
            const dot = try arena.create(ui.Style);
            dot.* = if (row.is_shown) style.part_dot.with(.{ .background = color_convert.solid(row.color) }) else style.part_dot_off;
            try context.e(Rect{ .key = widgets.partKey(key, .dot), .style = dot });
            const label_style = if (is_selected) &style.part_row_label_selected else if (row.is_shown) &style.part_row_label else &style.part_row_label_off;
            try context.e(Text{ .selectable = false, .key = widgets.partKey(key, .label), .content = try widgets.fittedText(context, shown, label_style, name_room), .style = label_style });
            try button.close(context);
            const previous_name = window.widgets.useControlName(shown);
            try draw_switch(window, context, row.part);
            _ = window.widgets.useControlName(previous_name);
            try line.close(context);
            if (response.clicked) self.select(context, row.part);
            return is_lit;
        }

        fn rowKey(self: *const Self, part: Kind) ui.Key {
            return self.part_key.indexed(ROW_KEY_INDEX).indexed(@backingInt(part));
        }
    };
}

/// `pixels` real pixels at `scale`.
pub fn scaled(scale: f32, pixels: i32) f32 {
    return @as(f32, @floatFromInt(pixels)) * scale;
}

/// A panel's frame in `theme`'s colours at `scale`, sized by `size`'s width and height or padding.
pub fn frameStyle(arena: std.mem.Allocator, theme: *const Theme, scale: f32, opacity: u8, is_outlined: bool, size: ui.Style) !*const ui.Style {
    const frame = try arena.create(ui.Style);
    frame.* = size.with(.{
        .direction = .column,
        .background = color_convert.solid(theme.colors.background),
        .border_width = .all(1),
        .border_color = if (is_outlined) .accent else color_convert.solid(theme.colors.border),
        .radius = .{ .fixed = scaled(scale, @intCast(theme.window_radius)) },
        .opacity = @as(f32, @floatFromInt(opacity)) / 255.0,
        .overflow = .hidden,
    });
    return frame;
}

/// One of the shared glyphs in a `side`-pixel square, as the panels draw it.
pub fn panelGlyph(context: *ui.Frame, key: ui.Key, glyph: glyphs.Glyph, side: f32, argb: u32) !void {
    const arena = context.arena();
    const glyph_style = try arena.create(ui.Style);
    glyph_style.* = .{ .width = .fixed(side), .height = .fixed(side) };
    try context.e(Canvas{ .key = key, .commands = try glyphs.commands(arena, glyph, side, color_convert.fromArgb(argb).value), .style = glyph_style });
}

/// The rate the previews show for `kind`, per `unit`, which is null for DPS.
pub fn sampleRate(kind: stat_text.Kind, unit: ?activity.RateUnit) f32 {
    const sample = SAMPLE_RATES.get(kind);
    const period = unit orelse return sample;
    return sample * period.seconds() / std.time.s_per_min;
}

/// The trend's mark, holding steady, as the panels and thumbnails draw it beside text `font_size` pixels tall in the preview.
pub fn trendMark(context: *ui.Frame, key: ui.Key, font_size: f32, opacity: f32) !void {
    const arena = context.arena();
    const mark: trend_mark.Mark = .forFont(.steady, font_size);
    var row_color = color_convert.fromArgb(mark.color()).value;
    row_color[3] *= opacity;
    var rows: std.ArrayList(Canvas.DrawCmd) = .empty;
    for (0..@intCast(mark.height())) |index| {
        const row: i32 = @intCast(index);
        const inset = mark.rowInset(row) orelse continue;
        try rows.append(arena, .{ .fill_rect = .{ .x = @floatFromInt(inset), .y = @floatFromInt(row), .w = @floatFromInt(mark.width - 2 * inset), .h = 1, .color = row_color } });
    }
    const mark_style = try arena.create(ui.Style);
    mark_style.* = .{ .width = .fixed(@floatFromInt(mark.width)), .height = .fixed(@floatFromInt(mark.height())) };
    try context.e(Canvas{ .key = key, .commands = rows.items, .style = mark_style });
}

/// The bar's glyphs and texts, then its divider, part of which underlines the title in EVE's look.
pub fn headerBar(context: *ui.Frame, key: ui.Key, look: HeaderLook) !void {
    const arena = context.arena();
    const theme = look.theme;
    const scale = look.scale;
    const padding_x: f32 = switch (theme.header.kind) {
        .chevron_first => scaled(scale, CHEVRON_PADDING_X),
        // The frame's border makes up the rest.
        .window_buttons => scaled(scale, theme.padding_x) - 1,
    };
    const bar_style = try arena.create(ui.Style);
    bar_style.* = .{ .width = .grow(), .direction = .column, .background = color_convert.solid(theme.colors.chrome) };
    const bar = Rect{ .key = key, .style = bar_style };
    _ = try bar.open(context);

    const row_style = try arena.create(ui.Style);
    row_style.* = .{
        .width = .grow(),
        .height = .fixed(scaled(scale, theme.header.height) - 1),
        .direction = .row,
        .@"align" = .center,
        .gap = scaled(scale, HEADER_GAP),
        .padding = .xy(padding_x, 0),
    };
    const row = Rect{ .key = key.indexed(1), .style = row_style };
    _ = try row.open(context);
    if (theme.header.kind == .chevron_first) try headerGlyph(context, key.indexed(2), theme.glyphs.expanded, look);
    const title_style = try widgets.textStyle(arena, theme.colors.title, scaled(scale, theme.fonts.title.size), .{ .is_bold = std.mem.eql(u8, theme.fonts.title.face, palette.SEMIBOLD_FACE) });
    try context.e(Text{ .selectable = false, .key = key.indexed(3), .content = look.title, .style = title_style });
    if (look.count.len > 0) try context.e(Text{ .selectable = false, .key = key.indexed(4), .content = look.count, .style = try widgets.textStyle(arena, theme.colors.muted, scaled(scale, theme.fonts.small.size), .{}) });
    if (theme.header.kind == .window_buttons) {
        try context.e(Rect{ .key = key.indexed(5), .style = &HEADER_SPACER });
        for ([_]glyphs.Glyph{ theme.glyphs.menu, theme.glyphs.unlocked, theme.glyphs.expanded }, 6..) |glyph, index| try headerGlyph(context, key.indexed(index), glyph, look);
    }
    try row.close(context);

    const title_width = @ceil(try widgets.textWidth(context, look.title, title_style));
    const divider = Rect{ .key = key.indexed(9), .style = &HEADER_DIVIDER };
    _ = try divider.open(context);
    try dividerRun(context, key.indexed(10), .fixed(padding_x), theme.colors.divider);
    try dividerRun(context, key.indexed(11), .fixed(title_width), theme.header.underline orelse theme.colors.divider);
    try dividerRun(context, key.indexed(12), .grow(), theme.colors.divider);
    try divider.close(context);
    try bar.close(context);
}

fn headerGlyph(context: *ui.Frame, key: ui.Key, glyph: glyphs.Glyph, look: HeaderLook) !void {
    try panelGlyph(context, key, glyph, scaled(look.scale, glyphs.ICON_SIZE), look.theme.header.glyph);
}

fn dividerRun(context: *ui.Frame, key: ui.Key, width: Sizing, argb: u32) !void {
    const run_style = try context.arena().create(ui.Style);
    run_style.* = .{ .width = width, .height = .fixed(1), .background = color_convert.solid(argb) };
    try context.e(Rect{ .key = key, .style = run_style });
}

/// "Preview" and the scale on the left, Show Off at the right.
fn stageTools(context: *ui.Frame, key: ui.Key, scale: f32, shows_off: ?*bool) !void {
    const row = Rect{ .key = key, .style = &style.bench_tools };
    _ = try row.open(context);
    const percent: u32 = @intFromFloat(@round(scale * 100));
    const caption = try context.arena().print("{s} \u{00B7} {d}%", .{ lang.text("Preview"), percent });
    try context.e(Text{ .selectable = false, .key = key.indexed(1), .content = caption, .style = &style.bench_tools_text });
    if (shows_off) |is_on| try showOffButton(context, key, is_on);
    try row.close(context);
}

/// `key` is stageTools' own.
fn showOffButton(context: *ui.Frame, key: ui.Key, shows_off: *bool) !void {
    const button = Button{ .key = key.indexed(2), .style = if (shows_off.*) &style.bench_eye_on else &style.bench_eye };
    const response = try button.openResponse(context);
    const label = lang.text("Show Off");
    try context.ui().setAccessibility(response.id, .{ .role = .checkbox, .name = label, .state = .{ .checked = shows_off.* } });
    const glyph_key = key.indexed(3);
    try context.e(Canvas{
        .key = glyph_key,
        .commands = try glyphs.commands(context.arena(), .eye, glyphs.TAB_SIZE, (if (shows_off.*) style.TEXT else style.MUTED).value),
        .style = &style.bench_eye_glyph,
    });
    try context.e(Text{ .selectable = false, .key = key.indexed(4), .content = label });
    try button.close(context);
    if (!response.clicked) return;
    shows_off.* = !shows_off.*;
    context.requestRedraw();
}
