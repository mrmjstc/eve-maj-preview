//! The General tab's ore, ice, moon and gas prices, which mining's ISK rates use; main thread only.
const std = @import("std");
const ui = @import("ui");
const ores = @import("../../../activity/ores.zig");
const ore_prices = @import("../../../activity/ore_prices.zig");
const style = @import("../style.zig");
const widgets = @import("../widgets.zig");
const lang = @import("../../../lang/lang.zig");
const window_mod = @import("../window.zig");

const Rect = ui.component.Rect;
const Text = ui.component.Text;
const Window = window_mod.Window;

const SECTION_TITLE = "Ore, Ice and Gas Prices";
pub const PLACE: widgets.Place = .{ .page = .logs_and_prices, .section = widgets.sectionKey(SECTION_TITLE) };

const ROWS_KEY: ui.Key = .str("knots.ore.rows");
const CATEGORY_LABELS: std.EnumArray(ores.Category, []const u8) = .init(.{ .ore = "Ore", .ice = "Ice", .moons = "Moons", .gas = "Gas" });
/// The price table's least height, where the page scrolls instead, e.g. in a small window.
const MIN_TABLE_HEIGHT: f32 = 320;

/// Reset each time the window opens.
pub const State = struct {
    /// Whose prices the table lists.
    category: ores.Category = .ore,
};

pub fn show(window: *Window, context: *ui.Frame) !void {
    try refreshing(window, context);
    try prices(window, context);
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

fn refreshing(window: *Window, context: *ui.Frame) !void {
    const card = try window.widgets.openCard(context, SECTION_TITLE, .{});
    const global = window.session.global();
    window.widgets.describeRow("Jita buy prices, from EVE's market.");
    try window.bind.segmented(context, global, "ore_price_refresh", "Refresh Prices", &.{ "Never", "1 Day", "7 Days", "30 Days" });
    const fetched_at_seconds = global.get("ore_prices_fetched_at_seconds");
    window.widgets.describeRow(if (fetched_at_seconds > 0) "Type over any price to set your own, until the next refresh." else "These are the prices the app came with. Type over any of them.");
    const row = try window.widgets.openBinding(context, .src(@src()), try refreshedLabel(context.arena(), fetched_at_seconds));
    if (try widgets.glyphButton(context, .src(@src()), .refresh, "Refresh Now", &style.add_button, window.host.isFetchingPrices())) {
        if (window.host.fetchPrices()) window.status.show(.info, "Fetching {n} price(s)", .{ .n = ore_prices.NAMES.len });
    }
    try row.close(context);
    try card.close(context);
}

/// In EVE time (UTC), the clock players already go by.
fn refreshedLabel(arena: std.mem.Allocator, fetched_at_seconds: i64) ![]const u8 {
    if (fetched_at_seconds <= 0) return "Never refreshed";
    const fetched_at: std.time.epoch.EpochSeconds = .{ .secs = @intCast(fetched_at_seconds) };
    const year_day = fetched_at.getEpochDay().calculateYearDay();
    const month_day = year_day.calculateMonthDay();
    const time = fetched_at.getDaySeconds();
    const date = try arena.print("{d}-{d:0>2}-{d:0>2} {d:0>2}:{d:0>2}", .{
        year_day.year,
        month_day.month.numeric(),
        month_day.day_index + 1,
        time.getHoursIntoDay(),
        time.getMinutesIntoHour(),
    });
    return lang.format(arena, "Last refreshed {date} EVE time", .{ .date = date });
}

/// One category's table, which scrolls by itself; its names are fixed, since mined-ore log lines are matched against them.
fn prices(window: *Window, context: *ui.Frame) !void {
    const category = window.mining.category;
    const card = try window.widgets.openCard(context, "Prices", .{
        .hint = "Used for ISK mining rates.",
        .picker = .{ .options = &CATEGORY_LABELS.values, .selected = @backingInt(category) },
    });
    if (card.picked) |picked| {
        window.mining.category = std.enums.values(ores.Category)[picked];
        context.requestRedraw();
    }
    // All of them, so a search finds the card by an ore in another category too.
    for (ores.CATALOG) |entry| window.widgets.search.captureText(entry.name);

    const header = Rect{ .key = .src(@src()), .style = &style.table_header };
    _ = try header.open(context);
    try context.e(Text{ .selectable = false, .key = .src(@src()), .content = lang.text(CATEGORY_LABELS.get(category)), .style = &style.table_heading_name });
    try context.e(Text{ .selectable = false, .key = .src(@src()), .content = lang.text("Volume each"), .style = &style.table_heading_volume });
    const price_heading = Rect{ .key = .src(@src()), .style = &style.table_heading_price_box };
    _ = try price_heading.open(context);
    try context.e(Text{ .selectable = false, .key = .src(@src()), .content = lang.text("ISK each"), .style = &style.table_heading });
    try price_heading.close(context);
    try header.close(context);

    const height = try widgets.remainingHeight(context, ROWS_KEY, MIN_TABLE_HEIGHT);
    const rows = try window.widgets.openScrollPane(context, ROWS_KEY, .{
        .pane = try widgets.withMaxHeight(context, style.table_scroll.pane, height),
        .scrolling = try widgets.withMaxHeight(context, style.table_scroll.scrolling, height),
        .content = style.table_scroll.content,
    });
    for (ores.CATALOG, 0..) |entry, index| {
        if (entry.category == category) try oreRow(window, context, entry, index);
    }
    try rows.close(context);
    try card.close(context);
}

fn oreRow(window: *Window, context: *ui.Frame, entry: ores.Ore, catalog_index: usize) !void {
    const arena = context.arena();
    const key = ui.Key.str("knots.ore").indexed(catalog_index);
    const row = Rect{ .key = key, .interactive = true, .style = &style.table_row };
    _ = try row.open(context);
    try context.e(Text{ .selectable = false, .key = key.indexed(1), .content = entry.name, .style = &style.table_name });
    try context.e(Text{ .selectable = false, .key = key.indexed(2), .content = try arena.print("{d} m\u{00B3}", .{entry.volume_m3}), .style = &style.table_volume });
    const previous_name = window.widgets.useControlName(entry.name);
    defer _ = window.widgets.useControlName(previous_name);
    const box_key = key.indexed(3);
    const shown = try arena.print("{d:.2}", .{orePrice(window, entry)});
    const typed = window.bind.typedText(box_key);
    const box_style = try rightAlignedInput(context, if (typed.len > 0) typed else shown);
    if (try window.bind.valueBox(context, box_key, shown, box_style)) |price| setOrePrice(window, entry.name, price);
    try row.close(context);
}

/// style.price_input with `text` against its right edge, which a knots text box can't do itself.
fn rightAlignedInput(context: *ui.Frame, text: []const u8) !*const ui.Style {
    const padding = comptime style.price_input.padding.?;
    const text_width = try widgets.textWidth(context, text, &style.price_input);
    // knots draws a text box's border 1 px wide on each side.
    const borders_width = 2;
    const aligned = try context.arena().create(ui.Style);
    aligned.* = style.price_input.with(.{ .padding = .init(padding.top(), padding.right(), padding.bottom(), @max(padding.left(), style.PRICE_INPUT_WIDTH - text_width - padding.right() - borders_width)) });
    return aligned;
}

/// The saved override, or the catalogue's own price.
fn orePrice(window: *Window, entry: ores.Ore) f64 {
    for (window.session.global().target.ore_table.items) |override| {
        if (std.mem.eql(u8, override.name, entry.name)) return override.price;
    }
    return entry.price;
}
