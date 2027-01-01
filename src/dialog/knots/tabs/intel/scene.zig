//! The Intel tab's scene: a made-up map, with the Intel Panel over it listing the same reports; main thread only.
const std = @import("std");
const ui = @import("ui");
const config = @import("../../../../config.zig");
const history = @import("../../../../notifications/history.zig");
const history_look = @import("../../../../panels/history_look.zig");
const intel_groups = @import("../../../../panels/intel_groups.zig");
const intel_look = @import("../../../../panels/intel_look.zig");
const list_look = @import("../../../../panels/list_look.zig");
const map_look = @import("../../../../panels/map/look.zig");
const map_text = @import("../../../../panels/map/text.zig");
const palette = @import("../../../../palette.zig");
const panel_glyphs = @import("../../../../panels/glyphs.zig");
const panel_look = @import("../../../../panels/panel_look.zig");
const sample = @import("../../../../panels/map/sample.zig");
const segmented = @import("../../../../panels/segmented.zig");
const theme_mod = @import("../../../../panels/theme.zig");
const universe = @import("../../../../map/universe.zig");
const color = @import("../../../../util/color.zig");
const color_convert = @import("../../color_convert.zig");
const panel_preview = @import("../panel_preview.zig");
const preview_bench = @import("../preview_bench.zig");
const widgets = @import("../../widgets.zig");
const window_mod = @import("../../window.zig");

const Distance = history.Distance;
const Placement = intel_groups.Placement;
const REPORTS = sample.REPORTS;
const Rect = ui.component.Rect;
const Text = ui.component.Text;
const Theme = theme_mod.Theme;
const Window = window_mod.Window;

const PANEL_KEY: ui.Key = .str("knots.intel.panel");
const HEADER_KEY: ui.Key = .str("knots.intel.header");
const RANGE_KEY: ui.Key = .str("knots.intel.range");
const HEADING_KEY: ui.Key = .str("knots.intel.heading");
const ROW_KEY: ui.Key = .str("knots.intel.row");
/// Between the panel and the scene's edges.
const PANEL_MARGIN: f32 = 12;
/// How much of the scene's width the panel takes at most, leaving the rest to the map.
const PANEL_MAX_SHARE = 0.46;
/// A panel too wide for that is drawn no smaller than this, and narrower instead.
const LEAST_SCALE = 0.85;
/// The panel's border, which takes no room itself and covers what's under it.
const FRAME_BORDER: f32 = 1;
/// The panel's border and its part's outline, on both sides.
const EDGES: f32 = 2 * (FRAME_BORDER + panel_preview.PART_BORDER);
/// How far a card's dividers stop short of its sides, as on the map.
const CARD_DIVIDER_INSET: i32 = 6;
const SPACER: ui.Style = .{ .width = .grow() };

/// The panel's colours and text sizes, read from the edited settings.
const Look = struct {
    theme: *const Theme,
    settings: *const config.IntelPanel,
    accent_color: u32,
    message_color: u32,
    /// One per report, in REPORTS order, so each system's differs.
    system_colors: [REPORTS.len]u32,
    name_size: f32,
    small_size: f32,
    width: f32,
    /// The room under the panel's top, in real pixels.
    height_limit: i32,
    scale: f32,

    /// `pixels` real pixels at the preview's scale.
    fn scaled(self: *const Look, pixels: i32) f32 {
        return panel_preview.scaled(self.scale, pixels);
    }
};

