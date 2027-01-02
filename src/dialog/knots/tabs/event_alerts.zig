//! The Alerts tab's Game Alerts page: a table of what can happen in the game, by category, beside the selected event's settings; main thread only.
const ui = @import("ui");
const notification = @import("../../../notifications/notification.zig");
const style = @import("../style.zig");
const widgets = @import("../widgets.zig");
const names = @import("alerts/names.zig");
const cards = @import("alerts/cards.zig");
const head = @import("alerts/head.zig");
const table = @import("alerts/table.zig");
const triggers = @import("alerts/triggers.zig");
const alert_options = @import("alert_options.zig");
const lang = @import("../../../lang/lang.zig");
const window_mod = @import("../window.zig");

const Rect = ui.component.Rect;
const Window = window_mod.Window;

/// Kept from one opening of the window to the next.
pub const Kept = struct {
    selected: notification.Kind = names.GAME_KINDS[0],
};

pub fn show(window: *Window, context: *ui.Frame) !void {
    try alert_options.logsNotice(window, context, .str("knots.events.logs"));
    const options = try window.widgets.openPageGroup(context, .str("knots.events.all"), window.session.profile().target.notifications.enabled);
    const table_width = try table.width(context);
    var bench = try window.widgets.openSizedBench(context, "Game Alerts", table_width);
    triggers.captureLabels(window);
    try eventTable(window, context, table_width);
    try bench.openDetail(context);
    const selected = window.kept.event_alerts.selected;
    try head.show(window, context, .{ .event = selected });
    try cards.show(window, context, "events", .{ .event = selected });
    try bench.close(context);
    try options.close(context);
}

/// Each category's events under its own headings, which scroll with them.
fn eventTable(window: *Window, context: *ui.Frame, table_width: f32) !void {
    const card = Rect{ .key = .str("knots.events.table"), .style = try widgets.withWidth(context, &style.alert_table, table_width) };
    _ = try card.open(context);
    const rows = try window.widgets.openScrollPane(context, .str("knots.events.rows"), style.alert_table_scroll);
    var last_category: ?notification.Category = null;
    for (names.GAME_KINDS) |kind| {
        const category = notification.categoryOf(kind);
        if (last_category != category) {
            try table.header(context, ui.Key.str("knots.events.category").indexed(@backingInt(category)), .{ .title = names.ofCategory(category), .is_first = last_category == null });
            last_category = category;
        }
        // The details name it in full.
        window.search.captureText(lang.text(names.full(kind)));
        const action = try table.row(window, context, ui.Key.str("knots.events.row").indexed(@backingInt(kind)), .{ .event = kind }, lang.text(names.short(kind)), table_width, kind == window.kept.event_alerts.selected);
        if (action == .picked) window.kept.event_alerts.selected = kind;
    }
    try rows.close(context);
    try card.close(context);
}
