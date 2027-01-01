//! The Client List tab's preview: the panel with sample clients, whose parts are clicked to edit them; main thread only.
const std = @import("std");
const ui = @import("ui");
const types = @import("../../../../config/types.zig");
const color_mod = @import("../../../../util/color.zig");
const list_look = @import("../../../../panels/list_look.zig");
const trend_mark = @import("../../../../activity/trend_mark.zig");
const palette = @import("../../../../palette.zig");
const security = @import("../../../../map/security.zig");
const theme_mod = @import("../../../../panels/theme.zig");
const style = @import("../../style.zig");
const widgets = @import("../../widgets.zig");
const color_convert = @import("../../color_convert.zig");
const panel_preview = @import("../panel_preview.zig");
const preview_bench = @import("../preview_bench.zig");
const parts = @import("parts.zig");
const window_mod = @import("../../window.zig");

const Rect = ui.component.Rect;
const Text = ui.component.Text;
const PART_PADDING = panel_preview.PART_PADDING;
const Part = parts.Part;
const Tag = theme_mod.Rows.Tag;
const Theme = theme_mod.Theme;
const Window = window_mod.Window;

const ROW_KEY: ui.Key = .str("knots.client_list.row");
const LINE_KEY: ui.Key = .str("knots.client_list.line");
const TOTALS_KEY: ui.Key = .str("knots.client_list.totals");
const HEADING_KEY: ui.Key = .str("knots.client_list.heading");
const EMPTY_CELL_KEY: ui.Key = .str("knots.client_list.empty");
/// One line of sample rows, one per column.
const SAMPLE_LINE: ui.Style = .{ .width = .grow(), .direction = .row };

/// Drawn in Fleet Invite's own colour, or the list's alert colour when it has none.
const SAMPLE_ALERT = "Fleet Invite";
/// As few as show every part; two share each system, so grouping by system adds only two headings.
const SAMPLES = [_]Sample{
    .{ .name = "Pilot Alpha", .state = .active, .system = "Jita", .security_tenths = 9 },
    .{ .name = "Pilot Bravo", .state = .inactive, .system = "Jita", .security_tenths = 9, .is_name_part = true, .is_system_part = true, .stats = &.{ .incoming_dps, .outgoing_dps } },
    .{ .name = "Pilot Delta", .state = .inactive, .right = .alert, .system = "Tama", .security_tenths = 3, .stats = &.{ .mining_rate, .bounty_rate } },
    .{ .name = "Pilot Charlie", .state = .excluded, .system = "Tama", .security_tenths = 3 },
};

const Sample = struct {
    name: []const u8,
    state: enum { active, inactive, excluded },
    /// What its right-hand slot shows; the system's name is `system`.
    right: enum { system, alert } = .system,
    system: []const u8 = "",
    security_tenths: i8 = 0,
    /// Rates on a line under its name, at most two so each fits a column.
    stats: []const list_look.Stat = &.{},
    /// Only one row's name opens Character Names, since a part has one key.
    is_name_part: bool = false,
    /// Only one row's system opens System Names, for the same reason.
    is_system_part: bool = false,
};

/// One rate as the panel draws it; faded while the list doesn't show it.
const StatLabel = struct {
    /// Borrows from the frame's arena.
    text: []const u8,
    color: u32,
    is_shown: bool,
    /// Drawn after the rate on a row, not on the totals line.
    has_trend: bool,
};

/// The preview's colours and text sizes, read from the edited settings.
const Look = struct {
    theme: *const Theme,
    active_color: u32,
    /// One per sample, in SAMPLES order, so unique colours differ row to row.
    name_colors: [SAMPLES.len]u32,
    /// One per sample, in SAMPLES order.
    system_colors: [SAMPLES.len]u32,
    alert_color: u32,
    /// The sample alert's pill, from Fleet Invite's settings as alert_color is.
    chip_color: ?u32,
    name_size: f32,
    small_size: f32,
    shows_systems: bool,
    shows_security: bool,
    shows_alerts: bool,
    /// Rows sit under their system's heading, without the system on the row.
    is_grouped: bool,
    indicator: types.ListIndicatorStyle,
    stat_labels: std.EnumArray(list_look.Stat, StatLabel),
    /// The totals line's, in real pixels.
    footer_height: i32,
    scale: f32,

    /// `pixels` real pixels at the preview's scale.
    fn scaled(self: *const Look, pixels: i32) f32 {
        return panel_preview.scaled(self.scale, pixels);
    }
};

