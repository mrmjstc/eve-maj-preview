//! The Alert History tab's preview: the panel with sample alerts, in history_look's look; main thread only.
const std = @import("std");
const ui = @import("ui");
const config = @import("../../../../config.zig");
const notification = @import("../../../../notifications/notification.zig");
const history_look = @import("../../../../panels/history_look.zig");
const list_look = @import("../../../../panels/list_look.zig");
const panel_look = @import("../../../../panels/panel_look.zig");
const theme_mod = @import("../../../../panels/theme.zig");
const color = @import("../../../../util/color.zig");
const color_convert = @import("../../color_convert.zig");
const names = @import("../alerts/names.zig");
const panel_preview = @import("../panel_preview.zig");
const preview_scene = @import("../preview_scene.zig");
const widgets = @import("../../widgets.zig");
const lang = @import("../../../../lang/lang.zig");
const window_mod = @import("../../window.zig");

const Button = ui.component.Button;
const Rect = ui.component.Rect;
const Text = ui.component.Text;
const Theme = theme_mod.Theme;
const Window = window_mod.Window;

const ROW_KEY: ui.Key = .str("knots.notification_history.row");
const CHIP_KEY: ui.Key = .str("knots.notification_history.chip");
const CHIP_LINE_KEY: ui.Key = .str("knots.notification_history.chip_line");

/// Newest first, at least one per category and one of them merged; the first two not yet looked at.
const SAMPLES = [_]Sample{
    .{ .name = "Pilot Alpha", .notification_type = .fleet_invite, .text = "Fleet invite", .age_ms = 20_000, .is_new = true },
    .{ .name = "Pilot Echo", .notification_type = .taking_damage, .text = "Taking damage", .age_ms = 95_000, .is_new = true },
    .{ .name = "Pilot Foxtrot", .notification_type = .cargo_full, .text = "Cargo hold full", .age_ms = 4 * 60_000, .merged_count = 3 },
    .{ .name = "Pilot Bravo", .notification_type = .docking, .text = "Docked", .age_ms = 12 * 60_000 },
    .{ .name = "Pilot Golf", .notification_type = .chat_intel, .text = "Perimeter (2 jumps): spike 10", .age_ms = 40 * 60_000 },
    .{ .name = "Pilot Charlie", .notification_type = .system_change, .text = "Jumped to Perimeter", .age_ms = 2 * 3_600_000 },
    .{ .name = "Pilot Delta", .notification_type = .cycle_exclusion, .text = "Excluded from cycling", .age_ms = 3 * 3_600_000 },
};

const Sample = struct {
    name: []const u8,
    notification_type: notification.Kind,
    text: []const u8,
    age_ms: u64,
    /// Shown as one row with a count while merging is on.
    merged_count: usize = 1,
    /// Arrived since the cursor last left the panel.
    is_new: bool = false,
};

/// The preview's colours and text sizes, read from the edited settings.
const Look = struct {
    theme: *const Theme,
    /// One per sample, in SAMPLES order, so unique colours differ row to row.
    name_colors: [SAMPLES.len]u32,
    name_size: f32,
    small_size: f32,
    /// The chips' and divider's font size: the header's small font at the preview's scale.
    chip_size: f32,
    row_height: i32,
    scale: f32,

    /// `pixels` real pixels at the preview's scale.
    fn scaled(self: *const Look, pixels: i32) f32 {
        return panel_preview.scaled(self.scale, pixels);
    }

    /// Before a row's message, whose gap from the name is wider than the row's own.
    fn messageInset(self: *const Look) f32 {
        return self.scaled(self.theme.rows.message_gap - history_look.TEXT_GAP);
    }
};

/// What a sample row keys under its own key.
const RowPart = enum(usize) { slot = 1, tile, glyph, name, middle, message, pill, time };

