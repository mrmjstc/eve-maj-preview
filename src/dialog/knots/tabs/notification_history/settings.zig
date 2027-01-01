//! The settings of each of the Alert History tab's parts, and the switches that show them; main thread only.
const ui = @import("ui");
const config = @import("../../../../config.zig");
const history_look = @import("../../../../panels/history_look.zig");
const session = @import("../../session.zig");
const color_convert = @import("../../color_convert.zig");
const names = @import("../alerts/names.zig");
const panel_settings = @import("../panel_settings.zig");
const parts = @import("parts.zig");
const widgets = @import("../../widgets.zig");
const window_mod = @import("../../window.zig");

const HistoryRef = session.Ref(config.HistoryPanel);
const Part = parts.Part;
const Window = window_mod.Window;

/// `ref_index` keys the switch apart from the same one drawn elsewhere.
pub fn showSwitch(window: *Window, context: *ui.Frame, part: Part, ref_index: usize) !void {
    const history = historyRef(window, ref_index);
    switch (part) {
        .window, .rows => {},
        .category_filters => try window.bind.switchBox(context, history, "show_category_filters"),
        .timestamps => try window.bind.switchBox(context, history, "show_timestamp"),
        .merge_repeats => try window.bind.switchBox(context, history, "merge_enabled"),
    }
}

pub fn show(window: *Window, context: *ui.Frame, part: Part, ref_index: usize) !void {
    const history = historyRef(window, ref_index);
    switch (part) {
        .window => try panel_settings.windowRows(window, context, history, .history),
        .rows => {
            window.widgets.describeRow("Older alerts drop off past this.");
            try window.bind.number(context, history, "max_rows", "Max Rows", .{ .unit = "rows", .singular_unit = "row" });
            try panel_settings.fontRow(window, context, history, "Used for every row's text.");
        },
        .category_filters => try categories(window, context, history),
        .timestamps => try window.widgets.cardNote(context, .str("knots.notification_history.timestamps"), "Shows how long ago each row came in, like \"5m ago\".", null),
        .merge_repeats => {
            const merge = try widgets.openGroup(context, .str("knots.notification_history.merge"), history.get("merge_enabled"));
            window.widgets.describeRow("Repeats this close together share a row with a count; click it to expand.");
            try window.bind.number(context, history, "merge_window_sec", "Merge Window", .{ .unit = "s" });
            try merge.close(context);
        },
    }
}

fn categories(window: *Window, context: *ui.Frame, history: HistoryRef) !void {
    const theme = panel_settings.themeOf(window);
    const filters = try widgets.openGroup(context, .str("knots.notification_history.categories"), history.get("show_category_filters"));
    inline for (history_look.CATEGORY_ORDER) |category| {
        window.widgets.markRow(history_look.categoryGlyph(category), color_convert.fromArgb(history_look.categoryColor(theme, category)));
        try window.bind.toggle(context, history, "show_" ++ @tagName(category), names.ofCategory(category));
    }
    try filters.close(context);
    try window.widgets.cardNote(context, .str("knots.notification_history.categories.note"), "Clicking a chip on the panel switches its category too. With the chips off, every category shows.", null);
}

fn historyRef(window: *Window, ref_index: usize) HistoryRef {
    var history = window.session.profile().child("history_panel");
    history.index = ref_index;
    return history;
}
