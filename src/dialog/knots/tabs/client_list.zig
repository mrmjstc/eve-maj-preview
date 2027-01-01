//! The configuration window's Client List tab: the panel's preview over its parts, beside the picked part's settings; main thread only.
const std = @import("std");
const ui = @import("ui");
const list_look = @import("../../../panels/list_look.zig");
const palette = @import("../../../palette.zig");
const style = @import("../style.zig");
const panel_settings = @import("panel_settings.zig");
const preview_bench = @import("preview_bench.zig");
const parts = @import("client_list/parts.zig");
const scene = @import("client_list/scene.zig");
const settings = @import("client_list/settings.zig");
const window_mod = @import("../window.zig");

const Part = parts.Part;
const Window = window_mod.Window;

pub fn show(window: *Window, context: *ui.Frame) !void {
    const groups = parts.offered(window.session.global().target);
    const picker = &window.kept.client_list.picker;
    picker.follow(window, groups);
    var bench: preview_bench.Bench = try .open(window, context, .str("knots.client_list.bench"), "Click any part of the list to edit it.");
    try panel_settings.themePicker(window, context, .list, true);
    try bench.openScene(context);
    try scene.show(window, context, &bench);
    try bench.closeStage(context, window.session.profile().target.display.view_mode.showsClientList());
    const looks = partLooks(window);
    try picker.grid(window, context, &bench, groups, &looks, partSwitch);
    try picker.inspect(window, context, &bench, groups, &looks, partSwitch, partSettings);
    try bench.close(context);
}

/// Each dot in the colour its part draws in, where it has one.
fn partLooks(window: *const Window) parts.Picker.Looks {
    const profile = window.session.profile().target;
    const list_settings = &profile.list_view;
    const theme = panel_settings.themeOf(window);
    var looks: parts.Picker.Looks = .initFill(.{});
    // A unique colour varies per client, so a sample stands in for it.
    looks.getPtr(.active_client).color = if (list_settings.use_unique_active_colors) style.UNIQUE_SAMPLE else profile.listActiveColor();
    looks.getPtr(.character_names).color = if (list_settings.use_unique_character_name_colors) style.UNIQUE_SAMPLE else theme.colors.text;
    const system_color = if (list_settings.use_unique_system_colors) style.UNIQUE_SAMPLE else list_look.systemColor(theme, list_settings.system_name_color);
    looks.set(.system_names, .{ .is_shown = list_settings.show_system_name, .has_switch = true, .color = system_color });
    looks.set(.alerts, .{ .is_shown = list_settings.show_notifications, .has_switch = true, .color = palette.ERROR });
    for (std.enums.values(list_look.Stat)) |stat| {
        looks.set(.ofStat(stat), .{ .is_shown = list_look.showsStat(list_settings, stat), .has_switch = true, .color = list_look.statColor(list_settings, stat) });
    }
    looks.set(.totals, .{ .is_shown = list_settings.show_totals, .has_switch = true });
    return looks;
}

fn partSwitch(window: *Window, context: *ui.Frame, part: Part, place: preview_bench.SwitchPlace) !void {
    try settings.showSwitch(window, context, part, place.refIndex());
}

fn partSettings(window: *Window, context: *ui.Frame, part: Part) !void {
    try settings.show(window, context, part, parts.Picker.refIndex(part));
}
