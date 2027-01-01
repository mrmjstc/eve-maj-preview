//! The settings of each of the Intel tab's parts, and the switches that show them; main thread only.
const ui = @import("ui");
const config = @import("../../../../config.zig");
const session = @import("../../session.zig");
const style = @import("../../style.zig");
const widgets = @import("../../widgets.zig");
const chatlog = @import("../chatlog.zig");
const panel_settings = @import("../panel_settings.zig");
const parts = @import("parts.zig");
const lang = @import("../../../../lang/lang.zig");
const window_mod = @import("../../window.zig");

const Text = ui.component.Text;
const MapRef = session.Ref(config.MapPanel);
const PanelRef = session.Ref(config.IntelPanel);
const Part = parts.Part;
const Window = window_mod.Window;

/// Added to the map's Refs' indices, past those of the Map tab's own switch for intel, as the search draws both in one frame.
const MAP_INDEX_OFFSET = 100;

/// `ref_index` keys the switch apart from the same one drawn elsewhere.
pub fn showSwitch(window: *Window, context: *ui.Frame, part: Part, ref_index: usize) !void {
    const map = mapRef(window, ref_index);
    switch (part) {
        .reports, .pilots_and_peek, .channels => {},
        .marked_systems => try window.bind.toggle(context, map, "show_intel", ""),
        .cleared_systems => {
            const group = try widgets.openInlineGroup(context, ui.Key.str("knots.intel.clear_switch").indexed(ref_index), map.get("show_intel"));
            var intel = window.session.profile().child("intel");
            intel.index = ref_index;
            try window.bind.toggle(context, intel, "show_clear", "");
            try group.close(context);
        },
        .window => try window.bind.toggle(context, panelRef(window, ref_index), "show", ""),
    }
}

pub fn show(window: *Window, context: *ui.Frame, part: Part, ref_index: usize) !void {
    try notice(window, context, part);
    const panel = panelRef(window, ref_index);
    var colors = mapRef(window, ref_index).child("colors");
    colors.index = MAP_INDEX_OFFSET + ref_index;
    switch (part) {
        .marked_systems => {
            window.widgets.describeRow("New intel is a large circle, which shrinks over this time and then goes.");
            try window.bind.number(context, window.session.profile().child("intel"), "shrink_sec", "Keep Intel For", .{ .unit = "s" });
            window.intel_preview.lightRow(window, .{ .layer = .intel });
            try window.intel_preview.colorRow(window, context, colors, "intel_color", "Color", "The circle on a system named in an intel channel.");
        },
        .cleared_systems => try window.intel_preview.colorRow(window, context, colors, "clear_intel_color", "Color", "The same circle, once someone calls the system clear or clr."),
        .window => try panelWindow(window, context, panel),
        .reports => try reports(window, context, panel),
        .pilots_and_peek => {
            window.widgets.describeRow("Asks CCP which names in a report are pilots, so its right-click menu can open them on zKillboard. Leaves out your own characters.");
            try window.bind.toggle(context, panel, "look_up_pilots", "Look Up Pilots");
            window.widgets.describeRow("Rest the mouse on a report to see its region on the map until you move off it.");
            try window.bind.toggle(context, panel, "peek_on_hover", "Peek on Hover");
        },
        .channels => try channels(window, context),
    }
}

/// What keeps the part from doing anything, with a button that leads there.
fn notice(window: *Window, context: *ui.Frame, part: Part) !void {
    const profile = window.session.profile().target;
    const key = ui.Key.str("knots.intel.notice").indexed(@backingInt(part));
    if (!window.session.global().target.chatlog.enabled) {
        return window.widgets.noticeWithButton(context, key, "Intel comes from EVE's chat logs, so it needs Log Monitoring.", "Go to Log Monitoring", chatlog.PLACE);
    }
    if (!hasIntelRule(profile)) {
        return window.widgets.noticeWithButton(context, key, "Intel needs a chat event of the Intel type, which names your intel channels.", "Go to Chat Events", .{ .page = .chat_alerts });
    }
    const needs_map = switch (part) {
        .marked_systems, .cleared_systems => true,
        .window, .reports, .pilots_and_peek => profile.intel_panel.attached,
        .channels => false,
    };
    if (needs_map and !profile.map_panel.show) {
        return window.widgets.noticeWithButton(context, key, "Needs the Map, which is off.", "Go to Map", .{ .page = .map });
    }
    const needs_panel = part == .reports or part == .pilots_and_peek;
    if (needs_panel and !profile.intel_panel.show) {
        try window.widgets.noticeWithButton(context, key, "Needs the Intel Panel, which is off.", "Go to Window", parts.placeOf(.window));
    }
}