/// The reports in the order they're listed, and where the rows and headings fit.
const List = struct {
    /// Indices in REPORTS.
    order: [REPORTS.len]usize = undefined,
    placement: Placement,
    /// The rows with room, from the top.
    shown_count: usize = 0,

    /// `room` and `row_height` are in real pixels.
    fn init(look: *const Look, room: i32, row_height: i32) List {
        var self: List = .{ .placement = .empty };
        var count: usize = 0;
        var row_counts: std.EnumArray(Distance, usize) = .initFill(0);
        for (REPORTS, 0..) |report, index| {
            // Inside the map there's no filter.
            if (!look.settings.attached and !intel_look.isWithin(look.settings.range, report.jumps)) continue;
            self.order[count] = index;
            count += 1;
            row_counts.getPtr(.fromJumps(report.jumps)).* += 1;
        }
        const is_grouped = look.settings.group_by_jumps;
        if (is_grouped) std.mem.sort(usize, self.order[0..count], {}, isNearer);
        self.placement = if (is_grouped) .grouped(row_counts, .{ .row_height = row_height }) else .inOrder(count, .{ .row_height = row_height });
        const height = self.placement.fittedHeight(room, count);
        while (self.shown_count < count and self.placement.rowTop(self.shown_count) + row_height <= height) self.shown_count += 1;
        return self;
    }

    /// The heading over the row at `position`; null for a row that follows another under the same one.
    fn headingAt(self: *const List, position: usize) ?Distance {
        if (!self.placement.hasHeadings()) return null;
        const distance: Distance = .fromJumps(REPORTS[self.order[position]].jumps);
        if (position > 0 and distance == Distance.fromJumps(REPORTS[self.order[position - 1]].jumps)) return null;
        return distance;
    }

    fn isNearer(_: void, first: usize, second: usize) bool {
        return @backingInt(Distance.fromJumps(REPORTS[first].jumps)) < @backingInt(Distance.fromJumps(REPORTS[second].jumps));
    }
};

/// The rows as one part, set in from the panel's border so its outline shows.
const Reports = struct {
    sides: Rect,
    part: panel_preview.Part,

    fn open(window: *Window, context: *ui.Frame, background: u32) !Reports {
        const sides_style = try context.arena().create(ui.Style);
        sides_style.* = .{ .width = .grow(), .direction = .column, .padding = .init(0, FRAME_BORDER, FRAME_BORDER, FRAME_BORDER) };
        const sides = Rect{ .key = ROW_KEY, .style = sides_style };
        _ = try sides.open(context);
        const part = try window.kept.intel.picker.openPart(context, .{
            .width = .grow(),
            .direction = .column,
            .padding = .all(0),
            .background = color_convert.solid(background),
        }, .{ 0, 0 }, .reports, true);
        return .{ .sides = sides, .part = part };
    }

    fn close(self: Reports, context: *ui.Frame) !void {
        try self.part.close(context);
        try self.sides.close(context);
    }
};

pub fn show(window: *Window, context: *ui.Frame, bench: *const preview_bench.Bench) !void {
    const profile = window.session.profile().target;
    const has_panel = profile.intel_panel.show;
    const look = lookOf(context.arena(), profile, bench);
    const shown = plainMap(profile);
    try window.intel_preview.show(window, context, bench, .{
        .config = &shown,
        .staged = if (shown.map_panel.show_intel) .{ .layer = .intel } else null,
        .is_one_region = true,
        .covered_width = if (has_panel) look.width + PANEL_MARGIN else 0,
    });
    if (!has_panel or bench.room[1] == 0) return;
    const place: ui.Style = .{
        .position = .absolute,
        .offset = .{ bench.room[0] - PANEL_MARGIN - look.width, PANEL_MARGIN },
        .width = .fixed(look.width),
    };
    if (profile.intel_panel.attached) try mapCard(window, context, place, profile.map_panel.show_kills, &look) else try ownWindow(window, context, place, &look);
}

/// A copy with nothing on the map but what intel needs; shallow, so it borrows from `profile`.
fn plainMap(profile: *const config.Config) config.Config {
    var plain = profile.*;
    const map = &plain.map_panel;
    map.metric = .security;
    map.live_stats = false;
    map.show_ansiblex = false;
    map.show_kills = false;
    map.show_region_dividers = false;
    map.border_jumps = 0;
    map.spread_systems = false;
    map.click_through = false;
    map.opacity = 255;
    return plain;
}