/// In list_look's look, with sample clients in the list's order and grouping, over a client.
pub fn show(window: *Window, context: *ui.Frame, bench: *const preview_bench.Bench) !void {
    const arena = context.arena();
    const profile = window.session.profile().target;
    const list_settings = &profile.list_view;
    const theme = theme_mod.chosen(profile.panel_theme);
    const sizes = list_look.metrics(theme, list_settings);
    const column_count: usize = @intCast(list_look.effectiveColumns(list_settings.columns, SAMPLES.len));

    var names: [SAMPLES.len]list_look.RowNames = undefined;
    var rows: [SAMPLES.len]usize = undefined;
    for (SAMPLES, &names, &rows, 0..) |sample, *row_names, *row, index| {
        row_names.* = .{ .display_name = sample.name, .character_name = sample.name, .system_name = sample.system };
        row.* = index;
    }
    const is_grouped = list_settings.group_by_system and readsLogs(window);
    try list_look.orderRows(arena, &rows, &names, .{ .order = list_settings.order, .configured = profile.characters.items, .groups_by_system = is_grouped });
    const row_height = if (drawsAnyStat(window, std.enums.values(list_look.Stat))) sizes.stats_row_height else sizes.row_height;
    var lines: std.ArrayList(list_look.Line) = .empty;
    const rows_height = try list_look.layOutLines(arena, &lines, &rows, &names, .{ .columns = column_count, .groups_by_system = is_grouped, .top = 0, .row_height = row_height });

    const shows_totals = list_look.showsTotals(list_settings) and readsLogs(window);
    const width = sizes.column_width * @as(i32, @intCast(column_count));
    const height = sizes.header_height + theme.rows.header_gap + rows_height + if (shows_totals) sizes.footer_height else theme.rows.bottom_gap;
    const look = try lookOf(window, arena, bench.scaleFor(.{ @floatFromInt(width), @floatFromInt(height) }));

    try bench.backdrop(window, context);
    const picker = &window.kept.client_list.picker;
    // The header picks what's said of the whole panel, which in Simple Mode is only its layout.
    const frame_part: Part = if (picker.offers(.window)) .window else .layout;
    // The totals footer pads the bottom itself.
    const panel_style = try panel_preview.frameStyle(arena, theme, look.scale, list_settings.opacity, picker.isFrameOutlined(frame_part), .{
        .width = .fixed(look.scaled(width)),
        .padding = .init(0, 0, if (shows_totals) 0 else look.scaled(theme.rows.bottom_gap), 0),
    });
    const panel = Rect{ .key = .src(@src()), .style = panel_style };
    _ = try panel.open(context);
    const count_text = list_look.countText(try arena.create([list_look.COUNT_TEXT_MAX]u8), SAMPLES.len);
    try picker.header(context, frame_part, .src(@src()), .{ .theme = theme, .title = list_look.HEADER_TEXT, .count = count_text, .scale = look.scale });
    const header_gap = try arena.create(ui.Style);
    header_gap.* = .{ .height = .fixed(look.scaled(theme.rows.header_gap)) };
    try context.e(Rect{ .key = .src(@src()), .style = header_gap });

    // A short last line keeps its cells' width.
    const cell_height = look.scaled(row_height);
    const empty_cell = try arena.create(ui.Style);
    empty_cell.* = .{ .width = .grow(), .height = .fixed(cell_height) };
    for (lines.items, 0..) |line, line_index| {
        const line_rows = rows[line.first_row_index..][0..line.row_count];
        if (line.is_heading) {
            try groupHeading(window, context, HEADING_KEY.indexed(line_index), line_rows, &look);
            continue;
        }
        const line_rect = Rect{ .key = LINE_KEY.indexed(line_index), .style = &SAMPLE_LINE };
        _ = try line_rect.open(context);
        for (line_rows) |index| try sampleRow(window, context, SAMPLES[index], index, cell_height, &look);
        for (line.row_count..column_count) |column| try context.e(Rect{ .key = EMPTY_CELL_KEY.indexed(line_index * column_count + column), .style = empty_cell });
        try line_rect.close(context);
    }
    if (shows_totals) try totalsFooter(window, context, &look);
    try panel.close(context);
}

