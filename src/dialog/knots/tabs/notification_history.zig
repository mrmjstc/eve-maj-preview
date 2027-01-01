//! The configuration window's Alert History tab: a preview of the panel of recent alerts over its parts, beside the picked part's settings; main thread only.
const ui = @import("ui");
const history_look = @import("../../../panels/history_look.zig");
const panel_settings = @import("panel_settings.zig");
const parts = @import("notification_history/parts.zig");
const preview_bench = @import("preview_bench.zig");
const scene = @import("notification_history/scene.zig");
const settings = @import("notification_history/settings.zig");
const window_mod = @import("../window.zig");

const Part = parts.Part;
const Window = window_mod.Window;

pub fn show(window: *Window, context: *ui.Frame) !void {
    const profile = window.session.profile().target;
    const are_alerts_on = profile.notifications.enabled;
    if (!are_alerts_on) try window.widgets.noticeWithButton(context, .str("knots.notification_history.alerts_off"), "Alerts are switched off, so none show here.", "Go to Alerts", .{ .page = .event_alerts });
    const picker = &window.kept.notification_history.picker;
    picker.follow(window, &parts.GROUPS);
    var bench: preview_bench.Bench = try .open(window, context, .str("knots.notification_history.bench"), "Click any part to edit it, or a chip to hide its category.");
    try panel_settings.themePicker(window, context, .history, true);
    try bench.openScene(context);
    try scene.show(window, context, &bench);
    try bench.closeStage(context, are_alerts_on and profile.history_panel.show);
    const looks = partLooks(window);
    try picker.grid(window, context, &bench, &parts.GROUPS, &looks, partSwitch);
    try picker.inspect(window, context, &bench, &parts.GROUPS, &looks, partSwitch, partSettings);
    try bench.close(context);
}

fn partLooks(window: *const Window) parts.Picker.Looks {
    const history_settings = &window.session.profile().target.history_panel;
    return .init(.{
        .window = .{},
        .rows = .{},
        // The chips have a colour each, so the first stands in for them.
        .category_filters = .{ .is_shown = history_settings.show_category_filters, .has_switch = true, .color = history_look.categoryColor(panel_settings.themeOf(window), history_look.CATEGORY_ORDER[0]) },
        .timestamps = .{ .is_shown = history_settings.show_timestamp, .has_switch = true },
        .merge_repeats = .{ .is_shown = history_settings.merge_enabled, .has_switch = true },
    });
}

fn partSwitch(window: *Window, context: *ui.Frame, part: Part, place: preview_bench.SwitchPlace) !void {
    try settings.showSwitch(window, context, part, place.refIndex());
}

fn partSettings(window: *Window, context: *ui.Frame, part: Part) !void {
    try settings.show(window, context, part, parts.Picker.refIndex(part));
}