fn hasIntelRule(profile: *const config.Config) bool {
    for (profile.chat_alerts.items) |*rule| {
        if (rule.enabled and rule.kind == .intel) return true;
    }
    return false;
}

fn panelWindow(window: *Window, context: *ui.Frame, panel: PanelRef) !void {
    const is_attached = panel.get("attached");
    window.widgets.describeRow(if (is_attached) "A card over the map, below its search, with as many reports as fit." else "A panel you place yourself, set up below.");
    const row = try window.widgets.openWrappingBinding(context, .str("knots.intel.place"), "Shows");
    const picked = try window.widgets.segmented(context, .str("knots.intel.place.ways"), &.{ "Inside the Map", "In Its Own Window" }, if (is_attached) 0 else 1);
    if (picked) |index| panel.set("attached", index == 0);
    try row.close(context);
    const own_window = try window.widgets.openGroup(context, .str("knots.intel.own_window"), !is_attached);
    try panel_settings.windowRows(window, context, panel, .intel);
    try own_window.close(context);
}

fn reports(window: *Window, context: *ui.Frame, panel: PanelRef) !void {
    window.widgets.describeRow("A heading for each distance from your nearest character, nearest first.");
    try window.bind.toggle(context, panel, "group_by_jumps", "Group by Jumps");
    window.widgets.describeRow("As on thumbnails: System Colors first, then unique colors.");
    try window.bind.toggle(context, panel, "color_system_names", "Color System Names");
    window.widgets.describeRow("How long ago each report came in.");
    try window.bind.toggle(context, panel, "show_timestamp", "Show Timestamps");
    window.widgets.describeRow("Repeats share a row, with a count.");
    try window.bind.toggle(context, panel, "merge_enabled", "Merge Repeats");
    const merge = try window.widgets.openGroup(context, .str("knots.intel.merge"), panel.get("merge_enabled"));
    window.widgets.describeRow("How close together they have to be.");
    try window.bind.number(context, panel, "merge_window_sec", "Merge Window", .{ .unit = "s" });
    try merge.close(context);
    const is_attached = panel.get("attached");
    const font = try window.widgets.openGroup(context, .str("knots.intel.font"), !is_attached);
    try panel_settings.fontRow(window, context, panel, if (is_attached) "Only for its own window. Inside the map, reports use the map's font." else "Used for every row's text.");
    try font.close(context);
}

/// A row for each rule that reads intel, which the Chat Events tab edits.
fn channels(window: *Window, context: *ui.Frame) !void {
    for (window.session.profile().target.chat_alerts.items, 0..) |*rule, index| {
        if (rule.kind != .intel) continue;
        if (rule.channels.len > 0) window.widgets.describeRowAs(rule.channels);
        const key = ui.Key.str("knots.intel.rule").indexed(index);
        const row = try window.widgets.openNamedBinding(context, key, if (rule.name.len > 0) rule.name else lang.text("New Chat Alert"));
        try context.e(Text{ .selectable = false, .key = key.indexed(2), .content = if (rule.enabled) try reachText(context, rule.max_jumps) else lang.text("Off"), .style = &style.hint_plain });
        try row.close(context);
    }
    try window.widgets.cardNote(context, .str("knots.intel.channels.note"), "Reports are read from the channels these alerts name, however far away their system is.", .{ .label = "Chat Events", .place = .{ .page = .chat_alerts } });
}

/// How near a report has to be for its rule to alert too.
fn reachText(context: *ui.Frame, max_jumps: u8) ![]const u8 {
    return switch (max_jumps) {
        0 => lang.text("Alerts in the same system"),
        1 => lang.text("Alerts within 1 jump"),
        else => lang.format(context.arena(), "Alerts within {n} jumps", .{ .n = max_jumps }),
    };
}

fn mapRef(window: *Window, ref_index: usize) MapRef {
    var map = window.session.profile().child("map_panel");
    map.index = MAP_INDEX_OFFSET + ref_index;
    return map;
}

fn panelRef(window: *Window, ref_index: usize) PanelRef {
    var panel = window.session.profile().child("intel_panel");
    panel.index = ref_index;
    return panel;
}