/// Simple Mode reads no logs, so its preview leaves out what needs them.
fn readsLogs(window: *const Window) bool {
    return !window.session.global().target.simple_mode;
}

/// The system's name and security, a rule, and how many samples are there, as the panel heads a group; `rows` index SAMPLES.
fn groupHeading(window: *Window, context: *ui.Frame, key: ui.Key, rows: []const usize, look: *const Look) !void {
    const arena = context.arena();
    const first = SAMPLES[rows[0]];
    const heading_style = try arena.create(ui.Style);
    heading_style.* = .{
        .width = .grow(),
        .height = .fixed(look.scaled(list_look.GROUP_HEADING_HEIGHT)),
        .direction = .row,
        .@"align" = .center,
        .gap = look.scaled(list_look.GROUP_HEADING_GAP),
        .padding = .xy(look.scaled(look.theme.padding_x), 0),
    };
    const heading = Rect{ .key = key, .style = heading_style };
    _ = try heading.open(context);
    const text_size = look.scaled(look.theme.fonts.small.size);
    const title = if (first.system.len == 0) list_look.NO_SYSTEM_TEXT else std.ascii.upperString(try arena.alloc(u8, first.system.len), first.system);
    const title_color = if (first.system.len == 0) look.theme.colors.muted else look.system_colors[rows[0]];

    // The security toggle edits the headings too, so the system part's group heading opens System Names.
    const is_system_part = for (rows) |index| {
        if (SAMPLES[index].is_system_part) break true;
    } else false;
    const title_style = try groupStyle(arena, look.scaled(list_look.SECURITY_GAP));
    const title_group = Rect{ .key = key.indexed(1), .style = title_style };
    var part: ?panel_preview.Part = null;
    if (is_system_part) part = try openPart(window, context, look, title_style.*, look.theme.colors.background, .system_names, true) else _ = try title_group.open(context);
    try context.e(Text{ .selectable = false, .key = key.indexed(2), .content = title, .style = try widgets.textStyle(arena, title_color, text_size, .{}) });
    if (look.shows_security and first.system.len > 0) {
        const security_text = security.securityText(try arena.create([security.SECURITY_TEXT_MAX]u8), first.security_tenths);
        try context.e(Text{ .selectable = false, .key = key.indexed(3), .content = security_text, .style = try widgets.textStyle(arena, security.securityTextColor(&security.EVE_COLORS, first.security_tenths), text_size, .{}) });
    }
    if (part) |open| try open.close(context) else try title_group.close(context);

    const rule_style = try arena.create(ui.Style);
    rule_style.* = .{ .width = .grow(), .height = .fixed(1), .background = color_convert.solid(look.theme.colors.divider) };
    try context.e(Rect{ .key = key.indexed(4), .style = rule_style });
    const count_text = list_look.countText(try arena.create([list_look.COUNT_TEXT_MAX]u8), rows.len);
    try context.e(Text{ .selectable = false, .key = key.indexed(5), .content = count_text, .style = try widgets.textStyle(arena, look.theme.colors.muted, text_size, .{}) });
    try heading.close(context);
}

/// A rule over the sample rates added up, as the part that edits the totals line.
fn totalsFooter(window: *Window, context: *ui.Frame, look: *const Look) !void {
    const arena = context.arena();
    const footer_style = try arena.create(ui.Style);
    footer_style.* = .{
        .width = .grow(),
        .height = .fixed(look.scaled(look.footer_height)),
        .direction = .row,
        .@"align" = .center,
        .padding = .xy(look.scaled(look.theme.padding_x - PART_PADDING), 0),
        .border_width = .edges(1, 0, 0, 0),
        .border_color = color_convert.solid(look.theme.colors.divider),
    };
    const footer = Rect{ .key = TOTALS_KEY, .style = footer_style };
    _ = try footer.open(context);
    const part = try openPart(window, context, look, .{
        .width = .grow(),
        .direction = .row,
        .@"align" = .center,
        .gap = look.scaled(list_look.STAT_GAP),
    }, look.theme.colors.background, .totals, true);
    try context.e(Text{ .selectable = false, .key = TOTALS_KEY.indexed(1), .content = list_look.TOTALS_TEXT, .style = try widgets.textStyle(arena, look.theme.colors.muted, look.small_size, .{ .is_bold = look.theme.fonts.has_bold_names }) });
    for (std.enums.values(list_look.Stat), 2..) |stat, index| {
        const label = look.stat_labels.get(stat);
        if (!label.is_shown) continue;
        try context.e(Text{ .selectable = false, .key = TOTALS_KEY.indexed(index), .content = label.text, .style = try widgets.textStyle(arena, label.color, look.small_size, .{}) });
    }
    try part.close(context);
    try footer.close(context);
}