fn lookOf(arena: std.mem.Allocator, profile: *const config.Config, bench: *const preview_bench.Bench) Look {
    const settings = &profile.intel_panel;
    const theme = theme_mod.chosen(profile.panel_theme);
    const real_width: f32 = @floatFromInt(if (settings.attached) map_look.SEARCH_WIDTH else settings.width);
    const widest = bench.room[0] * PANEL_MAX_SHARE;
    const scale = std.math.clamp(widest / real_width, LEAST_SCALE, 1);
    const room = bench.room[1] - 2 * PANEL_MARGIN;
    const height_limit: i32 = @intFromFloat(@max(0, room / scale));
    // A fresh store per frame picks the samples' colours as the app would for these systems.
    var store: color.AutoColors = .{};
    var system_colors: [REPORTS.len]u32 = undefined;
    for (REPORTS, &system_colors) |report, *system_color| {
        system_color.* = if (settings.color_system_names) store.colorFor(arena, systemName(report), &.{}) else theme.colors.text;
    }
    const name_size: i32 = if (settings.attached) theme.fonts.body.size else settings.font_size;
    const small_size: i32 = if (settings.attached) theme.fonts.small.size else list_look.smallFontSize(settings.font_size);
    return .{
        .theme = theme,
        .settings = settings,
        .accent_color = profile.accent_color,
        .message_color = history_look.messageColor(theme, &profile.notifications, .chat_intel),
        .system_colors = system_colors,
        .name_size = panel_preview.scaled(scale, name_size),
        .small_size = panel_preview.scaled(scale, small_size),
        .width = @min(real_width * scale, widest),
        .height_limit = if (settings.attached) height_limit else @min(height_limit, settings.height),
        .scale = scale,
    };
}

fn systemName(report: sample.Report) []const u8 {
    return universe.systemName(universe.sampleSystem(report.system));
}

/// As the map's own Intel card.
fn mapCard(window: *Window, context: *ui.Frame, place: ui.Style, has_kills_tab: bool, look: *const Look) !void {
    const arena = context.arena();
    const theme = look.theme;
    const picker = &window.kept.intel.picker;
    const card_style = try arena.create(ui.Style);
    card_style.* = place.with(.{
        .direction = .column,
        .background = color_convert.solid(theme.controls.fill),
        .border_width = .all(1),
        .border_color = if (picker.isFrameOutlined(.window)) .accent else color_convert.solid(theme.controls.border),
        .radius = .{ .fixed = look.scaled(@intCast(theme.radius)) },
        .overflow = .hidden,
    });
    const card = Rect{ .key = PANEL_KEY, .style = card_style };
    _ = try card.open(context);

    const header = try picker.openHeader(context, .window);
    const header_height = map_look.intelHeaderHeight(palette.CONTROL_HEIGHT);
    const bar_style = try arena.create(ui.Style);
    bar_style.* = .{
        .width = .grow(),
        .height = .fixed(look.scaled(header_height)),
        .direction = .row,
        .@"align" = .center,
        .gap = look.scaled(map_look.CARD_TAB_GAP),
        .padding = .xy(look.scaled(map_look.INTEL_PADDING_X), 0),
    };
    const bar = Rect{ .key = HEADER_KEY, .style = bar_style };
    _ = try bar.open(context);
    try context.e(Text{ .selectable = false, .key = HEADER_KEY.indexed(1), .content = map_text.cardTabName(.intel), .style = try widgets.textStyle(arena, theme.colors.text, look.scaled(theme.fonts.strong.size), .{ .is_bold = true }) });
    if (has_kills_tab) try context.e(Text{ .selectable = false, .key = HEADER_KEY.indexed(2), .content = map_text.cardTabName(.kills), .style = try widgets.textStyle(arena, theme.colors.muted, look.scaled(theme.fonts.body.size), .{}) });
    try context.e(Rect{ .key = HEADER_KEY.indexed(3), .style = &SPACER });
    try panel_preview.panelGlyph(context, HEADER_KEY.indexed(4), theme.glyphs.card_open, look.scaled(panel_glyphs.SIZE), theme.controls.arrow);
    try bar.close(context);
    try header.close(context);
    try cardDivider(context, HEADER_KEY.indexed(5), look);

    const line_height = try widgets.lineHeight(context, try widgets.textStyle(arena, 0, look.name_size, .{}));
    const row_height = map_look.intelRowHeight(@intFromFloat(@ceil(line_height / look.scale)));
    const list: List = .init(look, look.height_limit - header_height, row_height);
    const body: Reports = try .open(window, context, theme.controls.fill);
    for (list.order[0..list.shown_count], 0..) |index, position| {
        if (list.headingAt(position)) |distance| try heading(context, distance, &list, look, map_look.INTEL_PADDING_X, theme.controls.divider);
        try cardRow(context, index, row_height, look);
        if (position + 1 < list.shown_count and list.headingAt(position + 1) == null) try cardDivider(context, ROW_KEY.indexed(index).indexed(0), look);
    }
    try body.close(context);
    try card.close(context);
}

