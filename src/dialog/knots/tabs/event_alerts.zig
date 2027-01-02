//! The Alerts tab's Game Alerts page: a table of what can happen in the game, by category, beside the selected event's settings; main thread only.
const ui = @import("ui");
const notification = @import("../../../notifications/notification.zig");
const style = @import("../style.zig");
const widgets = @import("../widgets.zig");
const names = @import("alerts/names.zig");
const cards = @import("alerts/cards.zig");
const head = @import("alerts/head.zig");
const preview = @import("alerts/preview.zig");
const subject_mod = @import("alerts/subject.zig");
const table = @import("alerts/table.zig");
const triggers = @import("alerts/triggers.zig");
const alert_options = @import("alert_options.zig");
const lang = @import("../../../lang/lang.zig");
const window_mod = @import("../window.zig");

const Rect = ui.component.Rect;
const Subject = subject_mod.Subject;
const Window = window_mod.Window;

const PAGE_NAME = "events";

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
    const shown_event = window.kept.event_alerts.selected;
    try eventTable(window, context, table_width);
    if (window.kept.event_alerts.selected != shown_event) bench.scrollDetailToTop(context);
    try bench.openDetail(context);
    try detail(window, context, window.kept.event_alerts.selected);
    try bench.close(context);
    try options.close(context);
}

fn detail(window: *Window, context: *ui.Frame, event: notification.Kind) !void {
    const subject: Subject = .{ .event = event };
    try head.showEvent(window, context, event);
    try preview.show(window, context, PAGE_NAME, subject, .beside);
    var columns = try window.widgets.openNarrowColumns(context, .str("knots.events.columns"));
    try cards.whatYouSee(window, context, PAGE_NAME, subject);
    try triggers.show(window, context, event);
    try columns.next(context);
    try cards.when(window, context, PAGE_NAME, subject);
    try cards.whatYouHear(window, context, PAGE_NAME, subject);
    try columns.close(context);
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
        if (try table.row(window, context, ui.Key.str("knots.events.row").indexed(@backingInt(kind)), kind, table_width, kind == window.kept.event_alerts.selected)) window.kept.event_alerts.selected = kind;
    }
    try rows.close(context);
    try card.close(context);
}