/// The active row is one part; so are one row's name and system, and each alert and rate.
fn sampleRow(window: *Window, context: *ui.Frame, sample: Sample, index: usize, height: f32, look: *const Look) !void {
    const arena = context.arena();
    const theme = look.theme;
    const is_bold = theme.fonts.has_bold_names;
    const key = ROW_KEY.indexed(index);
    // A part pads its text for its outline, so the space before a name or rate part and after a right-hand part gives that back.
    const name_inset: f32 = if (sample.is_name_part or sample.stats.len > 0) look.scaled(PART_PADDING) else 0;
    const has_right_part = sample.state == .inactive and (sample.right == .alert or (sample.is_system_part and !look.is_grouped));
    const right_inset: f32 = if (has_right_part) look.scaled(PART_PADDING) else 0;
    const has_indicator = look.indicator != .none;
    const row_style = try arena.create(ui.Style);
    row_style.* = .{
        .width = .grow(),
        .height = .fixed(height),
        .direction = .row,
        .@"align" = .center,
        .gap = look.scaled(theme.rows.indicator_gap) - (if (has_indicator) name_inset else 0),
        .padding = .init(0, look.scaled(theme.rows.padding_x) - right_inset, 0, look.scaled(theme.rows.padding_x) - (if (has_indicator) 0 else name_inset)),
    };
    switch (sample.state) {
        .active => {
            // The row's fill stops short of its sides, so the space there is outside the part.
            const fill_inset = look.scaled(theme.rows.fill_inset);
            const inset_style = try arena.create(ui.Style);
            inset_style.* = .{ .width = .grow(), .direction = .row, .padding = .xy(fill_inset, 0) };
            const inset = Rect{ .key = key, .style = inset_style };
            _ = try inset.open(context);
            const padding = look.scaled(theme.rows.padding_x) - fill_inset;
            const row = try openPart(window, context, look, row_style.with(.{ .padding = .xy(padding, 0) }), list_look.activeTint(theme, look.active_color), .active_client, true);
            try indicator(context, key.indexed(1), look.active_color, true, look);
            try context.e(Text{ .selectable = false, .key = key.indexed(2), .content = sample.name, .style = try widgets.textStyle(arena, look.name_colors[index], look.name_size, .{ .is_grown = true, .is_bold = is_bold }) });
            try systemSlot(window, context, sample, look.system_colors[index], key.indexed(3), look);
            try row.close(context);
            try inset.close(context);
        },
        .inactive => {
            const row = Rect{ .key = key, .style = row_style };
            _ = try row.open(context);
            try indicator(context, key.indexed(1), theme.colors.inactive_mark, false, look);
            const lines = Rect{ .key = key.indexed(4), .style = try linesStyle(arena, look) };
            _ = try lines.open(context);
            const name = Text{ .selectable = false, .key = key.indexed(2), .content = sample.name, .style = try widgets.textStyle(arena, look.name_colors[index], look.name_size, .{ .is_bold = is_bold }) };
            if (sample.is_name_part) {
                const part = try openPart(window, context, look, .{}, theme.colors.background, .character_names, true);
                try context.e(name);
                try part.close(context);
            } else if (name_inset > 0) {
                const padded_style = try arena.create(ui.Style);
                padded_style.* = .{ .padding = .xy(name_inset, 0) };
                const padded = Rect{ .key = key.indexed(6), .style = padded_style };
                _ = try padded.open(context);
                try context.e(name);
                try padded.close(context);
            } else {
                try context.e(name);
            }
            if (drawsAnyStat(window, sample.stats)) try statsLine(window, context, sample.stats, key.indexed(5), look);
            try lines.close(context);
            switch (sample.right) {
                .system => try systemSlot(window, context, sample, look.system_colors[index], key.indexed(3), look),
                .alert => try pillPart(window, context, key.indexed(3), look),
            }
            try row.close(context);
        },
        .excluded => {
            const row = Rect{ .key = key, .style = row_style };
            _ = try row.open(context);
            try indicator(context, key.indexed(1), theme.colors.excluded_mark, false, look);
            try context.e(Text{ .selectable = false, .key = key.indexed(2), .content = sample.name, .style = try widgets.textStyle(arena, theme.colors.muted, look.name_size, .{ .is_grown = true, .is_bold = is_bold }) });
            try context.e(Text{ .selectable = false, .key = key.indexed(3), .content = "Excluded", .style = try widgets.textStyle(arena, theme.colors.muted, look.small_size, .{ .is_bold = is_bold }) });
            try row.close(context);
        },
    }
}