/// Between rows and under the header, set in from the card's sides.
fn cardDivider(context: *ui.Frame, key: ui.Key, look: *const Look) !void {
    const arena = context.arena();
    const inset_style = try arena.create(ui.Style);
    inset_style.* = .{ .width = .grow(), .direction = .row, .padding = .xy(look.scaled(CARD_DIVIDER_INSET), 0) };
    const inset = Rect{ .key = key, .style = inset_style };
    _ = try inset.open(context);
    try rule(context, key.indexed(1), look.theme.controls.divider);
    try inset.close(context);
}

/// The system, its distance and age over its message.
fn cardRow(context: *ui.Frame, index: usize, row_height: i32, look: *const Look) !void {
    const arena = context.arena();
    const theme = look.theme;
    const report = REPORTS[index];
    const key = ROW_KEY.indexed(index);
    const padding_x = look.scaled(map_look.INTEL_PADDING_X) - FRAME_BORDER;
    const row_style = try arena.create(ui.Style);
    row_style.* = .{
        .width = .grow(),
        .height = .fixed(look.scaled(row_height)),
        .direction = .column,
        .justify = .center,
        .gap = look.scaled(map_look.TITLE_LINE_GAP),
        .padding = .xy(padding_x, 0),
    };
    const row = Rect{ .key = key, .style = row_style };
    _ = try row.open(context);
    const line_style = try arena.create(ui.Style);
    line_style.* = .{ .width = .grow(), .direction = .row, .@"align" = .center, .gap = look.scaled(history_look.TEXT_GAP) };
    const line = Rect{ .key = key.indexed(1), .style = line_style };
    _ = try line.open(context);
    const muted_style = try widgets.textStyle(arena, theme.colors.muted, look.small_size, .{});
    try context.e(Text{ .selectable = false, .key = key.indexed(2), .content = systemName(report), .style = try widgets.textStyle(arena, look.system_colors[index], look.name_size, .{}) });
    try context.e(Text{ .selectable = false, .key = key.indexed(3), .content = try arena.print("{d} jumps", .{report.jumps}), .style = muted_style });
    try context.e(Rect{ .key = key.indexed(4), .style = &SPACER });
    if (try countText(arena, report, look)) |count| try context.e(Text{ .selectable = false, .key = key.indexed(5), .content = count, .style = muted_style });
    if (try ageText(arena, report, look)) |age| try context.e(Text{ .selectable = false, .key = key.indexed(6), .content = age, .style = muted_style });
    try line.close(context);
    const message_style = try widgets.textStyle(arena, look.message_color, look.name_size, .{});
    try context.e(Text{ .selectable = false, .key = key.indexed(7), .content = try widgets.fittedText(context, report.message, message_style, look.width - EDGES - 2 * padding_x), .style = message_style });
    try row.close(context);
}

