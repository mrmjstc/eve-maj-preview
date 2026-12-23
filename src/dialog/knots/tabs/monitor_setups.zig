//! The Placement tab's Monitor Setups section: whether places follow the monitors, the setup in use, and the others seen so far; main thread only.
const std = @import("std");
const ui = @import("ui");
const monitor_id = @import("../../../platform/monitor_id.zig");
const config = @import("../../../config.zig");
const monitor_setups = @import("../../../config/monitor_setups.zig");
const setup_switch = @import("../../../config/setup_switch.zig");
const game_monitors = @import("../../../layout/game_monitors.zig");
const session = @import("../session.zig");
const style = @import("../style.zig");
const widgets = @import("../widgets.zig");
const lang = @import("../../../lang/lang.zig");
const window_mod = @import("../window.zig");

const Text = ui.component.Text;
const Button = ui.component.Button;
const SelectInput = ui.component.SelectInput;
const GlobalRef = session.Ref(config.Global);
const Window = window_mod.Window;

const ROW_KEY: ui.Key = .str("knots.setups.row");
const UNNAMED = "Unnamed Setup";
/// Those EVE's UI Scaling offers.
const UI_SCALE_PERCENTS = [_]u16{ 90, 100, 110, 125, 150, 175, 200 };

pub const State = struct {
    /// The setup Copy takes places from; the first offered while it's null or not offered.
    source: ?config.SetupId = null,
};

pub fn show(window: *Window, context: *ui.Frame) !void {
    const settings = window.session.global();
    const section = try window.widgets.openSection(context, "Monitor Setups", "Each set of monitors keeps its own places, which come back by themselves when you connect it.", &style.section);
    try window.bind.toggle(context, settings, "remember_places_per_setup", "Remember Places per Monitor Setup");
    try window.widgets.hintText(context, .src(@src()), "Puts thumbnails and panels back where they were on the monitors now connected, and client windows too if their position is restored on login. Applies to every profile.");
    const group = try window.widgets.openGroup(context, .src(@src()), settings.get("remember_places_per_setup"));
    // The draft doesn't know which one is in use.
    const in_use: ?config.SetupId = if (window.session.appContext().global_settings.currentSetup()) |setup| setup.setup else null;
    try setupInUse(window, context, settings, in_use);
    if (monitor_id.LISTS_IN_EVE_ORDER) try gameWindow(window, context, settings, in_use);
    if (in_use != null) try copyPlaces(window, context, settings, in_use);
    try otherSetups(window, context, settings, in_use);
    try group.close(context);
    try section.close(context);
}

fn setupInUse(window: *Window, context: *ui.Frame, settings: GlobalRef, in_use: ?config.SetupId) !void {
    const row = try window.widgets.openWrappingBinding(context, .src(@src()), "Setup in Use");
    const index = for (settings.target.monitor_setups.items, 0..) |known, index| {
        if (isSame(in_use, known.setup)) break index;
    } else {
        try context.e(Text{ .selectable = false, .key = .src(@src()), .content = lang.text("Known once you save"), .style = &style.muted_text });
        return row.close(context);
    };
    try monitorList(context, index, settings);
    try nameBox(window, context, settings, index);
    try row.close(context);
    try window.widgets.hintText(context, .src(@src()), "Recognized by its monitors. Give it any name, e.g. Desk.");
}

/// Offers the monitors connected now, and the chosen one even while it isn't.
fn gameWindow(window: *Window, context: *ui.Frame, settings: GlobalRef, in_use: ?config.SetupId) !void {
    const index = monitor_setups.indexOf(settings.target.monitor_setups.items, in_use orelse return) orelse return;
    const setup = settings.item("monitor_setups", index);
    const arena = context.arena();

    const chosen: []const u8 = setup.get("game_monitor");
    var monitors: std.ArrayList([]const u8) = .empty;
    try monitors.append(arena, "");
    var chosen_index: usize = 0;
    for (try game_monitors.connected(arena)) |monitor| {
        if (std.mem.eql(u8, monitor.label, chosen)) chosen_index = monitors.items.len;
        try monitors.append(arena, monitor.label);
    }
    if (chosen.len > 0 and chosen_index == 0) {
        chosen_index = monitors.items.len;
        try monitors.append(arena, chosen);
    }
    const monitor_names = try arena.dupe([]const u8, monitors.items);
    monitor_names[0] = lang.text("Leave to EVE");
    const monitor_row = try window.widgets.openWrappingBinding(context, .src(@src()), "Start EVE On");
    if (try dropdown(window, context, .str("knots.setups.game_monitor"), monitor_names, chosen_index)) |picked| setup.set("game_monitor", monitors.items[picked]);
    try monitor_row.close(context);
    try window.widgets.hintText(context, .src(@src()), "Clients you start with these monitors connected fill this one. Applies to every EVE settings profile, once a client is started again.");
    if (chosen.len == 0) return;

    const percent: u16 = setup.get("game_ui_scale_percent");
    var percents: std.ArrayList(u16) = .empty;
    try percents.append(arena, 0);
    try percents.appendSlice(arena, &UI_SCALE_PERCENTS);
    if (std.mem.findScalar(u16, percents.items, percent) == null) try percents.append(arena, percent);
    const scale_names = try arena.alloc([]const u8, percents.items.len);
    for (percents.items, scale_names) |value, *name| name.* = if (value == 0) lang.text("Leave to EVE") else try arena.print("{d}%", .{value});
    const scale_row = try window.widgets.openBinding(context, .src(@src()), "EVE UI Scaling");
    if (try dropdown(window, context, .str("knots.setups.game_scale"), scale_names, std.mem.findScalar(u16, percents.items, percent).?)) |picked| setup.set("game_ui_scale_percent", percents.items[picked]);
    try scale_row.close(context);
}

