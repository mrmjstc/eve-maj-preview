//! The General tab's Ore / Ice / Gas Prices section, whose prices mining's ISK rates use; main thread only.
const std = @import("std");
const ui = @import("ui");
const ores = @import("../../../activity/ores.zig");
const ore_prices = @import("../../../activity/ore_prices.zig");
const style = @import("../style.zig");
const widgets = @import("../widgets.zig");
const lang = @import("../../../lang/lang.zig");
const window_mod = @import("../window.zig");

const Rect = ui.component.Rect;
const Button = ui.component.Button;
const Text = ui.component.Text;
const Window = window_mod.Window;

const SECTION_TITLE = "Ore / Ice / Gas Prices";
pub const PLACE: widgets.Place = .{ .tab = .general, .section = widgets.sectionKey(SECTION_TITLE) };

/// Reset each time the window opens.
pub const State = struct {
    /// Not saved: the table starts hidden each time the window opens.
    is_table_shown: bool = false,
};

pub fn show(window: *Window, context: *ui.Frame) !void {
    const prices_section = try window.widgets.openSharedSection(context, SECTION_TITLE, "\"Fetch Prices\" pulls current Jita buy prices from EVE's market.", &style.section);
    try window.bind.segmented(context, window.session.global(), "ore_price_refresh", "Auto Refresh", &.{ "Never", "1 Day", "7 Days", "30 Days" });
    try window.widgets.separator(context, .str("knots.mining.separator.refresh"));
    try priceControls(window, context);
    if (window.mining.is_table_shown) {
        const inset = Rect{ .key = .src(@src()), .style = &style.inset_column };
        _ = try inset.open(context);
        try oreTable(window, context);
        try inset.close(context);
    }
    try prices_section.close(context);
}

/// Saved with the fetched prices, so discarding them discards it too.
pub fn stampPricesFetched(window: *Window, fetched_at_seconds: i64) void {
    window.session.global().set("ore_prices_fetched_at_seconds", fetched_at_seconds);
}

/// Adds no override when the price is already the catalogue's.
pub fn setOrePrice(window: *Window, name: []const u8, price: f64) void {
    const global = window.session.global();
    for (global.target.ore_table.items, 0..) |override, index| {
        if (std.mem.eql(u8, override.name, name)) return global.item("ore_table", index).set("price", price);
    }
    for (ores.CATALOG) |entry| {
        if (std.mem.eql(u8, entry.name, name) and entry.price == price) return;
    }
    const added = global.append("ore_table", .{}) orelse return;
    added.set("name", name);
    added.set("price", price);
}

/// Grouped by category, two ores to a row; names are fixed, since mined-ore log lines are matched against them.
fn oreTable(window: *Window, context: *ui.Frame) !void {
    const table = Rect{ .key = .src(@src()), .style = &style.table };
    _ = try table.open(context);
    const header = Rect{ .key = .src(@src()), .style = &style.table_header };
    _ = try header.open(context);
    for (0..2) |column| {
        const cell = Rect{ .key = ui.Key.str("knots.ore.heading").indexed(column), .style = &style.table_cell };
        _ = try cell.open(context);
        try context.e(Text{ .selectable = false, .key = ui.Key.str("knots.ore.heading_name").indexed(column), .content = lang.text("Name"), .style = &style.table_heading_grow });
        try context.e(Text{ .selectable = false, .key = ui.Key.str("knots.ore.heading_price").indexed(column), .content = lang.text("Price (ISK)"), .style = &style.table_heading_price });
        try cell.close(context);
    }
    try header.close(context);

    for (std.enums.values(ores.Category), 0..) |category, category_index| {
        const band = Rect{ .key = ui.Key.str("knots.ore.band").indexed(category_index), .style = if (category_index > 0) &style.table_band_separated else &style.table_band };
        _ = try band.open(context);
        try context.e(Text{ .selectable = false, .key = ui.Key.str("knots.ore.category").indexed(category_index), .content = lang.text(categoryName(category)), .style = &style.table_category_label });
        try band.close(context);
        try oreRows(window, context, category);
    }
    try table.close(context);
}

fn categoryName(category: ores.Category) []const u8 {
    return switch (category) {
        .ore => "Ore",
        .ice => "Ice",
        .moons => "Moons",
        .gas => "Gas",
    };
}