/// As the Intel Panel's own window, whose header has the configuration window's font in either theme.
fn ownWindow(window: *Window, context: *ui.Frame, place: ui.Style, look: *const Look) !void {
    const arena = context.arena();
    const theme = look.theme;
    const picker = &window.kept.intel.picker;
    const frame_style = try panel_preview.frameStyle(arena, theme, look.scale, look.settings.opacity, picker.isFrameOutlined(.window), place.with(.{ .padding = .init(0, 0, look.scaled(theme.rows.bottom_gap), 0) }));
    const frame = Rect{ .key = PANEL_KEY, .style = frame_style };
    _ = try frame.open(context);
    try picker.header(context, .window, HEADER_KEY, .{ .theme = theme, .title = intel_look.HEADER_TEXT, .scale = look.scale });

    const row_height = intel_look.rowHeight(theme, look.settings.font_size);
    const ranges = try rangeLayout(context, theme);
    const list: List = .init(look, look.height_limit - theme.header.height - ranges.bottom - theme.rows.filter_gap - theme.rows.bottom_gap, row_height);
    try rangeBar(context, &ranges, list.placement.row_count, look);
    const gap_style = try arena.create(ui.Style);
    gap_style.* = .{ .height = .fixed(look.scaled(theme.rows.filter_gap)) };
    try context.e(Rect{ .key = PANEL_KEY.indexed(1), .style = gap_style });
    const body: Reports = try .open(window, context, theme.colors.background);
    if (list.placement.row_count == 0) {
        const empty = intel_look.emptyText(try arena.create([intel_look.TEXT_MAX]u8), look.settings.range);
        const empty_style = try arena.create(ui.Style);
        empty_style.* = .{ .width = .grow(), .height = .fixed(look.scaled(row_height)), .direction = .row, .justify = .center, .@"align" = .center };
        try widgets.boxedShownText(context, PANEL_KEY.indexed(2), empty, empty_style, try widgets.textStyle(arena, theme.colors.muted, look.name_size, .{}));
    }
    for (list.order[0..list.shown_count], 0..) |index, position| {
        if (list.headingAt(position)) |distance| try heading(context, distance, &list, look, theme.padding_x, theme.colors.divider);
        try windowRow(context, index, row_height, look);
    }
    try body.close(context);
    try frame.close(context);
}

/// Where the filter's parts sit, in real pixels from under the header.
fn rangeLayout(context: *ui.Frame, theme: *const Theme) !intel_look.RangeLayout {
    const arena = context.arena();
    const picked_style = try widgets.textStyle(arena, 0, @floatFromInt(theme.fonts.strong.size), .{ .is_bold = true });
    var label_widths: [intel_look.RANGE_COUNT]i32 = undefined;
    for (intel_look.RANGE_ORDER, &label_widths) |range, *width| width.* = @intFromFloat(@ceil(try widgets.textWidth(context, intel_look.rangeLabel(range), picked_style)));
    return intel_look.layOutRange(label_widths, theme.padding_x, 0);
}

/// "Within", the distances to pick from, and how many of the reports are listed.
fn rangeBar(context: *ui.Frame, ranges: *const intel_look.RangeLayout, listed_count: usize, look: *const Look) !void {
    const arena = context.arena();
    const theme = look.theme;
    const padding_x = look.scaled(theme.padding_x);
    const strip_style = try arena.create(ui.Style);
    strip_style.* = .{
        .width = .grow(),
        .height = .fixed(look.scaled(ranges.bottom)),
        .direction = .row,
        .@"align" = .center,
        .gap = look.scaled(intel_look.LABEL_GAP),
        .padding = .xy(padding_x, 0),
        .border_width = .edges(0, 0, 1, 0),
        .border_color = color_convert.solid(theme.colors.divider),
    };
    const strip = Rect{ .key = RANGE_KEY, .style = strip_style };
    _ = try strip.open(context);
    const small_style = try widgets.textStyle(arena, theme.colors.muted, look.scaled(theme.fonts.small.size), .{});
    try context.e(Text{ .selectable = false, .key = RANGE_KEY.indexed(1), .content = intel_look.RANGE_LABEL, .style = small_style });
    const bar_style = try arena.create(ui.Style);
    bar_style.* = .{
        .height = .fixed(look.scaled(ranges.bar.height())),
        .direction = .row,
        .gap = look.scaled(segmented.GAP),
        .padding = .all(look.scaled(segmented.BAR_INSET) - 1),
        .background = color_convert.solid(theme.controls.fill),
        .border_width = .all(1),
        .border_color = color_convert.solid(theme.controls.border),
        .radius = .{ .fixed = look.scaled(@intCast(theme.radius)) },
    };
    const bar = Rect{ .key = RANGE_KEY.indexed(2), .style = bar_style };
    _ = try bar.open(context);
    for (intel_look.RANGE_ORDER, ranges.segments, 0..) |range, segment, index| {
        const state: segmented.State = if (range == look.settings.range) .picked else .idle;
        const segment_style = try arena.create(ui.Style);
        segment_style.* = .{
            .width = .fixed(look.scaled(segment.width())),
            .height = .grow(),
            .direction = .row,
            .justify = .center,
            .@"align" = .center,
            .background = if (segmented.buttonFill(theme, state, look.accent_color)) |fill| color_convert.solid(fill) else .transparent,
            .radius = .{ .fixed = look.scaled(@intCast(segmented.buttonRadius(theme))) },
        };
        const label_style = try widgets.textStyle(arena, segmented.labelColor(theme, state, look.accent_color), look.scaled(theme.fonts.body.size), .{ .is_bold = state == .picked });
        try widgets.boxedShownText(context, bar.key.indexed(index), intel_look.rangeLabel(range), segment_style, label_style);
    }
    try bar.close(context);
    try context.e(Rect{ .key = RANGE_KEY.indexed(3), .style = &SPACER });
    const counted = intel_look.filterText(try arena.create([intel_look.TEXT_MAX]u8), listed_count, REPORTS.len);
    try context.e(Text{ .selectable = false, .key = RANGE_KEY.indexed(4), .content = counted, .style = small_style });
    try strip.close(context);
}

