//! The configuration window's Map tab: a made-up map over its parts, beside the picked part's settings; main thread only.
const std = @import("std");
const ui = @import("ui");
const config = @import("../../../config.zig");
const look = @import("../../../panels/map/look.zig");
const colors = @import("map/colors.zig");
const panel_settings = @import("panel_settings.zig");
const parts = @import("map/parts.zig");
const preview_bench = @import("preview_bench.zig");
const settings = @import("map/settings.zig");
const window_mod = @import("../window.zig");

const Part = parts.Part;
const Window = window_mod.Window;

/// With less room than this, the palette and the theme have the stage's head to themselves.
const HINT_LEAST_WIDTH: f32 = 600;

pub fn show(window: *Window, context: *ui.Frame) !void {
    const picker = &window.kept.map.picker;
    picker.follow(window, &parts.GROUPS);
    const looks = partLooks(window);
    const has_hint_room = preview_bench.sideWidth(window) >= HINT_LEAST_WIDTH;
    var bench: preview_bench.Bench = try .open(window, context, .str("knots.map.bench"), if (has_hint_room) "Pick a part to edit it." else "");
    try colors.palettePicker(window, context, has_hint_room);
    try panel_settings.themePicker(window, context, .map, has_hint_room);
    try bench.openScene(context);
    // Shallow: only one of its switches changes, as the map hides Ansiblex gates while Eve Stars is off.
    var shown = window.session.profile().target.*;
    if (!window.session.global().get("evestars_enabled")) shown.map_panel.show_ansiblex = false;
    const staged = if (looks.get(picker.selected).is_shown) picker.selected.focus() else null;
    try window.map_preview.show(window, context, &bench, .{ .config = &shown, .staged = staged });
    try bench.closeStage(context, window.session.profile().target.map_panel.show);
    try picker.grid(window, context, &bench, &parts.GROUPS, &looks, partSwitch);
    if (picker.lit) |lit| if (lit.focus()) |focus| window.map_preview.point(focus);
    try picker.inspect(window, context, &bench, &parts.GROUPS, &looks, partSwitch, partSettings);
    try bench.close(context);
    window.map_preview.settle(context);
}

/// Each dot in the colour its part draws in, where it has one.
fn partLooks(window: *const Window) parts.Picker.Looks {
    const profile = window.session.profile().target;
    const has_eve_stars = window.session.global().target.evestars_enabled;
    const shown_colors = panel_settings.themeOf(window).mapColors(&profile.map_panel.colors);
    var looks: parts.Picker.Looks = .initFill(.{});
    looks.getPtr(.background_names).color = shown_colors.system_name_color;
    looks.getPtr(.live_data).* = .{ .is_shown = profile.map_panel.live_stats, .has_switch = true };
    looks.getPtr(.your_characters).color = profile.mapActiveColor();
    looks.getPtr(.selection).color = shown_colors.selection_ring_color;
    looks.getPtr(.gates).color = shown_colors.region_gate_color;
    looks.getPtr(.security).color = shown_colors.security07_color;
    looks.getPtr(.activity).color = shown_colors.high_activity_color;
    looks.getPtr(.sovereignty).color = shown_colors.alliance1_color;
    looks.getPtr(.eve_stars).* = .{ .is_shown = has_eve_stars, .has_switch = true };
    looks.getPtr(.routes).color = shown_colors.route_color;
    looks.getPtr(.jump_range).color = shown_colors.jump_range_color;
    for (std.enums.values(Part)) |part| {
        const layer = part.layer() orelse continue;
        looks.set(part, .{ .is_shown = isDrawn(&profile.map_panel, layer, has_eve_stars), .has_switch = true });
        if (layerColor(&shown_colors, layer)) |color| looks.getPtr(part).color = color;
    }
    return looks;
}

/// Switched on, with what it's fetched by on too.
fn isDrawn(map_settings: *const config.MapPanel, layer: look.Layer, has_eve_stars: bool) bool {
    return look.isLayerShown(map_settings, layer) and switch (layer) {
        .storms, .incursions, .sov_timers, .wormholes => map_settings.live_stats,
        .ansiblex => has_eve_stars,
        .kills, .intel, .region_dividers => true,
    };
}

/// Null for one too faint to make a dot of.
fn layerColor(shown_colors: *const config.MapColors, layer: look.Layer) ?u32 {
    return switch (layer) {
        .storms => look.stormColor(shown_colors, .electric),
        .incursions => shown_colors.incursion_color,
        .sov_timers => shown_colors.sov_timer_color,
        .wormholes => shown_colors.wormhole_color,
        .ansiblex => shown_colors.ansiblex_color,
        .kills => shown_colors.kill_color,
        .intel => shown_colors.intel_color,
        .region_dividers => null,
    };
}

fn partSwitch(window: *Window, context: *ui.Frame, part: Part, place: preview_bench.SwitchPlace) !void {
    try settings.showSwitch(window, context, part, place.refIndex());
}

fn partSettings(window: *Window, context: *ui.Frame, part: Part) !void {
    try settings.show(window, context, part, parts.Picker.refIndex(part));
}