/// The panel as tall as its samples, over a client.
pub fn show(window: *Window, context: *ui.Frame, scene: *const preview_scene.Scene) !void {
    const arena = context.arena();
    const profile = window.session.profile().target;
    const history_settings = &profile.history_panel;
    const theme = theme_mod.chosen(profile.panel_theme);
    var shown_buffer: [SAMPLES.len]usize = undefined;
    const shown = shownSamples(history_settings, &shown_buffer);
    const row_height = history_look.rowHeight(theme, history_settings);

    // At real size first, as the chips decide the height that decides the scale.
    const chip_layout = history_look.layOutChips(try chipWidths(context, theme), history_settings.width, theme.header.height);
    const rows_top = if (history_settings.show_category_filters) chip_layout.bottom else theme.header.height;
    const height = previewHeight(theme, history_settings, row_height, rows_top, shown);
    const look = lookOf(arena, profile, row_height, scene.scaleFor(.{ @floatFromInt(history_settings.width), @floatFromInt(height) }));

    try scene.backdrop(window, context);
    const panel_style = try panel_preview.frameStyle(arena, theme, look.scale, history_settings.opacity, false, .{
        .width = .fixed(look.scaled(history_settings.width)),
        .height = .fixed(look.scaled(height)),
    });
    const panel = Rect{ .key = .src(@src()), .style = panel_style };
    _ = try panel.open(context);
    try panel_preview.headerBar(context, .src(@src()), .{ .theme = theme, .title = history_look.HEADER_TEXT, .scale = look.scale });
    if (history_settings.show_category_filters) try chips(window, context, &chip_layout, &look);
    try rows(window, context, shown, &look);
    try panel.close(context);
}

/// The samples the panel would list: filtered by category, as many as max_rows allows.
fn shownSamples(history_settings: *const config.HistoryPanel, out: *[SAMPLES.len]usize) []const usize {
    var shown_count: usize = 0;
    for (SAMPLES, 0..) |sample, index| {
        if (shown_count >= history_settings.max_rows) break;
        if (!history_look.showsCategory(history_settings, notification.categoryOf(sample.notification_type))) continue;
        out[shown_count] = index;
        shown_count += 1;
    }
    return out[0..shown_count];
}

/// Each chip's width in real pixels, from its texts.
fn chipWidths(context: *ui.Frame, theme: *const Theme) ![history_look.CATEGORY_COUNT]i32 {
    const arena = context.arena();
    const text_style = try widgets.textStyle(arena, theme.colors.text, @floatFromInt(theme.fonts.small.size), .{});
    var widths: [history_look.CATEGORY_COUNT]i32 = undefined;
    for (&widths, history_look.CATEGORY_ORDER) |*width, category| {
        const label_width = @ceil(try widgets.textWidth(context, history_look.categoryLabel(category), text_style));
        const count_width = @ceil(try widgets.textWidth(context, try countText(arena, category), text_style));
        width.* = history_look.chipWidth(@intFromFloat(label_width), @intFromFloat(count_width));
    }
    return widths;
}

/// Just tall enough for the chips and samples or the empty text, leaving no blank space.
fn previewHeight(theme: *const Theme, history_settings: *const config.HistoryPanel, row_height: i32, rows_top: i32, shown: []const usize) i32 {
    const row_count: i32 = @intCast(@max(1, shown.len));
    const new_count = newCount(shown);
    const has_earlier = new_count > 0 and new_count < shown.len;
    const fitted = rows_top + theme.rows.filter_gap + row_count * row_height + (if (has_earlier) history_look.EARLIER_HEIGHT else 0) + theme.rows.bottom_gap;
    return @min(fitted, history_settings.height);
}

fn newCount(shown: []const usize) usize {
    var count: usize = 0;
    for (shown) |index| {
        if (SAMPLES[index].is_new) count += 1;
    }
    return count;
}

/// Unique name colours are picked for the sample names, as the panel would for these characters.
fn lookOf(arena: std.mem.Allocator, profile: *const config.Config, row_height: i32, scale: f32) Look {
    const theme = theme_mod.chosen(profile.panel_theme);
    const font_size = profile.history_panel.font_size;
    const uses_unique_names = profile.panelColors().uses_unique_name_colors;
    var character_colors: color.AutoColors = .{};
    var name_colors: [SAMPLES.len]u32 = undefined;
    for (SAMPLES, &name_colors) |sample, *name_color| {
        const plain_name = if (sample.is_new) theme.colors.active_name else theme.colors.text;
        name_color.* = if (uses_unique_names) character_colors.colorFor(arena, sample.name, &.{}) else plain_name;
    }
    return .{
        .theme = theme,
        .name_colors = name_colors,
        .name_size = panel_preview.scaled(scale, font_size),
        .small_size = panel_preview.scaled(scale, list_look.smallFontSize(font_size)),
        .chip_size = panel_preview.scaled(scale, theme.fonts.small.size),
        .row_height = row_height,
        .scale = scale,
    };
}