/// A row's name over its stats line, taking the room the right-hand slot leaves; cut off there, as the panel drops what won't fit.
fn linesStyle(arena: std.mem.Allocator, look: *const Look) !*const ui.Style {
    const lines_style = try arena.create(ui.Style);
    lines_style.* = .{ .width = .grow(), .direction = .column, .gap = look.scaled(list_look.LINE_GAP), .overflow = .hidden };
    return lines_style;
}

/// Side by side, `gap` apart.
fn groupStyle(arena: std.mem.Allocator, gap: f32) !*const ui.Style {
    const group_style = try arena.create(ui.Style);
    group_style.* = .{ .direction = .row, .@"align" = .center, .gap = gap };
    return group_style;
}

/// The system then its security, as the part that edits them on the row marked `is_system_part`.
fn systemSlot(window: *Window, context: *ui.Frame, sample: Sample, system_color: u32, key: ui.Key, look: *const Look) !void {
    // Grouped rows sit under their system's heading.
    if (look.is_grouped) return;
    const arena = context.arena();
    const group = Rect{ .key = key, .style = try groupStyle(arena, look.scaled(list_look.SECURITY_GAP)) };
    var part: ?panel_preview.Part = null;
    if (sample.is_system_part) part = try openPart(window, context, look, group.style.*, look.theme.colors.background, .system_names, look.shows_systems) else _ = try group.open(context);
    const opacity = window.kept.client_list.picker.contentOpacity(.system_names, look.shows_systems);
    try context.e(Text{ .selectable = false, .key = key.indexed(1), .content = sample.system, .style = try widgets.textStyle(arena, system_color, look.small_size, .{ .opacity = opacity, .is_bold = look.theme.fonts.has_bold_names }) });
    const security_text = security.securityText(try arena.create([security.SECURITY_TEXT_MAX]u8), sample.security_tenths);
    if (look.shows_security) try context.e(Text{ .selectable = false, .key = key.indexed(2), .content = security_text, .style = try widgets.textStyle(arena, security.securityTextColor(&security.EVE_COLORS, sample.security_tenths), look.small_size, .{ .opacity = opacity, .is_bold = look.theme.fonts.has_bold_names }) });
    if (part) |open| try open.close(context) else try group.close(context);
}

/// The sample alert in its pill, as the part that edits it.
fn pillPart(window: *Window, context: *ui.Frame, key: ui.Key, look: *const Look) !void {
    const arena = context.arena();
    const part = try openPart(window, context, look, .{}, look.theme.colors.background, .alerts, look.shows_alerts);
    const opacity = window.kept.client_list.picker.contentOpacity(.alerts, look.shows_alerts);
    const pill_style = try arena.create(ui.Style);
    pill_style.* = .{
        .background = color_convert.solid(list_look.pillFill(look.theme, palette.ERROR, look.chip_color)),
        .border_width = .all(1),
        .border_color = color_convert.solid(list_look.pillBorder(look.theme, palette.ERROR)),
        .radius = .{ .fixed = look.scaled(@intCast(look.theme.radius)) },
        .padding = .xy(look.scaled(list_look.PILL_PADDING_X - 1), 0),
        .opacity = opacity,
    };
    const pill = Rect{ .key = key, .style = pill_style };
    _ = try pill.open(context);
    try context.e(Text{ .selectable = false, .key = key.indexed(1), .content = SAMPLE_ALERT, .style = try widgets.textStyle(arena, look.alert_color, look.small_size, .{ .opacity = opacity, .is_bold = look.theme.fonts.has_bold_names }) });
    try pill.close(context);
    try part.close(context);
}

