//! The Client List pages' preview: the panel with sample clients, set out and coloured as the settings say; main thread only.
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
const preview_scene = @import("../preview_scene.zig");
const window_mod = @import("../../window.zig");

const Rect = ui.component.Rect;
const Text = ui.component.Text;
const Tag = theme_mod.Rows.Tag;
const Theme = theme_mod.Theme;
const Window = window_mod.Window;

/// One line of sample rows, one per column.
const SAMPLE_LINE: ui.Style = .{ .width = .grow(), .direction = .row };
/// Drawn in Fleet Invite's own colour, or the list's alert colour when it has none.
const SAMPLE_ALERT = "Fleet Invite";
/// As few as show everything a row can; two share each system, so grouping by system adds only two headings.
const SAMPLES = [_]Sample{
    .{ .name = "Pilot Alpha", .state = .active, .system = "Jita", .security_tenths = 9 },
    .{ .name = "Pilot Bravo", .state = .inactive, .system = "Jita", .security_tenths = 9, .stats = &.{ .incoming_dps, .outgoing_dps } },
    .{ .name = "Pilot Delta", .state = .inactive, .has_alert = true, .system = "Tama", .security_tenths = 3, .stats = &.{ .mining_rate, .bounty_rate } },
    .{ .name = "Pilot Charlie", .state = .excluded, .system = "Tama", .security_tenths = 3 },
};

const Sample = struct {
    name: []const u8,
    state: enum { active, inactive, excluded },
    system: []const u8,
    security_tenths: i8,
    /// In place of its system, while the list shows alerts.
    has_alert: bool = false,
    /// Rates on a line under its name, at most two so each fits a column.
    stats: []const list_look.Stat = &.{},
};

/// The preview's elements, each of which its rows index into.
const Element = enum(usize) { panel, header, header_gap, line, heading, empty_cell, row, totals };

/// One rate as the panel draws it.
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
    /// Keys everything drawn.
    base: ui.Key,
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

    fn key(self: *const Look, element: Element) ui.Key {
        return self.base.indexed(@backingInt(element));
    }
};

/// In list_look's look, with sample clients in the list's order and grouping, over a client.
/// `base`: keys it apart from the same preview on the tab's other page, as the search draws both in one frame.
pub fn show(window: *Window, context: *ui.Frame, scene: *const preview_scene.Scene, base: ui.Key) !void {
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
    const row_height = if (readsLogs(window) and list_look.showsAnyStat(list_settings)) sizes.stats_row_height else sizes.row_height;
    var lines: std.ArrayList(list_look.Line) = .empty;
    const rows_height = try list_look.layOutLines(arena, &lines, &rows, &names, .{ .columns = column_count, .groups_by_system = is_grouped, .top = 0, .row_height = row_height });

    const shows_totals = list_look.showsTotals(list_settings) and readsLogs(window);
    const width = sizes.column_width * @as(i32, @intCast(column_count));
    const height = sizes.header_height + theme.rows.header_gap + rows_height + if (shows_totals) sizes.footer_height else theme.rows.bottom_gap;
    const look = try lookOf(window, arena, base, scene.scaleFor(.{ @floatFromInt(width), @floatFromInt(height) }));

    try scene.backdrop(window, context);
    // The totals footer pads the bottom itself.
    const panel_style = try panel_preview.frameStyle(arena, theme, look.scale, list_settings.opacity, .{
        .width = .fixed(look.scaled(width)),
        .padding = .init(0, 0, if (shows_totals) 0 else look.scaled(theme.rows.bottom_gap), 0),
    });
    const panel = Rect{ .key = look.key(.panel), .style = panel_style };
    _ = try panel.open(context);
    const count_text = list_look.countText(try arena.create([list_look.COUNT_TEXT_MAX]u8), SAMPLES.len);
    try panel_preview.headerBar(context, look.key(.header), .{ .theme = theme, .title = list_look.HEADER_TEXT, .count = count_text, .scale = look.scale });
    const header_gap = try arena.create(ui.Style);
    header_gap.* = .{ .height = .fixed(look.scaled(theme.rows.header_gap)) };
    try context.e(Rect{ .key = look.key(.header_gap), .style = header_gap });

    // A short last line keeps its cells' width.
    const cell_height = look.scaled(row_height);
    const empty_cell = try arena.create(ui.Style);
    empty_cell.* = .{ .width = .grow(), .height = .fixed(cell_height) };
    for (lines.items, 0..) |line, line_index| {
        const line_rows = rows[line.first_row_index..][0..line.row_count];
        if (line.is_heading) {
            try groupHeading(context, look.key(.heading).indexed(line_index), line_rows, &look);
            continue;
        }
        const line_rect = Rect{ .key = look.key(.line).indexed(line_index), .style = &SAMPLE_LINE };
        _ = try line_rect.open(context);
        for (line_rows) |index| try sampleRow(context, SAMPLES[index], index, cell_height, &look);
        for (line.row_count..column_count) |column| try context.e(Rect{ .key = look.key(.empty_cell).indexed(line_index * column_count + column), .style = empty_cell });
        try line_rect.close(context);
    }
    if (shows_totals) try totalsFooter(context, &look);
    try panel.close(context);
}