/// Returns the index of another name just picked.
fn dropdown(window: *Window, context: *ui.Frame, key: ui.Key, names: []const []const u8, selected: usize) !?usize {
    // While closed it follows the setting, which another setup, Discard or a change of monitors can replace.
    if (context.ui().state.get(.select_input, key.hash())) |state| {
        if (!state.open) state.selected = @intCast(selected);
    }
    const values = try context.arena().alloc(u32, names.len);
    for (values, 0..) |*value, index| value.* = @intCast(index);
    const response = try context.interact(SelectInput(u32){
        .key = key,
        .labels = names,
        .values = values,
        .initial_selected = @intCast(selected),
        .style = try widgets.fittedSelect(context, names),
        .parts = .{ .popup = &style.select_popup },
    });
    try window.widgets.nameSelect(context, key, names[selected]);
    const picked = response.selected orelse return null;
    return if (picked.value == selected) null else picked.value;
}

/// Offers only the setups this profile has places for.
fn copyPlaces(window: *Window, context: *ui.Frame, settings: GlobalRef, in_use: ?config.SetupId) !void {
    const arena = context.arena();
    var names: std.ArrayList([]const u8) = .empty;
    var values: std.ArrayList(u64) = .empty;
    for (settings.target.monitor_setups.items) |known| {
        if (isSame(in_use, known.setup) or !setup_switch.hasPlaces(window.session.profile().target, known.setup)) continue;
        try names.append(arena, if (known.name.len > 0) known.name else lang.text(UNNAMED));
        try values.append(arena, known.setup.value);
    }
    const row = try window.widgets.openBinding(context, .src(@src()), "Copy Places From");
    if (values.items.len == 0) {
        try context.e(Text{ .selectable = false, .key = .src(@src()), .content = lang.text("No places kept for another setup"), .style = &style.muted_text });
        return row.close(context);
    }
    const selected = if (window.monitor_setups.source) |source| std.mem.findScalar(u64, values.items, source.value) orelse 0 else 0;
    // The dropdown keeps its choice by index, so another set of choices is another dropdown.
    const key = ui.Key.str("knots.setups.source").indexed(@truncate(std.hash.Wyhash.hash(0, std.mem.sliceAsBytes(values.items))));
    const response = try context.interact(SelectInput(u64){
        .key = key,
        .labels = names.items,
        .values = values.items,
        .initial_selected = @intCast(selected),
        .style = try widgets.fittedSelect(context, names.items),
        .parts = .{ .popup = &style.select_popup },
    });
    try window.widgets.nameSelect(context, key, names.items[selected]);
    if (response.selected) |picked| window.monitor_setups.source = .{ .value = picked.value };
    if ((try context.interact(Button{ .key = .src(@src()), .label = lang.text("Copy"), .style = &style.paired_button })).clicked) {
        window.session.copyPlacesFrom(.{ .value = values.items[selected] });
        window.status.show(.success, "Places copied", .{});
    }
    try row.close(context);
    try window.widgets.hintText(context, .src(@src()), "Replaces this profile's places on the setup in use with the ones it keeps for that setup.");
}

fn otherSetups(window: *Window, context: *ui.Frame, settings: GlobalRef, in_use: ?config.SetupId) !void {
    for (settings.target.monitor_setups.items, 0..) |known, index| {
        if (isSame(in_use, known.setup)) continue;
        const key = ROW_KEY.indexed(index);
        const row = try window.widgets.openWrappingBinding(context, key, "Other Setup");
        try monitorList(context, index, settings);
        try nameBox(window, context, settings, index);
        const is_removed = try window.widgets.removeButton(context, key.indexed(1).indexed(1));
        try row.close(context);
        try window.widgets.hintText(context, key.indexed(1).indexed(2), "Used again once its monitors are connected. Removing it drops the places every profile keeps for it, and the EVE window layouts copy rules keep.");
        if (!is_removed) continue;
        settings.remove("monitor_setups", index);
        // The rest move up, and draw on the next frame.
        return;
    }
}

fn nameBox(window: *Window, context: *ui.Frame, settings: GlobalRef, index: usize) !void {
    try window.bind.styledTextBox(context, settings.item("monitor_setups", index), "name", UNNAMED, &style.text_input);
}

fn monitorList(context: *ui.Frame, index: usize, settings: GlobalRef) !void {
    const content = try monitor_setups.summary(context.arena(), settings.target.monitor_setups.items[index].monitors.items);
    try context.e(Text{ .selectable = false, .key = ROW_KEY.indexed(index).indexed(1).indexed(3), .content = content, .style = &style.muted_text });
}

fn isSame(in_use: ?config.SetupId, setup: config.SetupId) bool {
    return if (in_use) |id| id.eql(setup) else false;
}
