//! The Client List's rates as a table: a row for each, with how it's counted, written and refreshed; main thread only.
const std = @import("std");
const ui = @import("ui");
const config = @import("../../../../config.zig");
const list_look = @import("../../../../panels/list_look.zig");
const session = @import("../../session.zig");
const style = @import("../../style.zig");
const widgets = @import("../../widgets.zig");
const mining = @import("../mining.zig");
const settings_table = @import("../settings_table.zig");
const lang = @import("../../../../lang/lang.zig");
const window_mod = @import("../../window.zig");

const ListRef = session.Ref(config.ListView);
const Rect = ui.component.Rect;
const Table = settings_table.Table(Column);
const Text = ui.component.Text;
const Window = window_mod.Window;

const MEASURES = [_][]const u8{ "m3", "ISK" };
const PERIODS = [_][]const u8{ "Minute", "Hour" };
/// What a row's first cell holds beside the rate's name.
const NAME_LEAD = style.SWITCH_WIDTH + style.settings_table_name.gap.?;

const Column = enum {
    color,
    prefix,
    unit,
    period,
    trend,
    window,
    interval,

    /// English.
    pub fn heading(self: Column) []const u8 {
        return switch (self) {
            .color => "Color",
            .prefix => "Prefix",
            .unit => "Unit",
            .period => "Per",
            .trend => "Trend",
            .window => "Averaged Over",
            .interval => "Updates Every",
        };
    }
};

/// The list's fields for one rate.
const RateFields = struct {
    /// English.
    name: []const u8,
    show_field: []const u8,
    prefix_field: []const u8,
    color_field: []const u8,
    window_field: []const u8,
    interval_field: []const u8,
};

pub fn show(window: *Window, context: *ui.Frame, list_view: ListRef) !void {
    const heading = try window.widgets.openHeading(context, "Rates:list", "Rates", "Shown under each client's name.");
    try totals(window, context, list_view);
    const card = try heading.openCard(context);
    const room = window.widgets.pageWidth() - 2 * style.SECTION_EDGE;
    var name_width: f32 = 0;
    inline for (comptime std.enums.values(list_look.Stat)) |stat| name_width = @max(name_width, try widgets.textWidth(context, lang.text(comptime fieldsOf(stat).name), &style.label));
    const table: Table = try .measure(context, .init(.{
        .color = style.CONTROL_HEIGHT,
        .prefix = style.CHECKBOX_SIZE,
        .unit = try widgets.segmentedWidth(context, &MEASURES),
        .period = try widgets.segmentedWidth(context, &PERIODS),
        .trend = style.CHECKBOX_SIZE,
        .window = style.NUMBER_WIDTH,
        .interval = style.NUMBER_WIDTH,
    }), NAME_LEAD + @ceil(name_width), room);
    try table.header(window, context, .str("knots.client_list.rates.header"), "Rate");
    inline for (comptime std.enums.values(list_look.Stat)) |stat| try rateRow(window, context, list_view, stat, &table, table.nameRoom(room) - NAME_LEAD);
    if (list_view.get("mining_measure") == .isk) try window.widgets.cardNote(context, .str("knots.client_list.rates.prices"), "ISK from mining uses your ore prices.", .{ .label = "Ore Prices", .place = mining.PLACE });
    try card.close(context);
}

/// Whether a last line adds the rates up, at the end of the table's heading.
fn totals(window: *Window, context: *ui.Frame, list_view: ListRef) !void {
    const label = lang.text("Totals");
    window.search.captureText(label);
    try context.e(Text{ .selectable = false, .key = .src(@src()), .content = label, .style = &style.page_head_label });
    const previous_name = window.widgets.useControlName(label);
    defer _ = window.widgets.useControlName(previous_name);
    try window.bind.switchBox(context, list_view, "show_totals");
}

fn rateRow(window: *Window, context: *ui.Frame, list_view: ListRef, comptime stat: list_look.Stat, table: *const Table, name_room: f32) !void {
    const fields = comptime fieldsOf(stat);
    const key = ui.Key.str("knots.client_list.rate").indexed(@backingInt(stat));
    const row = try window.widgets.openTableRow(context, key, table.gap, "");
    const shown = lang.text(fields.name);
    window.search.captureText(shown);
    const previous_name = window.widgets.useControlName(shown);
    defer _ = window.widgets.useControlName(previous_name);

    const name = Rect{ .key = key.indexed(1), .style = &style.settings_table_name };
    _ = try name.open(context);
    try window.bind.switchBox(context, list_view, fields.show_field);
    const is_shown = list_view.get(fields.show_field);
    try context.e(Text{ .selectable = false, .key = key.indexed(2), .content = try widgets.fittedText(context, shown, &style.label, name_room), .style = if (is_shown) &style.settings_table_name_text else &style.muted_text });
    try name.close(context);

    {
        const cell = try openCell(window, context, table, key, .color);
        defer window.widgets.useRowPart(null);
        try window.bind.rgbBox(context, list_view, fields.color_field);
        try cell.close(context);
    }
    {
        const cell = try openCell(window, context, table, key, .prefix);
        defer window.widgets.useRowPart(null);
        try window.bind.checkbox(context, list_view, fields.prefix_field);
        try cell.close(context);
    }
    try countedCells(window, context, list_view, stat, table, key);
    try timeCells(window, context, list_view, stat, table, key);
    try row.close(context);
    if (row.is_clicked) list_view.set(fields.show_field, !is_shown);
}