/// Whether any of `stats` is drawn, if only as a ghost while it's picked; without one, rows are as short as the panel's.
fn drawsAnyStat(window: *const Window, stats: []const list_look.Stat) bool {
    const list_settings = &window.session.profile().target.list_view;
    for (stats) |stat| {
        const is_shown = readsLogs(window) and list_look.showsStat(list_settings, stat);
        if (!window.kept.client_list.picker.stateOf(.ofStat(stat), is_shown).isHidden()) return true;
    }
    return false;
}

/// A row's rates under its name, each the part that edits it.
fn statsLine(window: *Window, context: *ui.Frame, stats: []const list_look.Stat, key: ui.Key, look: *const Look) !void {
    const arena = context.arena();
    const group = Rect{ .key = key, .style = try groupStyle(arena, look.scaled(list_look.STAT_GAP - 2 * PART_PADDING)) };
    _ = try group.open(context);
    for (stats, 1..) |stat, index| {
        const label = look.stat_labels.get(stat);
        const opacity = window.kept.client_list.picker.contentOpacity(.ofStat(stat), label.is_shown);
        const text_style = try widgets.textStyle(arena, label.color, look.small_size, .{ .opacity = opacity });
        if (!label.has_trend) {
            try textPart(window, context, .ofStat(stat), key.indexed(index), label.text, text_style, label.is_shown, look);
            continue;
        }
        const part = try openPart(window, context, look, .{ .direction = .row, .@"align" = .center, .gap = look.scaled(trend_mark.TEXT_GAP) }, look.theme.colors.background, .ofStat(stat), label.is_shown);
        try context.e(Text{ .selectable = false, .key = key.indexed(index), .content = label.text, .style = text_style });
        try panel_preview.trendMark(context, key.indexed(index).indexed(1), look.small_size, opacity);
        try part.close(context);
    }
    try group.close(context);
}

/// `content` as the part that edits it.
fn textPart(window: *Window, context: *ui.Frame, part: Part, key: ui.Key, content: []const u8, text_style: *const ui.Style, is_shown: bool, look: *const Look) !void {
    const open = try openPart(window, context, look, .{}, look.theme.colors.background, part, is_shown);
    try context.e(Text{ .selectable = false, .key = key, .content = content, .style = text_style });
    try open.close(context);
}

