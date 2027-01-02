//! The configuration window's Alert History tab: a preview of the panel of recent alerts and its settings; main thread only.
const ui = @import("ui");
const config = @import("../../../config.zig");
const history_look = @import("../../../panels/history_look.zig");
const session = @import("../session.zig");
const style = @import("../style.zig");
const widgets = @import("../widgets.zig");
const color_convert = @import("../color_convert.zig");
const names = @import("alerts/names.zig");
const panel_settings = @import("panel_settings.zig");
const preview_card = @import("preview_card.zig");
const scene = @import("notification_history/scene.zig");
const window_mod = @import("../window.zig");

const Rect = ui.component.Rect;
const HistoryRef = session.Ref(config.HistoryPanel);
const Window = window_mod.Window;

const CATEGORY_LINE_KEY: ui.Key = .str("knots.notification_history.category_line");

pub fn show(window: *Window, context: *ui.Frame) !void {
    const profile = window.session.profile();
    const history = profile.child("history_panel");
    const are_alerts_on = profile.target.notifications.enabled;
    if (!are_alerts_on) try preview_card.noticeWithButton(window, context, .str("knots.notification_history.alerts_off"), "Alerts are switched off.", "Go to Alerts", .{ .page = .event_alerts });
    var columns = try window.widgets.openColumns(context, .src(@src()));
    const preview: preview_card.PreviewCard = try .open(window, context, .{ .key_name = "history", .has_theme = true });
    try scene.show(window, context, &preview.scene);
    try preview.close(context, are_alerts_on and history.get("show"));
    try shownRows(window, context, history);
    try columns.next(context);
    const panel_window = try window.widgets.openNamedCard(context, "Window:history", "Window", .{});
    try panel_settings.windowRows(window, context, history, .history);
    try panel_window.close(context);
    try rowLook(window, context, history);
    try columns.close(context);
}

fn shownRows(window: *Window, context: *ui.Frame, history: HistoryRef) !void {
    const card = try window.widgets.openCard(context, "What It Shows", .{});
    window.widgets.describeRow("The panel's chips switch these too.");
    try window.bind.toggle(context, history, "show_category_filters", "Category Filters");
    const filters = try widgets.openGroup(context, .str("knots.notification_history.categories"), history.get("show_category_filters"));
    try categories(window, context, history);
    try filters.close(context);
    window.widgets.describeRow("How long ago each row came in, like \"5m ago\".");
    try window.bind.toggle(context, history, "show_timestamp", "Timestamps");
    window.widgets.describeRow("Keeps a busy fight from filling the panel.");
    try window.bind.toggle(context, history, "merge_enabled", "Merge Repeats");
    const merge = try widgets.openGroup(context, .str("knots.notification_history.merge"), history.get("merge_enabled"));
    window.widgets.describeRow("Repeats in this time share a row. Click it to expand.");
    try window.bind.number(context, history, "merge_window_sec", "Merge Window", .{ .unit = "s" });
    try merge.close(context);
    try card.close(context);
}

/// Two to a line, each with its chip's dot.
fn categories(window: *Window, context: *ui.Frame, history: HistoryRef) !void {
    const theme = panel_settings.themeOf(window);
    comptime var first = 0;
    inline while (first < history_look.CATEGORY_COUNT) : (first += 2) {
        const line = Rect{ .key = CATEGORY_LINE_KEY.indexed(first), .style = &style.switch_cells };
        _ = try line.open(context);
        inline for (history_look.CATEGORY_ORDER[first..][0..2]) |category| {
            try window.bind.switchCell(context, history, "show_" ++ @tagName(category), names.ofCategory(category), color_convert.fromArgb(history_look.categoryColor(theme, category)));
        }
        try line.close(context);
    }
}

fn rowLook(window: *Window, context: *ui.Frame, history: HistoryRef) !void {
    const card = try window.widgets.openNamedCard(context, "Rows:history", "Rows", .{});
    window.widgets.describeRow("Older alerts drop off past this.");
    try window.bind.number(context, history, "max_rows", "Max Rows", .{ .unit = "rows", .singular_unit = "row" });
    try panel_settings.fontRow(window, context, history, "Used for every row's text.");
    try card.close(context);
}