/// Simple Mode reads no logs, so its preview leaves out what needs them.
fn readsLogs(window: *const Window) bool {
    return !window.session.global().target.simple_mode;
}

/// The system's name and security, a rule, and how many samples are there, as the panel heads a group; `rows` index SAMPLES.
fn groupHeading(context: *ui.Frame, key: ui.Key, rows: []const usize, look: *const Look) !void {
    const arena = context.arena();
    const first = SAMPLES[rows[0]];
    const heading: panel_preview.GroupHeading = try .open(context, key, look.theme, look.scale, look.scaled(look.theme.padding_x));
    const text_size = look.scaled(look.theme.fonts.small.size);
    const title_group = Rect{ .key = key.indexed(1), .style = try groupStyle(arena, look.scaled(list_look.SECURITY_GAP)) };
    _ = try title_group.open(context);
    const title = std.ascii.upperString(try arena.alloc(u8, first.system.len), first.system);
    try context.e(Text{ .selectable = false, .key = key.indexed(2), .content = title, .style = try widgets.textStyle(arena, look.system_colors[rows[0]], text_size, .{}) });
    if (look.shows_security) {
        const security_text = security.securityText(try arena.create([security.SECURITY_TEXT_MAX]u8), first.security_tenths);
        try context.e(Text{ .selectable = false, .key = key.indexed(3), .content = security_text, .style = try widgets.textStyle(arena, security.securityTextColor(&security.EVE_COLORS, first.security_tenths), text_size, .{}) });
    }
    try title_group.close(context);
    try heading.close(context, look.theme.colors.divider, rows.len);
}

/// A rule over the sample rates added up.
fn totalsFooter(context: *ui.Frame, look: *const Look) !void {
    const arena = context.arena();
    const key = look.key(.totals);
    const footer_style = try arena.create(ui.Style);
    footer_style.* = .{
        .width = .grow(),
        .height = .fixed(look.scaled(look.footer_height)),
        .direction = .row,
        .@"align" = .center,
        .gap = look.scaled(list_look.STAT_GAP),
        .padding = .xy(look.scaled(look.theme.padding_x), 0),
        .border_width = .edges(1, 0, 0, 0),
        .border_color = color_convert.solid(look.theme.colors.divider),
    };
    const footer = Rect{ .key = key, .style = footer_style };
    _ = try footer.open(context);
    try context.e(Text{ .selectable = false, .key = key.indexed(1), .content = list_look.TOTALS_TEXT, .style = try widgets.textStyle(arena, look.theme.colors.muted, look.small_size, .{ .is_bold = look.theme.fonts.has_bold_names }) });
    for (std.enums.values(list_look.Stat), 2..) |stat, index| {
        const label = look.stat_labels.get(stat);
        if (!label.is_shown) continue;
        try context.e(Text{ .selectable = false, .key = key.indexed(index), .content = label.text, .style = try widgets.textStyle(arena, label.color, look.small_size, .{}) });
    }
    try footer.close(context);
}