fn lookOf(window: *const Window, arena: std.mem.Allocator, scale: f32) !Look {
    const profile = window.session.profile().target;
    const list_settings = &profile.list_view;
    const theme = theme_mod.chosen(profile.panel_theme);
    const reads_logs = readsLogs(window);
    // A unique colour varies per character, so a sample stands in for it.
    const active_color = if (list_settings.use_unique_active_colors) style.UNIQUE_SAMPLE else profile.listActiveColor();
    const uses_unique_names = list_settings.use_unique_character_name_colors;

    // A fresh store per frame picks the samples' colours as the panel would for these names.
    var character_colors: color_mod.AutoColors = .{};
    var system_store: color_mod.AutoColors = .{};
    var name_colors: [SAMPLES.len]u32 = undefined;
    var system_colors: [SAMPLES.len]u32 = undefined;
    for (SAMPLES, &name_colors, &system_colors) |sample, *name_color, *system_color| {
        const plain_name = if (sample.state == .active) theme.colors.active_name else theme.colors.text;
        name_color.* = if (uses_unique_names) character_colors.colorFor(arena, sample.name, &.{}) else plain_name;
        system_color.* = if (list_settings.use_unique_system_colors and sample.system.len > 0) system_store.colorFor(arena, sample.system, &.{}) else list_look.systemColor(theme, list_settings.system_name_color);
    }

    var stat_labels: std.EnumArray(list_look.Stat, StatLabel) = .initUndefined();
    for (std.enums.values(list_look.Stat)) |stat| {
        const kind = list_look.statKind(list_settings, stat);
        const unit = list_look.rateUnit(list_settings, stat);
        var writer: std.Io.Writer = .fixed(try arena.alloc(u8, list_look.STAT_TEXT_MAX));
        list_look.writeStat(&writer, .{ .stat = stat, .kind = kind, .value = panel_preview.sampleRate(kind, unit), .has_prefix = list_look.hasPrefix(list_settings, stat), .unit = unit });
        stat_labels.set(stat, .{
            .text = writer.buffered(),
            .has_trend = stat == .mining_rate and list_settings.show_mining_trend,
            .color = list_look.statColor(list_settings, stat),
            .is_shown = reads_logs and list_look.showsStat(list_settings, stat),
        });
    }

    return .{
        .theme = theme,
        .active_color = active_color,
        .name_colors = name_colors,
        .system_colors = system_colors,
        .alert_color = profile.notifications.alertFor(.fleet_invite).text_color orelse list_settings.notification_color,
        .chip_color = profile.notifications.alertFor(.fleet_invite).chip_color orelse list_settings.notification_chip_color,
        .name_size = @as(f32, @floatFromInt(list_settings.font_size)) * scale,
        .small_size = @as(f32, @floatFromInt(list_look.smallFontSize(list_settings.font_size))) * scale,
        .shows_systems = reads_logs and list_settings.show_system_name,
        .shows_security = list_settings.show_system_security,
        .shows_alerts = list_settings.show_notifications,
        .is_grouped = reads_logs and list_settings.group_by_system,
        .indicator = list_settings.indicator_style,
        .stat_labels = stat_labels,
        .footer_height = list_look.metrics(theme, list_settings).footer_height,
        .scale = scale,
    };
}

/// `is_shown` is whether the list shows the part's text; the active row's always is.
fn openPart(window: *Window, context: *ui.Frame, look: *const Look, base: ui.Style, background: u32, part: Part, is_shown: bool) !panel_preview.Part {
    var part_style = base.with(.{ .background = color_convert.solid(background) });
    var inset = [2]f32{ 0, 0 };
    // The row's own padding already places the active row's content.
    if (part != .active_client) {
        // The pill's fill would cover the outline's top and bottom edges.
        const inset_y: f32 = if (part == .alerts) panel_preview.PART_BORDER else 0;
        inset = .{ look.scaled(PART_PADDING), inset_y };
        part_style.padding = .xy(inset[0], inset[1]);
    }
    return window.kept.client_list.picker.openPart(context, part_style, inset, part, is_shown);
}

/// A row's dot or square, in a slot as wide as the biggest one so names line up.
fn indicator(context: *ui.Frame, key: ui.Key, color: u32, is_lit: bool, look: *const Look) !void {
    const diameter = 2 * (if (is_lit) list_look.LIT_BADGE_RADIUS else list_look.BADGE_RADIUS);
    const shape: ui.Style = switch (look.indicator) {
        .dot => .{ .width = .fixed(look.scaled(diameter)), .height = .fixed(look.scaled(diameter)), .radius = .{ .fixed = look.scaled(diameter) / 2 } },
        .square => blk: {
            const tag: Tag = look.theme.rows.tag orelse .{ .size = diameter, .radius = 0 };
            const side = look.scaled(tag.size);
            break :blk .{ .width = .fixed(side), .height = .fixed(side), .radius = .{ .fixed = look.scaled(@intCast(tag.radius)) } };
        },
        .none => return,
    };
    const arena = context.arena();
    const slot_style = try arena.create(ui.Style);
    slot_style.* = .{ .width = .fixed(look.scaled(list_look.indicatorWidth(look.theme))), .direction = .row, .justify = .center, .@"align" = .center };
    const slot = Rect{ .key = key, .style = slot_style };
    _ = try slot.open(context);
    const indicator_shape = try arena.create(ui.Style);
    indicator_shape.* = shape.with(.{ .background = color_convert.solid(color) });
    try context.e(Rect{ .key = key.indexed(1), .style = indicator_shape });
    try slot.close(context);
}