/// The category chips, wrapped as the panel wraps them.
fn chips(window: *Window, context: *ui.Frame, chip_layout: *const history_look.ChipLayout, look: *const Look) !void {
    const arena = context.arena();
    const bar_style = try arena.create(ui.Style);
    bar_style.* = .{
        .width = .grow(),
        .direction = .column,
        .gap = look.scaled(history_look.CHIP_GAP),
        .padding = .init(look.scaled(history_look.CHIPS_PADDING_TOP), look.scaled(history_look.CHIPS_PADDING_X), look.scaled(history_look.CHIPS_PADDING_BOTTOM), look.scaled(history_look.CHIPS_PADDING_X)),
        .border_width = .edges(0, 0, 1, 0),
        .border_color = color_convert.solid(look.theme.colors.divider),
    };
    const bar = Rect{ .key = .src(@src()), .style = bar_style };
    _ = try bar.open(context);
    const line_style = try arena.create(ui.Style);
    line_style.* = .{ .direction = .row, .gap = look.scaled(history_look.CHIP_GAP) };
    var first: usize = 0;
    while (first < history_look.CATEGORY_COUNT) {
        var last = first + 1;
        while (last < history_look.CATEGORY_COUNT and chip_layout.boxes[last].top == chip_layout.boxes[first].top) last += 1;
        const line = Rect{ .key = CHIP_LINE_KEY.indexed(first), .style = line_style };
        _ = try line.open(context);
        for (history_look.CATEGORY_ORDER[first..last]) |category| try chip(window, context, category, look);
        try line.close(context);
        first = last;
    }
    try bar.close(context);
}

/// Lit while its category shows, which a click switches as on the panel.
fn chip(window: *Window, context: *ui.Frame, category: notification.Category, look: *const Look) !void {
    const arena = context.arena();
    const history = window.session.profile().child("history_panel");
    const key = CHIP_KEY.indexed(@backingInt(category));
    const theme = look.theme;
    const is_on = history_look.isCategoryEnabled(history.target, category);
    const fill = if (is_on) theme.chips.fill else theme.colors.background;
    const label_color = if (is_on) theme.colors.text else theme.colors.muted;
    const chip_style = try arena.create(ui.Style);
    chip_style.* = .{
        .height = .fixed(look.scaled(history_look.CHIP_HEIGHT)),
        .direction = .row,
        .@"align" = .center,
        .gap = look.scaled(history_look.CHIP_TEXT_GAP),
        .padding = .xy(look.scaled(history_look.CHIP_PADDING_X), 0),
        .radius = .{ .fixed = look.scaled(@intCast(theme.chips.radius)) },
        .background = color_convert.solid(fill),
        .border_width = .all(1),
        .border_color = color_convert.solid(if (is_on) theme.chips.border else theme.chips.off_border),
        .hover = &.{ .border_color = .accent, .state_layer = 0 },
        .active = &.{ .state_layer = 0 },
    };
    const button = Button{ .key = key, .style = chip_style };
    const response = try button.openResponse(context);
    try context.ui().setAccessibility(response.id, .{ .role = .checkbox, .name = lang.text(names.ofCategory(category)), .state = .{ .checked = is_on } });
    if (response.hovered) context.ui().requestCursor(.pointer);
    const diameter = look.scaled(2 * history_look.CHIP_DOT_RADIUS);
    const dot_style = try arena.create(ui.Style);
    dot_style.* = .{
        .width = .fixed(diameter),
        .height = .fixed(diameter),
        .radius = .{ .fixed = diameter / 2 },
        .background = color_convert.solid(if (is_on) history_look.categoryColor(theme, category) else theme.chips.border),
    };
    try context.e(Rect{ .key = key.indexed(20), .style = dot_style });
    try context.e(Text{ .selectable = false, .key = key.indexed(21), .content = history_look.categoryLabel(category), .style = try widgets.textStyle(arena, label_color, look.chip_size, .{}) });
    try context.e(Text{ .selectable = false, .key = key.indexed(22), .content = try countText(arena, category), .style = try widgets.textStyle(arena, history_look.chipCountColor(label_color, fill), look.chip_size, .{}) });
    try button.close(context);
    if (!response.clicked) return;
    switch (category) {
        inline else => |switched| history.set("show_" ++ @tagName(switched), !is_on),
    }
}