fn oreRows(window: *Window, context: *ui.Frame, category: ores.Category) !void {
    var catalog_indices: [ores.CATALOG.len]usize = undefined;
    var ore_count: usize = 0;
    for (ores.CATALOG, 0..) |entry, catalog_index| {
        if (entry.category != category) continue;
        catalog_indices[ore_count] = catalog_index;
        ore_count += 1;
    }
    var left_index: usize = 0;
    while (left_index < ore_count) : (left_index += 2) {
        const left_catalog_index = catalog_indices[left_index];
        const row = Rect{ .key = ui.Key.str("knots.ore.row").indexed(left_catalog_index), .style = &style.table_row };
        _ = try row.open(context);
        try oreCell(window, context, left_catalog_index);
        if (left_index + 1 < ore_count) {
            try oreCell(window, context, catalog_indices[left_index + 1]);
        } else {
            // Holds the lone ore to the left half, in line with the column above.
            try context.e(Rect{ .key = ui.Key.str("knots.ore.filler").indexed(left_catalog_index), .style = &style.table_cell });
        }
        try row.close(context);
    }
}

fn oreCell(window: *Window, context: *ui.Frame, catalog_index: usize) !void {
    const entry = ores.CATALOG[catalog_index];
    const cell = Rect{ .key = ui.Key.str("knots.ore.cell").indexed(catalog_index), .style = &style.table_cell };
    _ = try cell.open(context);
    try context.e(Text{ .selectable = false, .key = ui.Key.str("knots.ore.name").indexed(catalog_index), .content = entry.name, .style = &style.table_name_cell });
    const previous_name = window.widgets.useControlName(entry.name);
    defer _ = window.widgets.useControlName(previous_name);
    if (try window.bind.valueBox(context, ui.Key.str("knots.ore.price").indexed(catalog_index), orePrice(window, entry), &style.price_input)) |typed| {
        setOrePrice(window, entry.name, typed);
    }
    try cell.close(context);
}

/// The saved override, or the catalogue's own price.
fn orePrice(window: *Window, entry: ores.Ore) f64 {
    for (window.session.global().target.ore_table.items) |override| {
        if (std.mem.eql(u8, override.name, entry.name)) return override.price;
    }
    return entry.price;
}

fn priceControls(window: *Window, context: *ui.Frame) !void {
    const row = Rect{ .key = .src(@src()), .style = &style.button_row };
    _ = try row.open(context);
    const fetched_at_seconds = window.session.global().get("ore_prices_fetched_at_seconds");
    try context.e(Text{ .selectable = false, .key = .src(@src()), .content = try fetchedLabel(context.arena(), fetched_at_seconds), .style = &style.hint });
    const toggle_label = if (window.mining.is_table_shown) "Hide Prices" else "Show Prices";
    if ((try context.interact(Button{ .key = .src(@src()), .label = lang.text(toggle_label), .style = &style.plain_button })).clicked) {
        window.mining.is_table_shown = !window.mining.is_table_shown;
    }
    if (try widgets.glyphButton(context, .src(@src()), .refresh, "Fetch Prices", &style.add_button, window.host.isFetchingPrices())) {
        if (window.host.fetchPrices()) window.status.show(.info, "Fetching {n} price(s)", .{ .n = ore_prices.NAMES.len });
    }
    try row.close(context);
}

/// In EVE time (UTC), the clock players already go by.
fn fetchedLabel(arena: std.mem.Allocator, fetched_at_seconds: i64) ![]const u8 {
    if (fetched_at_seconds <= 0) return lang.text("Prices never fetched");
    const day: std.time.epoch.EpochSeconds = .{ .secs = @intCast(fetched_at_seconds) };
    const year_day = day.getEpochDay().calculateYearDay();
    const month_day = year_day.calculateMonthDay();
    const time = day.getDaySeconds();
    const date = try arena.print("{d}-{d:0>2}-{d:0>2} {d:0>2}:{d:0>2}", .{
        year_day.year,
        month_day.month.numeric(),
        month_day.day_index + 1,
        time.getHoursIntoDay(),
        time.getMinutesIntoHour(),
    });
    return lang.format(arena, "Last fetched {date} EVE time", .{ .date = date });
}
