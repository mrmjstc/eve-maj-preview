//! What the previews share: the parts clicked to select them, and the frame and header every panel draws; main thread only.
const std = @import("std");
const ui = @import("ui");
const palette = @import("../../../palette.zig");
const list_look = @import("../../../panels/list_look.zig");
const theme_mod = @import("../../../panels/theme.zig");
const activity = @import("../../../config/activity.zig");
const stat_text = @import("../../../activity/stat_text.zig");
const trend_mark = @import("../../../activity/trend_mark.zig");
const glyphs = @import("../glyphs.zig");
const style = @import("../style.zig");
const widgets = @import("../widgets.zig");
const color_convert = @import("../color_convert.zig");

const Button = ui.component.Button;
const Canvas = ui.component.Canvas;
const Rect = ui.component.Rect;
const Sizing = @typeInfo(@FieldType(ui.Style, "width")).optional.child;
const Text = ui.component.Text;
const Theme = theme_mod.Theme;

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
/// Each rate's sample: DPS per second, the rest per minute.
const SAMPLE_RATES: std.EnumArray(stat_text.Kind, f32) = .init(.{ .incoming_dps = 412, .outgoing_dps = 980, .mining_volume = 21.4, .mining_isk = 107_000, .bounty_isk = 636_700 });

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
        /// Whether a click picks it; false for one whose settings the mode leaves out.
        is_offered: bool = true,

        /// Off and unselected: drawn invisibly, still taking its space.
        pub fn isHidden(self: State) bool {
            return !self.is_shown and !self.is_selected;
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

/// The line over a group's rows; the caller draws the group's name between open and close.
pub const GroupHeading = struct {
    line: Rect,
    theme: *const Theme,
    scale: f32,

    pub fn open(context: *ui.Frame, key: ui.Key, theme: *const Theme, scale: f32, padding_x: f32) !GroupHeading {
        const line_style = try context.arena().create(ui.Style);
        line_style.* = .{
            .width = .grow(),
            .height = .fixed(scaled(scale, list_look.GROUP_HEADING_HEIGHT)),
            .direction = .row,
            .@"align" = .center,
            .gap = scaled(scale, list_look.GROUP_HEADING_GAP),
            .padding = .xy(padding_x, 0),
        };
        const line = Rect{ .key = key, .style = line_style };
        _ = try line.open(context);
        return .{ .line = line, .theme = theme, .scale = scale };
    }

    /// Ends the line with a rule and how many rows are under it.
    pub fn close(self: GroupHeading, context: *ui.Frame, rule_color: u32, row_count: usize) !void {
        const arena = context.arena();
        try rule(context, self.line.key.indexed(20), .grow(), rule_color);
        const count_text = list_look.countText(try arena.create([list_look.COUNT_TEXT_MAX]u8), row_count);
        const count_style = try widgets.textStyle(arena, self.theme.colors.muted, scaled(self.scale, self.theme.fonts.small.size), .{});
        try context.e(Text{ .selectable = false, .key = self.line.key.indexed(21), .content = count_text, .style = count_style });
        try self.line.close(context);
    }
};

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

/// A hairline, a pixel high at any scale.
pub fn rule(context: *ui.Frame, key: ui.Key, width: Sizing, argb: u32) !void {
    const rule_style = try context.arena().create(ui.Style);
    rule_style.* = .{ .width = width, .height = .fixed(1), .background = color_convert.solid(argb) };
    try context.e(Rect{ .key = key, .style = rule_style });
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
    try rule(context, key.indexed(10), .fixed(padding_x), theme.colors.divider);
    try rule(context, key.indexed(11), .fixed(title_width), theme.header.underline orelse theme.colors.divider);
    try rule(context, key.indexed(12), .grow(), theme.colors.divider);
    try divider.close(context);
    try bar.close(context);
}

fn headerGlyph(context: *ui.Frame, key: ui.Key, glyph: glyphs.Glyph, look: HeaderLook) !void {
    try panelGlyph(context, key, glyph, scaled(look.scale, glyphs.ICON_SIZE), look.theme.header.glyph);
}