/// The distance's pill, the system and message, then any merged count and the age.
fn windowRow(context: *ui.Frame, index: usize, row_height: i32, look: *const Look) !void {
    const arena = context.arena();
    const theme = look.theme;
    const report = REPORTS[index];
    const key = ROW_KEY.indexed(index);
    const is_old = report.age_seconds * std.time.ms_per_s > intel_look.OLD_AFTER_MS;
    const gap = look.scaled(intel_look.ROW_GAP);
    const text_gap = look.scaled(history_look.TEXT_GAP);
    const padding_x = look.scaled(theme.rows.padding_x) - FRAME_BORDER;
    const row_style = try arena.create(ui.Style);
    row_style.* = .{ .width = .grow(), .height = .fixed(look.scaled(row_height)), .direction = .row, .@"align" = .center, .gap = gap, .padding = .xy(padding_x, 0) };
    const row = Rect{ .key = key, .style = row_style };
    _ = try row.open(context);

    const pill_text = intel_look.pillText(try arena.create([intel_look.TEXT_MAX]u8), report.jumps);
    const pill_swatch = intel_look.pillSwatch(theme, report.jumps);
    const pill_text_style = try widgets.textStyle(arena, intel_look.faded(theme, pill_swatch.text, is_old), look.small_size, .{});
    const pill_width = @max(look.scaled(intel_look.PILL_MIN_WIDTH), try widgets.textWidth(context, pill_text, pill_text_style) + 2 * look.scaled(intel_look.PILL_PADDING_X));
    const pill_style = try arena.create(ui.Style);
    pill_style.* = .{
        .width = .fixed(pill_width),
        .height = .fixed(look.scaled(theme.rows.pill_height)),
        .direction = .row,
        .justify = .center,
        .@"align" = .center,
        .background = color_convert.solid(intel_look.faded(theme, pill_swatch.fill, is_old)),
        .radius = .{ .fixed = look.scaled(@intCast(theme.radius)) },
    };
    try widgets.boxedShownText(context, key.indexed(1), pill_text, pill_style, pill_text_style);

    const muted_style = try widgets.textStyle(arena, intel_look.faded(theme, theme.colors.muted, is_old), look.small_size, .{});
    const count = try countText(arena, report, look);
    const age = try ageText(arena, report, look);
    var message_room = look.width - EDGES - 2 * padding_x - pill_width - gap;
    if (count) |shown| message_room -= try widgets.textWidth(context, shown, muted_style) + text_gap;
    if (age) |shown| message_room -= try widgets.textWidth(context, shown, muted_style) + gap;

    const texts_style = try arena.create(ui.Style);
    texts_style.* = .{ .width = .grow(), .direction = .row, .@"align" = .center, .gap = text_gap, .overflow = .hidden };
    const texts = Rect{ .key = key.indexed(2), .style = texts_style };
    _ = try texts.open(context);
    const system_style = try widgets.textStyle(arena, intel_look.faded(theme, look.system_colors[index], is_old), look.name_size, .{ .is_bold = true });
    try context.e(Text{ .selectable = false, .key = key.indexed(3), .content = systemName(report), .style = system_style });
    message_room -= try widgets.textWidth(context, systemName(report), system_style) + text_gap;
    if (report.is_clear) {
        const clear_swatch = intel_look.clearSwatch(theme);
        const clear_style = try widgets.textStyle(arena, intel_look.faded(theme, clear_swatch.text, is_old), look.small_size, .{});
        const tag_width = try widgets.textWidth(context, intel_look.CLEAR_TEXT, clear_style) + 2 * look.scaled(intel_look.TAG_PADDING_X);
        const tag_style = try arena.create(ui.Style);
        tag_style.* = .{
            .width = .fixed(tag_width),
            .direction = .row,
            .justify = .center,
            .background = color_convert.solid(intel_look.faded(theme, clear_swatch.fill, is_old)),
            .radius = .{ .fixed = look.scaled(@intCast(theme.small_radius)) },
        };
        try widgets.boxedShownText(context, key.indexed(4), intel_look.CLEAR_TEXT, tag_style, clear_style);
        message_room -= tag_width + text_gap;
    }
    const message_style = try widgets.textStyle(arena, intel_look.faded(theme, look.message_color, is_old), look.name_size, .{});
    try context.e(Text{ .selectable = false, .key = key.indexed(5), .content = try widgets.fittedText(context, report.message, message_style, @max(1, message_room)), .style = message_style });
    if (count) |shown| {
        try context.e(Rect{ .key = key.indexed(6), .style = &SPACER });
        try context.e(Text{ .selectable = false, .key = key.indexed(7), .content = shown, .style = muted_style });
    }
    try texts.close(context);
    if (age) |shown| try context.e(Text{ .selectable = false, .key = key.indexed(8), .content = shown, .style = muted_style });
    try row.close(context);
}