/// How many sample alerts are in `category`; in `arena`.
fn countText(arena: std.mem.Allocator, category: notification.Category) ![]const u8 {
    var count: usize = 0;
    for (SAMPLES) |sample| {
        if (notification.categoryOf(sample.notification_type) == category) count += sample.merged_count;
    }
    return arena.print("{d}", .{count});
}

/// The shown samples, with "Earlier" after the new ones.
fn rows(window: *Window, context: *ui.Frame, shown: []const usize, look: *const Look) !void {
    const arena = context.arena();
    const theme = look.theme;
    const body_style = try arena.create(ui.Style);
    body_style.* = .{
        .width = .grow(),
        .height = .grow(),
        .direction = .column,
        .padding = .init(look.scaled(theme.rows.filter_gap), 0, 0, 0),
    };
    const body = Rect{ .key = .src(@src()), .style = body_style };
    _ = try body.open(context);
    if (shown.len == 0) {
        const row_style = try arena.create(ui.Style);
        row_style.* = rowStyle(look).with(.{ .padding = .xy(look.scaled(theme.padding_x), 0) });
        const row = Rect{ .key = .src(@src()), .style = row_style };
        _ = try row.open(context);
        try context.e(Text{ .selectable = false, .key = .src(@src()), .content = history_look.ALL_FILTERED_TEXT, .style = try widgets.textStyle(arena, theme.colors.muted, look.name_size, .{}) });
        try row.close(context);
    }
    var follows_new = false;
    for (shown) |index| {
        if (follows_new and !SAMPLES[index].is_new) try earlier(context, look);
        follows_new = SAMPLES[index].is_new;
        try sampleRow(window, context, index, look);
    }
    try body.close(context);
}

fn rowStyle(look: *const Look) ui.Style {
    return .{
        .width = .grow(),
        .height = .fixed(look.scaled(look.row_height)),
        .direction = .row,
        .@"align" = .center,
        .gap = look.scaled(history_look.TEXT_GAP),
        .overflow = .hidden,
    };
}

/// `index`: in SAMPLES.
fn sampleRow(window: *Window, context: *ui.Frame, index: usize, look: *const Look) !void {
    const arena = context.arena();
    const theme = look.theme;
    const sample = SAMPLES[index];
    const row_style = try arena.create(ui.Style);
    row_style.* = rowStyle(look).with(.{ .padding = .xy(look.scaled(theme.rows.padding_x), 0) });
    const key = ROW_KEY.indexed(index);
    const row = Rect{ .key = key, .style = row_style };
    _ = try row.open(context);
    try tileSlot(context, key, notification.categoryOf(sample.notification_type), look);
    try rowTexts(window, context, key, index, look);
    if (window.session.profile().target.history_panel.show_timestamp) {
        const time_text = panel_look.relativeTime(try arena.create([panel_look.TIME_TEXT_MAX]u8), sample.age_ms);
        try context.e(Text{ .selectable = false, .key = rowKey(key, .time), .content = time_text, .style = try widgets.textStyle(arena, theme.colors.muted, look.small_size, .{}) });
    }
    try row.close(context);
}

/// The category's glyph on its tile.
fn tileSlot(context: *ui.Frame, key: ui.Key, category: notification.Category, look: *const Look) !void {
    const arena = context.arena();
    const theme = look.theme;
    // The row's gap is the one between its texts, so the slot makes up the wider one after the tile.
    const slot_style = try arena.create(ui.Style);
    slot_style.* = .{ .width = .fixed(look.scaled(theme.rows.tile_size + theme.rows.tile_gap - history_look.TEXT_GAP)), .direction = .row };
    const slot = Rect{ .key = rowKey(key, .slot), .style = slot_style };
    _ = try slot.open(context);
    const tile_side = look.scaled(theme.rows.tile_size);
    const tile_style = try arena.create(ui.Style);
    tile_style.* = .{
        .width = .fixed(tile_side),
        .height = .fixed(tile_side),
        .justify = .center,
        .@"align" = .center,
        .radius = .{ .fixed = look.scaled(@intCast(theme.radius)) },
        .background = if (theme.rows.has_tile_fill) color_convert.solid(history_look.tileColor(theme, category)) else .transparent,
    };
    const tile = Rect{ .key = rowKey(key, .tile), .style = tile_style };
    _ = try tile.open(context);
    try panel_preview.panelGlyph(context, rowKey(key, .glyph), history_look.categoryGlyph(category), look.scaled(history_look.TILE_GLYPH_SIZE), history_look.categoryColor(theme, category));
    try tile.close(context);
    try slot.close(context);
}