fn sampleRow(context: *ui.Frame, sample: Sample, index: usize, height: f32, look: *const Look) !void {
    const arena = context.arena();
    const theme = look.theme;
    const is_bold = theme.fonts.has_bold_names;
    const key = look.key(.row).indexed(index);
    const row_style = try arena.create(ui.Style);
    row_style.* = .{
        .width = .grow(),
        .height = .fixed(height),
        .direction = .row,
        .@"align" = .center,
        .gap = look.scaled(theme.rows.indicator_gap),
        .padding = .xy(look.scaled(theme.rows.padding_x), 0),
    };
    switch (sample.state) {
        .active => {
            // The row's fill stops short of its sides.
            const fill_inset = look.scaled(theme.rows.fill_inset);
            const inset_style = try arena.create(ui.Style);
            inset_style.* = .{ .width = .grow(), .direction = .row, .padding = .xy(fill_inset, 0) };
            const inset = Rect{ .key = key, .style = inset_style };
            _ = try inset.open(context);
            row_style.* = row_style.with(.{
                .padding = .xy(look.scaled(theme.rows.padding_x) - fill_inset, 0),
                .background = color_convert.solid(list_look.activeTint(theme, look.active_color)),
            });
            const row = Rect{ .key = key.indexed(4), .style = row_style };
            _ = try row.open(context);
            try indicator(context, key.indexed(1), look.active_color, true, look);
            try context.e(Text{ .selectable = false, .key = key.indexed(2), .content = sample.name, .style = try widgets.textStyle(arena, look.name_colors[index], look.name_size, .{ .is_grown = true, .is_bold = is_bold }) });
            try systemSlot(context, sample, look.system_colors[index], key.indexed(3), look);
            try row.close(context);
            try inset.close(context);
        },
        .inactive => {
            const row = Rect{ .key = key, .style = row_style };
            _ = try row.open(context);
            try indicator(context, key.indexed(1), theme.colors.inactive_mark, false, look);
            const lines = Rect{ .key = key.indexed(4), .style = try linesStyle(arena, look) };
            _ = try lines.open(context);
            try context.e(Text{ .selectable = false, .key = key.indexed(2), .content = sample.name, .style = try widgets.textStyle(arena, look.name_colors[index], look.name_size, .{ .is_bold = is_bold }) });
            try statsLine(context, sample.stats, key.indexed(5), look);
            try lines.close(context);
            if (sample.has_alert and look.shows_alerts) try pill(context, key.indexed(3), look) else try systemSlot(context, sample, look.system_colors[index], key.indexed(3), look);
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

/// The system then its security.
fn systemSlot(context: *ui.Frame, sample: Sample, system_color: u32, key: ui.Key, look: *const Look) !void {
    // Grouped rows sit under their system's heading.
    if (look.is_grouped or !look.shows_systems) return;
    const arena = context.arena();
    const group = Rect{ .key = key, .style = try groupStyle(arena, look.scaled(list_look.SECURITY_GAP)) };
    _ = try group.open(context);
    const is_bold = look.theme.fonts.has_bold_names;
    try context.e(Text{ .selectable = false, .key = key.indexed(1), .content = sample.system, .style = try widgets.textStyle(arena, system_color, look.small_size, .{ .is_bold = is_bold }) });
    const security_text = security.securityText(try arena.create([security.SECURITY_TEXT_MAX]u8), sample.security_tenths);
    if (look.shows_security) try context.e(Text{ .selectable = false, .key = key.indexed(2), .content = security_text, .style = try widgets.textStyle(arena, security.securityTextColor(&security.EVE_COLORS, sample.security_tenths), look.small_size, .{ .is_bold = is_bold }) });
    try group.close(context);
}

/// The sample alert in its pill.
fn pill(context: *ui.Frame, key: ui.Key, look: *const Look) !void {
    const arena = context.arena();
    const pill_style = try arena.create(ui.Style);
    pill_style.* = .{
        .background = color_convert.solid(list_look.pillFill(look.theme, palette.ERROR, look.chip_color)),
        .border_width = .all(1),
        .border_color = color_convert.solid(list_look.pillBorder(look.theme, palette.ERROR)),
        .radius = .{ .fixed = look.scaled(@intCast(look.theme.radius)) },
        .padding = .xy(look.scaled(list_look.PILL_PADDING_X - 1), 0),
    };
    const box = Rect{ .key = key, .style = pill_style };
    _ = try box.open(context);
    try context.e(Text{ .selectable = false, .key = key.indexed(1), .content = SAMPLE_ALERT, .style = try widgets.textStyle(arena, look.alert_color, look.small_size, .{ .is_bold = look.theme.fonts.has_bold_names }) });
    try box.close(context);
}

/// Those of a row's rates the list shows, under its name; nothing without one.
fn statsLine(context: *ui.Frame, stats: []const list_look.Stat, key: ui.Key, look: *const Look) !void {
    const are_any_shown = for (stats) |stat| {
        if (look.stat_labels.get(stat).is_shown) break true;
    } else false;
    if (!are_any_shown) return;
    const arena = context.arena();
    const group = Rect{ .key = key, .style = try groupStyle(arena, look.scaled(list_look.STAT_GAP)) };
    _ = try group.open(context);
    for (stats, 1..) |stat, index| {
        const label = look.stat_labels.get(stat);
        if (!label.is_shown) continue;
        const rate = Rect{ .key = key.indexed(index), .style = try groupStyle(arena, look.scaled(trend_mark.TEXT_GAP)) };
        _ = try rate.open(context);
        try context.e(Text{ .selectable = false, .key = rate.key.indexed(1), .content = label.text, .style = try widgets.textStyle(arena, label.color, look.small_size, .{}) });
        if (label.has_trend) try panel_preview.trendMark(context, rate.key.indexed(2), look.small_size, 1);
        try rate.close(context);
    }
    try group.close(context);
}

fn lookOf(window: *const Window, arena: std.mem.Allocator, base: ui.Key, scale: f32) !Look {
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
        system_color.* = if (list_settings.use_unique_system_colors) system_store.colorFor(arena, sample.system, &.{}) else list_look.systemColor(theme, list_settings.system_name_color);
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
        .base = base,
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