/// The distance, a rule, and how many reports are at it.
fn heading(context: *ui.Frame, distance: Distance, list: *const List, look: *const Look, padding_x: i32, rule_color: u32) !void {
    const arena = context.arena();
    const key = HEADING_KEY.indexed(@backingInt(distance));
    const heading_style = try arena.create(ui.Style);
    heading_style.* = .{
        .width = .grow(),
        .height = .fixed(look.scaled(list_look.GROUP_HEADING_HEIGHT)),
        .direction = .row,
        .@"align" = .center,
        .gap = look.scaled(list_look.GROUP_HEADING_GAP),
        .padding = .xy(look.scaled(padding_x) - FRAME_BORDER, 0),
    };
    const line = Rect{ .key = key, .style = heading_style };
    _ = try line.open(context);
    const text_size = look.scaled(look.theme.fonts.small.size);
    try context.e(Text{ .selectable = false, .key = key.indexed(1), .content = intel_groups.headingText(distance), .style = try widgets.textStyle(arena, intel_groups.headingColor(distance, look.theme), text_size, .{}) });
    try rule(context, key.indexed(2), rule_color);
    const count = list_look.countText(try arena.create([list_look.COUNT_TEXT_MAX]u8), list.placement.headings.get(distance).row_count);
    try context.e(Text{ .selectable = false, .key = key.indexed(3), .content = count, .style = try widgets.textStyle(arena, look.theme.colors.muted, text_size, .{}) });
    try line.close(context);
}

fn rule(context: *ui.Frame, key: ui.Key, argb: u32) !void {
    const rule_style = try context.arena().create(ui.Style);
    rule_style.* = .{ .width = .grow(), .height = .fixed(1), .background = color_convert.solid(argb) };
    try context.e(Rect{ .key = key, .style = rule_style });
}

/// Null for a report without repeats, or while they aren't merged.
fn countText(arena: std.mem.Allocator, report: sample.Report, look: *const Look) !?[]const u8 {
    if (!look.settings.merge_enabled or report.merged_count == 1) return null;
    return history_look.mergedText(try arena.create([history_look.COUNT_TEXT_MAX]u8), report.merged_count);
}

/// Null while the panel leaves the ages out.
fn ageText(arena: std.mem.Allocator, report: sample.Report, look: *const Look) !?[]const u8 {
    if (!look.settings.show_timestamp) return null;
    return panel_look.relativeTime(try arena.create([panel_look.TIME_TEXT_MAX]u8), report.age_seconds * std.time.ms_per_s);
}
