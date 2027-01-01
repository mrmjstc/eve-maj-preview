//! The configuration window's Intel tab: a made-up map and the Intel Panel over their parts, beside the picked part's settings; main thread only.
const ui = @import("ui");
const panel_settings = @import("panel_settings.zig");
const parts = @import("intel/parts.zig");
const preview_bench = @import("preview_bench.zig");
const scene = @import("intel/scene.zig");
const settings = @import("intel/settings.zig");
const widgets = @import("../widgets.zig");
const window_mod = @import("../window.zig");

const Part = parts.Part;
const Window = window_mod.Window;

/// Where the Intel Panel is switched on.
pub const PANEL_PLACE: widgets.Place = parts.placeOf(.window);

pub fn show(window: *Window, context: *ui.Frame) !void {
    const picker = &window.kept.intel.picker;
    picker.follow(window, &parts.GROUPS);
    const looks = partLooks(window);
    var bench: preview_bench.Bench = try .open(window, context, .str("knots.intel.bench"), "Pick a part to edit it.");
    try panel_settings.themePicker(window, context, .intel, true);
    try bench.openScene(context);
    try scene.show(window, context, &bench);
    try bench.closeStage(context, canShow(window));
    try picker.grid(window, context, &bench, &parts.GROUPS, &looks, partSwitch);
    if (picker.lit) |lit| switch (lit) {
        .marked_systems => window.intel_preview.point(.{ .color = .intel_color }),
        .cleared_systems => window.intel_preview.point(.{ .color = .clear_intel_color }),
        .window, .reports, .pilots_and_peek, .channels => {},
    };
    try picker.inspect(window, context, &bench, &parts.GROUPS, &looks, partSwitch, partSettings);
    try bench.close(context);
    window.intel_preview.settle(context);
}

/// Whether intel is read, and has the map or the panel's own window to show in.
fn canShow(window: *const Window) bool {
    const profile = window.session.profile().target;
    const has_own_window = profile.intel_panel.show and !profile.intel_panel.attached;
    return window.session.global().target.chatlog.enabled and (profile.map_panel.show or has_own_window);
}

/// Each dot in the colour its part draws in, where it has one.
fn partLooks(window: *const Window) parts.Picker.Looks {
    const profile = window.session.profile().target;
    const colors = panel_settings.themeOf(window).mapColors(&profile.map_panel.colors);
    const has_marks = profile.map_panel.show_intel;
    const has_panel = profile.intel_panel.show;
    return .init(.{
        .marked_systems = .{ .is_shown = has_marks, .has_switch = true, .color = colors.intel_color },
        .cleared_systems = .{ .is_shown = has_marks and profile.intel.show_clear, .has_switch = true, .color = colors.clear_intel_color },
        .window = .{ .is_shown = has_panel, .has_switch = true },
        .reports = .{ .is_shown = has_panel },
        .pilots_and_peek = .{ .is_shown = has_panel },
        .channels = .{},
    });
}

fn partSwitch(window: *Window, context: *ui.Frame, part: Part, place: preview_bench.SwitchPlace) !void {
    try settings.showSwitch(window, context, part, place.refIndex());
}

fn partSettings(window: *Window, context: *ui.Frame, part: Part) !void {
    try settings.show(window, context, part, parts.Picker.refIndex(part));
}
