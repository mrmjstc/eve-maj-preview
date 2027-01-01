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
const preview_bench = @import("../preview_bench.zig");
const widgets = @import("../../widgets.zig");
const lang = @import("../../../../lang/lang.zig");
const window_mod = @import("../../window.zig");

const Button = ui.component.Button;
const Rect = ui.component.Rect;
const Text = ui.component.Text;
const PART_PADDING = panel_preview.PART_PADDING;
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
const RowPart = enum(usize) { slot = 1, tile, glyph, name, middle, message, pill, count, time, texts };

/// The panel as tall as its samples, over a client.
pub fn show(window: *Window, context: *ui.Frame, bench: *const preview_bench.Bench) !void {
    const arena = context.arena();
    const profile = window.session.profile().target;
    const history_settings = &profile.history_panel;
    const theme = theme_mod.chosen(profile.panel_theme);
    const picker = &window.kept.notification_history.picker;
    var shown_buffer: [SAMPLES.len]usize = undefined;
    const shown = shownSamples(history_settings, &shown_buffer);
    const row_height = history_look.rowHeight(theme, history_settings);

    // At real size first, as the chips decide the height that decides the scale.
    const draws_chips = !picker.stateOf(.category_filters, history_settings.show_category_filters).isHidden();
    const chip_layout = history_look.layOutChips(try chipWidths(context, theme), history_settings.width, theme.header.height);
    const rows_top = if (draws_chips) chip_layout.bottom else theme.header.height;
    const height = previewHeight(theme, history_settings, row_height, rows_top, shown);
    const look = lookOf(arena, profile, row_height, bench.scaleFor(.{ @floatFromInt(history_settings.width), @floatFromInt(height) }));

    try bench.backdrop(window, context);
    const panel_style = try panel_preview.frameStyle(arena, theme, look.scale, history_settings.opacity, picker.isFrameOutlined(.window), .{
        .width = .fixed(look.scaled(history_settings.width)),
        .height = .fixed(look.scaled(height)),
    });
    const panel = Rect{ .key = .src(@src()), .style = panel_style };
    _ = try panel.open(context);
    try picker.header(context, .window, .src(@src()), .{ .theme = theme, .title = history_look.HEADER_TEXT, .scale = look.scale });
    if (draws_chips) try chips(window, context, &chip_layout, &look);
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

/// The category chips as one part, wrapped as the panel wraps them.
fn chips(window: *Window, context: *ui.Frame, chip_layout: *const history_look.ChipLayout, look: *const Look) !void {
    const arena = context.arena();
    const history_settings = &window.session.profile().target.history_panel;
    const padding = look.scaled(PART_PADDING);
    const bar_style = try arena.create(ui.Style);
    // The part's padding and border make up the rest of the panel's.
    const edge = padding + panel_preview.PART_BORDER;
    bar_style.* = .{
        .width = .grow(),
        .direction = .column,
        .padding = .init(look.scaled(history_look.CHIPS_PADDING_TOP) - edge, look.scaled(history_look.CHIPS_PADDING_X) - edge, look.scaled(history_look.CHIPS_PADDING_BOTTOM) - edge, look.scaled(history_look.CHIPS_PADDING_X) - edge),
        .border_width = .edges(0, 0, 1, 0),
        .border_color = color_convert.solid(look.theme.colors.divider),
    };
    const bar = Rect{ .key = .src(@src()), .style = bar_style };
    _ = try bar.open(context);
    const picker = &window.kept.notification_history.picker;
    const is_shown = history_settings.show_category_filters;
    const part = try picker.openPart(context, .{
        .width = .grow(),
        .padding = .all(padding),
        .background = color_convert.solid(look.theme.colors.background),
    }, .{ padding, padding }, .category_filters, is_shown);
    const opacity = picker.contentOpacity(.category_filters, is_shown);
    const lines_style = try arena.create(ui.Style);
    lines_style.* = .{ .width = .grow(), .direction = .column, .gap = look.scaled(history_look.CHIP_GAP) };
    const lines = Rect{ .key = .src(@src()), .style = lines_style };
    _ = try lines.open(context);
    const line_style = try arena.create(ui.Style);
    line_style.* = .{ .direction = .row, .gap = look.scaled(history_look.CHIP_GAP) };
    var first: usize = 0;
    while (first < history_look.CATEGORY_COUNT) {
        var last = first + 1;
        while (last < history_look.CATEGORY_COUNT and chip_layout.boxes[last].top == chip_layout.boxes[first].top) last += 1;
        const line = Rect{ .key = CHIP_LINE_KEY.indexed(first), .style = line_style };
        _ = try line.open(context);
        for (history_look.CATEGORY_ORDER[first..last]) |category| try chip(window, context, category, opacity, look);
        try line.close(context);
        first = last;
    }
    try lines.close(context);
    try part.close(context);
    try bar.close(context);
}

/// Lit while its category shows, which a click switches as on the panel.
/// `opacity`: its part's, which doesn't reach it.
fn chip(window: *Window, context: *ui.Frame, category: notification.Category, opacity: f32, look: *const Look) !void {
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
        .opacity = opacity,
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
        .opacity = opacity,
    };
    try context.e(Rect{ .key = key.indexed(20), .style = dot_style });
    try context.e(Text{ .selectable = false, .key = key.indexed(21), .content = history_look.categoryLabel(category), .style = try widgets.textStyle(arena, label_color, look.chip_size, .{ .opacity = opacity }) });
    try context.e(Text{ .selectable = false, .key = key.indexed(22), .content = try countText(arena, category), .style = try widgets.textStyle(arena, history_look.chipCountColor(label_color, fill), look.chip_size, .{ .opacity = opacity }) });
    try button.close(context);
    if (!response.clicked) return;
    window.kept.notification_history.picker.select(context, .category_filters);
    // Every category shows while the chips are off, whichever are picked.
    if (!history.get("show_category_filters")) return;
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
        try context.e(Text{ .selectable = false, .key = .src(@src()), .content = "All alerts filtered", .style = try widgets.textStyle(arena, theme.colors.muted, look.name_size, .{}) });
        try row.close(context);
    }
    var follows_new = false;
    for (shown, 0..) |index, position| {
        if (follows_new and !SAMPLES[index].is_new) try earlier(context, look);
        follows_new = SAMPLES[index].is_new;
        try sampleRow(window, context, index, position == 0, look);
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

/// A part has one key, so only the first row's texts and timestamp are parts.
/// `index`: in SAMPLES.
fn sampleRow(window: *Window, context: *ui.Frame, index: usize, is_first: bool, look: *const Look) !void {
    const arena = context.arena();
    const theme = look.theme;
    const sample = SAMPLES[index];
    const picker = &window.kept.notification_history.picker;
    const shows_timestamp = window.session.profile().target.history_panel.show_timestamp;
    const has_time_part = is_first and !picker.stateOf(.timestamps, shows_timestamp).isHidden();
    // A part pads its text, so what's beside it gives that back.
    const inset: f32 = if (is_first) look.scaled(PART_PADDING) else 0;
    const row_style = try arena.create(ui.Style);
    row_style.* = rowStyle(look).with(.{
        .padding = .init(0, look.scaled(theme.rows.padding_x) - (if (has_time_part) inset else 0), 0, look.scaled(theme.rows.padding_x)),
    });
    const key = ROW_KEY.indexed(index);
    const row = Rect{ .key = key, .style = row_style };
    _ = try row.open(context);
    try tileSlot(context, key, notification.categoryOf(sample.notification_type), inset, look);

    const texts_style: ui.Style = .{ .width = .grow(), .direction = .row, .@"align" = .center, .gap = look.scaled(history_look.TEXT_GAP), .overflow = .hidden };
    if (is_first) {
        const part = try picker.openPart(context, texts_style.with(.{ .padding = .xy(inset, 0), .background = color_convert.solid(theme.colors.background) }), .{ inset, 0 }, .rows, true);
        try rowTexts(window, context, key, index, look);
        try part.close(context);
    } else {
        const plain_style = try arena.create(ui.Style);
        plain_style.* = texts_style;
        const texts = Rect{ .key = rowKey(key, .texts), .style = plain_style };
        _ = try texts.open(context);
        try rowTexts(window, context, key, index, look);
        try texts.close(context);
    }

    if (shows_timestamp or has_time_part) {
        const time_text = panel_look.relativeTime(try arena.create([panel_look.TIME_TEXT_MAX]u8), sample.age_ms);
        const opacity: f32 = if (is_first) picker.contentOpacity(.timestamps, shows_timestamp) else 1;
        const time = Text{ .selectable = false, .key = rowKey(key, .time), .content = time_text, .style = try widgets.textStyle(arena, theme.colors.muted, look.small_size, .{ .opacity = opacity }) };
        if (is_first) {
            const part = try picker.openPart(context, .{ .padding = .xy(inset, 0), .background = color_convert.solid(theme.colors.background) }, .{ inset, 0 }, .timestamps, shows_timestamp);
            try context.e(time);
            try part.close(context);
        } else {
            try context.e(time);
        }
    }
    try row.close(context);
}

/// The category's glyph on its tile, `inset` closer to the texts after it.
fn tileSlot(context: *ui.Frame, key: ui.Key, category: notification.Category, inset: f32, look: *const Look) !void {
    const arena = context.arena();
    const theme = look.theme;
    // The row's gap is the one between its texts, so the slot makes up the wider one after the tile.
    const slot_style = try arena.create(ui.Style);
    slot_style.* = .{ .width = .fixed(look.scaled(theme.rows.tile_size + theme.rows.tile_gap - history_look.TEXT_GAP) - inset), .direction = .row };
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
    const picker = &window.kept.notification_history.picker;
    try context.e(Text{ .selectable = false, .key = rowKey(key, .name), .content = sample.name, .style = try widgets.textStyle(arena, look.name_colors[index], look.name_size, .{ .is_bold = theme.fonts.has_bold_names }) });
    // Takes the room left and clips a long message, so the timestamp keeps its place.
    const middle_style = try arena.create(ui.Style);
    middle_style.* = .{ .width = .grow(), .direction = .row, .@"align" = .center, .gap = look.scaled(history_look.TEXT_GAP), .padding = .init(0, 0, 0, look.messageInset()), .overflow = .hidden };
    const middle = Rect{ .key = rowKey(key, .middle), .style = middle_style };
    _ = try middle.open(context);
    const merges = profile.history_panel.merge_enabled;
    const has_count = sample.merged_count > 1 and !picker.stateOf(.merge_repeats, merges).isHidden();
    const message_style = try widgets.textStyle(arena, history_look.messageColor(theme, &profile.notifications, sample.notification_type), look.name_size, .{});
    const count_width = if (has_count) widgets.measuredBox(context.ui(), picker.keyOf(.merge_repeats)).w() + look.scaled(history_look.TEXT_GAP) else 0;
    const message = try widgets.fittedText(context, sample.text, message_style, try middleWidth(context, key) - look.messageInset() - count_width);
    try context.e(Text{ .selectable = false, .key = rowKey(key, .message), .content = message, .style = message_style });
    if (has_count) try mergedCount(window, context, key, sample.merged_count, look);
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

fn mergedCount(window: *Window, context: *ui.Frame, key: ui.Key, count: usize, look: *const Look) !void {
    const arena = context.arena();
    const theme = look.theme;
    const merges = window.session.profile().target.history_panel.merge_enabled;
    const picker = &window.kept.notification_history.picker;
    const padding = look.scaled(PART_PADDING);
    const part = try picker.openPart(context, .{ .@"align" = .center, .padding = .xy(padding, 0), .background = color_convert.solid(theme.colors.background) }, .{ padding, 0 }, .merge_repeats, merges);
    const opacity = picker.contentOpacity(.merge_repeats, merges);
    const pill_style = try arena.create(ui.Style);
    pill_style.* = .{
        .background = color_convert.solid(theme.colors.count_fill),
        .radius = .{ .fixed = look.scaled(@intCast(theme.small_radius)) },
        .padding = .xy(look.scaled(history_look.MERGED_PADDING_X), 0),
        .opacity = opacity,
    };
    const pill = Rect{ .key = rowKey(key, .pill), .style = pill_style };
    _ = try pill.open(context);
    const merged = history_look.mergedText(try arena.create([history_look.COUNT_TEXT_MAX]u8), count);
    try context.e(Text{ .selectable = false, .key = rowKey(key, .count), .content = merged, .style = try widgets.textStyle(arena, theme.colors.secondary, look.small_size, .{ .opacity = opacity }) });
    try pill.close(context);
    try part.close(context);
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
    const rule_style = try arena.create(ui.Style);
    rule_style.* = .{ .width = .grow(), .height = .fixed(1), .background = color_convert.solid(look.theme.colors.divider) };
    try context.e(Rect{ .key = .src(@src()), .style = rule_style });
    try divider.close(context);
}