/// What the rate counts and over how long, and whether it says where it's heading.
fn countedCells(window: *Window, context: *ui.Frame, list_view: ListRef, comptime stat: list_look.Stat, table: *const Table, key: ui.Key) !void {
    defer window.widgets.useRowPart(null);
    switch (stat) {
        .incoming_dps, .outgoing_dps => {
            try table.textCell(context, key, .unit, lang.text("Damage"));
            try table.textCell(context, key, .period, lang.text("Second"));
            try table.emptyCell(context, key, .trend);
        },
        .mining_rate => {
            const unit = try openCell(window, context, table, key, .unit);
            try window.bind.segmentedBox(context, list_view, "mining_measure", &MEASURES);
            try unit.close(context);
            const period = try openCell(window, context, table, key, .period);
            switch (list_view.get("mining_measure")) {
                .volume => try window.bind.segmentedBox(context, list_view, "mining_m3_rate_unit", &PERIODS),
                .isk => try window.bind.segmentedBox(context, list_view, "mining_isk_rate_unit", &PERIODS),
            }
            try period.close(context);
            const trend = try openCell(window, context, table, key, .trend);
            try window.bind.checkbox(context, list_view, "show_mining_trend");
            try trend.close(context);
        },
        .bounty_rate => {
            try table.textCell(context, key, .unit, lang.text("ISK"));
            const period = try openCell(window, context, table, key, .period);
            try window.bind.segmentedBox(context, list_view, "bounty_isk_rate_unit", &PERIODS);
            try period.close(context);
            try table.emptyCell(context, key, .trend);
        },
    }
}

fn timeCells(window: *Window, context: *ui.Frame, list_view: ListRef, comptime stat: list_look.Stat, table: *const Table, key: ui.Key) !void {
    const fields = comptime fieldsOf(stat);
    // Shared with Incoming DPS, whose row sets them.
    if (stat == .outgoing_dps) {
        const seconds = lang.text("s");
        try table.textCell(context, key, .window, try context.arena().print("{d} {s}", .{ list_view.get(fields.window_field), seconds }));
        try table.textCell(context, key, .interval, try context.arena().print("{d} {s}", .{ @as(f64, @floatFromInt(list_view.get(fields.interval_field))) / std.time.ms_per_s, seconds }));
        return;
    }
    defer window.widgets.useRowPart(null);
    const average = try openCell(window, context, table, key, .window);
    try window.bind.unitNumberBox(context, list_view, fields.window_field, "s", .{});
    try average.close(context);
    const interval = try openCell(window, context, table, key, .interval);
    try window.bind.unitNumberBox(context, list_view, fields.interval_field, "s", .{ .shows_seconds = true });
    try interval.close(context);
}

/// Names the cell's control after its column.
fn openCell(window: *Window, context: *ui.Frame, table: *const Table, key: ui.Key, column: Column) !Rect {
    window.widgets.useRowPart(lang.text(column.heading()));
    return table.openCell(context, key, column);
}

fn fieldsOf(stat: list_look.Stat) RateFields {
    return switch (stat) {
        .incoming_dps => .{
            .name = "Incoming DPS",
            .show_field = "show_incoming_dps",
            .prefix_field = "show_incoming_prefix",
            .color_field = "incoming_dps_color",
            .window_field = "dps_window_seconds",
            .interval_field = "dps_update_interval_ms",
        },
        .outgoing_dps => .{
            .name = "Outgoing DPS",
            .show_field = "show_outgoing_dps",
            .prefix_field = "show_outgoing_prefix",
            .color_field = "outgoing_dps_color",
            .window_field = "dps_window_seconds",
            .interval_field = "dps_update_interval_ms",
        },
        .mining_rate => .{
            .name = "Mining Rate",
            .show_field = "show_mining_rate",
            .prefix_field = "show_mining_prefix",
            .color_field = "mining_rate_color",
            .window_field = "mining_window_seconds",
            .interval_field = "mining_update_interval_ms",
        },
        .bounty_rate => .{
            .name = "Bounty Rate",
            .show_field = "show_bounty_rate",
            .prefix_field = "show_bounty_prefix",
            .color_field = "bounty_rate_color",
            .window_field = "bounty_window_seconds",
            .interval_field = "bounty_update_interval_ms",
        },
    };
}
