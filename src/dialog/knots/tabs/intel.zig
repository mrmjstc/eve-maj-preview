//! The configuration window's Intel tab: how intel shows on the map, and the Intel Panel inside it or in a window of its own; main thread only.
const ui = @import("ui");
const config = @import("../../../config.zig");
const session = @import("../session.zig");
const style = @import("../style.zig");
const widgets = @import("../widgets.zig");
const chatlog = @import("chatlog.zig");
const panel_settings = @import("panel_settings.zig");
const window_mod = @import("../window.zig");

const IntelRef = session.Ref(config.IntelPanel);
const Window = window_mod.Window;

const PANEL_TITLE = "Intel Panel";
pub const PANEL_PLACE: widgets.Place = .{ .tab = .intel, .section = widgets.sectionKey(PANEL_TITLE) };

pub fn show(window: *Window, context: *ui.Frame) !void {
    const profile = window.session.profile();
    const ref = profile.child("intel_panel");
    const is_map_shown = profile.target.map_panel.show;
    if (!window.session.global().target.chatlog.enabled) {
        try window.widgets.noticeWithButton(context, .src(@src()), "Intel comes from EVE's chat logs, so it needs Log Monitoring.", "Go to Log Monitoring", chatlog.PLACE);
    } else if (!hasIntelRule(profile.target)) {
        try window.widgets.noticeWithButton(context, .src(@src()), "Intel needs a chat event of the Intel type, which names your intel channels.", "Go to Chat Events", .{ .tab = .chat_alerts });
    }
    const has_own_window = ref.get("show") and !ref.get("attached");
    if (!is_map_shown and !has_own_window) {
        try window.widgets.noticeWithButton(context, .src(@src()), "The map is off, so intel has nowhere to show.", "Go to Map Options", .{ .tab = .map_panel });
    }
    try onTheMap(window, context, is_map_shown);
    try intelPanel(window, context, ref);
    try layout(window, context, ref);
}

fn hasIntelRule(profile: *const config.Config) bool {
    for (profile.chat_alerts.items) |*rule| {
        if (rule.enabled and rule.kind == .intel) return true;
    }
    return false;
}

fn onTheMap(window: *Window, context: *ui.Frame, is_map_shown: bool) !void {
    const section = try window.widgets.openSection(context, "On the Map", "How the map marks the systems named in your intel channels.", &style.section);
    const options = try window.widgets.openGroup(context, .src(@src()), is_map_shown);
    const map = window.session.profile().child("map_panel");
    try window.bind.toggle(context, map, "show_intel", "Mark Systems With Intel");
    try window.widgets.hintText(context, .src(@src()), "Highlights systems named in intel channels. Needs log monitoring and an intel rule.");
    const marks = try window.widgets.openGroup(context, .src(@src()), map.get("show_intel"));
    const intel = window.session.profile().child("intel");
    try window.bind.number(context, intel, "shrink_sec", "Keep Intel For", .{ .unit = "s" });
    try window.widgets.hintText(context, .src(@src()), "New intel shows as a large circle, which shrinks over this time and then leaves the map.");
    try window.bind.toggle(context, intel, "show_clear", "Mark Cleared Systems");
    try window.widgets.hintText(context, .src(@src()), "Gives a system's intel circle the Cleared Systems color when someone calls it clear or clr.");
    try marks.close(context);
    try options.close(context);
    try section.close(context);
}

fn intelPanel(window: *Window, context: *ui.Frame, ref: IntelRef) !void {
    const section = try window.widgets.openSection(context, PANEL_TITLE, "Lists every report from your intel channels, beside the map or on its own.", &style.section);
    try window.bind.toggle(context, ref, "show", "Enable Intel Panel");
    try window.widgets.hintText(context, .src(@src()), "Lists reports at any distance.");
    const options = try window.widgets.openGroup(context, .src(@src()), ref.get("show"));
    try window.bind.toggle(context, ref, "group_by_jumps", "Group by Jumps");
    try window.widgets.hintText(context, .src(@src()), "Lists reports under a heading for each distance from your nearest character, nearest first.");
    try window.bind.toggle(context, ref, "color_system_names", "Color System Names");
    try window.widgets.hintText(context, .src(@src()), "Shows each system in the same color as its name on thumbnails: System Colors first, then unique colors if those are on.");
    try window.bind.toggle(context, ref, "look_up_pilots", "Look Up Pilots");
    try window.widgets.hintText(context, .src(@src()), "Asks CCP which names linked in reports are pilots, so a report's right-click menu can open them on zKillboard. Leaves out the characters you have running.");
    try window.bind.toggle(context, ref, "peek_on_hover", "Peek on Hover");
    try window.widgets.hintText(context, .src(@src()), "Rest the mouse on a report to see its region on the map until you move off it. A system already on the map is only highlighted.");
    try window.bind.toggle(context, ref, "show_timestamp", "Show Timestamps");
    try window.widgets.hintText(context, .src(@src()), "Shows how long ago each row came in, like \"5m ago\".");
    try window.bind.toggle(context, ref, "merge_enabled", "Merge Repeats");
    const merge = try window.widgets.openGroup(context, .src(@src()), ref.get("merge_enabled"));
    try window.bind.number(context, ref, "merge_window_sec", "Merge Window", .{ .unit = "s" });
    try window.widgets.hintText(context, .src(@src()), "Repeats this close together share a row with a count.");
    try merge.close(context);
    try options.close(context);
    try section.close(context);
}

fn layout(window: *Window, context: *ui.Frame, ref: IntelRef) !void {
    const section = try window.widgets.openNamedSection(context, "Layout:intel", "Layout", "Layout", "Whether the Intel Panel shows inside the map, or in a window with its own size, font and visibility.", &style.section);
    const options = try window.widgets.openGroup(context, .src(@src()), ref.get("show"));
    try window.bind.toggle(context, ref, "attached", "Inside Map");
    try window.widgets.hintText(context, .src(@src()), "Shows as a card over the map, below its search, with as many reports as fit. Off gives it a window of its own.");
    const own_window = try window.widgets.openGroup(context, .src(@src()), !ref.get("attached"));
    const size = try window.widgets.openBinding(context, .src(@src()), "Size");
    try window.bind.sizeBoxes(context, ref, "width", "height");
    try size.close(context);
    const font = try window.widgets.openBinding(context, .src(@src()), "Font");
    try panel_settings.fontBoxes(window, context, ref, .intel);
    try font.close(context);
    try panel_settings.fontHint(window, context, .intel);
    try panel_settings.visibilityRows(window, context, ref, .intel);
    try own_window.close(context);
    try options.close(context);
    try section.close(context);
}