/// The character's name, then the alert's message and how many it stands for.
fn rowTexts(window: *Window, context: *ui.Frame, key: ui.Key, index: usize, look: *const Look) !void {
    const arena = context.arena();
    const theme = look.theme;
    const profile = window.session.profile().target;
    const sample = SAMPLES[index];
    try context.e(Text{ .selectable = false, .key = rowKey(key, .name), .content = sample.name, .style = try widgets.textStyle(arena, look.name_colors[index], look.name_size, .{ .is_bold = theme.fonts.has_bold_names }) });
    // Takes the room left and clips a long message, so the timestamp keeps its place.
    const middle_style = try arena.create(ui.Style);
    middle_style.* = .{ .width = .grow(), .direction = .row, .@"align" = .center, .gap = look.scaled(history_look.TEXT_GAP), .padding = .init(0, 0, 0, look.messageInset()), .overflow = .hidden };
    const middle = Rect{ .key = rowKey(key, .middle), .style = middle_style };
    _ = try middle.open(context);
    const message_style = try widgets.textStyle(arena, history_look.messageColor(theme, &profile.notifications, sample.notification_type), look.name_size, .{});
    const merged = if (profile.history_panel.merge_enabled and sample.merged_count > 1) history_look.mergedText(try arena.create([history_look.COUNT_TEXT_MAX]u8), sample.merged_count) else null;
    const count_style = try widgets.textStyle(arena, theme.colors.secondary, look.small_size, .{});
    const count_width = if (merged) |count| try widgets.textWidth(context, count, count_style) + 2 * look.scaled(history_look.MERGED_PADDING_X) + look.scaled(history_look.TEXT_GAP) else 0;
    const message = try widgets.fittedText(context, sample.text, message_style, try middleWidth(context, key) - look.messageInset() - count_width);
    try context.e(Text{ .selectable = false, .key = rowKey(key, .message), .content = message, .style = message_style });
    if (merged) |count| {
        const pill_style = try arena.create(ui.Style);
        pill_style.* = .{
            .background = color_convert.solid(theme.colors.count_fill),
            .radius = .{ .fixed = look.scaled(@intCast(theme.small_radius)) },
            .padding = .xy(look.scaled(history_look.MERGED_PADDING_X), 0),
        };
        try widgets.boxedShownText(context, rowKey(key, .pill), count, pill_style, count_style);
    }
    try middle.close(context);
}

/// What the row's message and merged count had between them last frame; 0 until the row is laid out.
fn middleWidth(context: *ui.Frame, key: ui.Key) !f32 {
    const ui_state = context.ui();
    const middle_key = rowKey(key, .middle);
    if (ui_state.state.get(.measured, middle_key.hash()) == null) context.requestRedraw();
    _ = try ui_state.state.getOrCreate(.measured, ui_state.allocator, middle_key.hash());
    return widgets.measuredBox(ui_state, middle_key).w();
}

fn rowKey(row: ui.Key, part: RowPart) ui.Key {
    return row.indexed(@backingInt(part));
}

/// The divider between the new rows and the rest.
fn earlier(context: *ui.Frame, look: *const Look) !void {
    const arena = context.arena();
    const divider_style = try arena.create(ui.Style);
    divider_style.* = .{
        .width = .grow(),
        .height = .fixed(look.scaled(history_look.EARLIER_HEIGHT)),
        .direction = .row,
        .@"align" = .center,
        .gap = look.scaled(history_look.EARLIER_RULE_GAP),
        .padding = .xy(look.scaled(look.theme.padding_x), 0),
    };
    const divider = Rect{ .key = .src(@src()), .style = divider_style };
    _ = try divider.open(context);
    try context.e(Text{ .selectable = false, .key = .src(@src()), .content = history_look.EARLIER_TEXT, .style = try widgets.textStyle(arena, look.theme.colors.muted, look.chip_size, .{}) });
    try panel_preview.rule(context, .src(@src()), .grow(), look.theme.colors.divider);
    try divider.close(context);
}
