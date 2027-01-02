//! The configuration window's Intel tab: a preview of the marks on the map and the Intel Panel, and their settings; main thread only.
const ui = @import("ui");
const config = @import("../../../config.zig");
const highlight = @import("../../../panels/map/highlight.zig");
const session = @import("../session.zig");
const style = @import("../style.zig");
const widgets = @import("../widgets.zig");
const chatlog = @import("chatlog.zig");
const panel_settings = @import("panel_settings.zig");
const preview_card = @import("preview_card.zig");
const scene = @import("intel/scene.zig");
const subject = @import("alerts/subject.zig");
const lang = @import("../../../lang/lang.zig");
const window_mod = @import("../window.zig");

const Text = ui.component.Text;
const ColorsRef = session.Ref(config.MapColors);
const PanelRef = session.Ref(config.IntelPanel);
const Window = window_mod.Window;

const PANEL_TITLE = "Intel Panel";
/// Where the Intel Panel is switched on.
pub const PANEL_PLACE: widgets.Place = .{ .page = .intel, .section = widgets.sectionKey(PANEL_TITLE) };
/// Keys the map's settings here apart from the Map tab's, as the search draws both tabs in one frame.
const MAP_INDEX = 100;

pub fn show(window: *Window, context: *ui.Frame) !void {
    const panel = window.session.profile().child("intel_panel");
    try notice(window, context);
    var columns = try window.widgets.openColumns(context, .src(@src()));
    const preview: preview_card.PreviewCard = try .open(window, context, .{ .key_name = "intel", .has_theme = true });
    try scene.show(window, context, &preview.scene);
    try preview.close(context, canShow(window));
    try marks(window, context);
    try channels(window, context);
    try columns.next(context);
    try panelWindow(window, context, panel);
    try reports(window, context, panel);
    try pilotsAndPeek(window, context, panel);
    try columns.close(context);
    window.intel_preview.settle(context);
}

/// Whether intel is read, and has the map or the panel's own window to show in.
fn canShow(window: *const Window) bool {
    const profile = window.session.profile().target;
    return window.session.global().target.chatlog.enabled and (profile.map_panel.show or hasOwnWindow(profile));
}

/// The Intel Panel shows, and not inside the map.
fn hasOwnWindow(profile: *const config.Config) bool {
    return profile.intel_panel.show and !profile.intel_panel.attached;
}

/// What keeps intel from showing, with a button that leads there.
fn notice(window: *Window, context: *ui.Frame) !void {
    const profile = window.session.profile().target;
    const key: ui.Key = .str("knots.intel.notice");
    if (!window.session.global().target.chatlog.enabled) {
        return preview_card.noticeWithButton(window, context, key, "Needs Log Monitoring.", "Go to Log Monitoring", chatlog.PLACE);
    }
    if (!hasIntelRule(profile, .enabled)) {
        return preview_card.noticeWithButton(window, context, key, "Needs an Intel chat alert.", "Go to Chat Alerts", .{ .page = .chat_alerts });
    }
    if (profile.map_panel.show) return;
    const message = if (hasOwnWindow(profile)) "The Map is off, so no systems are marked." else "Needs the Map, which is off.";
    try preview_card.noticeWithButton(window, context, key, message, "Go to Map", .{ .page = .map });
}

fn hasIntelRule(profile: *const config.Config, counted: enum { enabled, all }) bool {
    for (profile.chat_alerts.items) |*rule| {
        if (rule.kind == .intel and (rule.enabled or counted == .all)) return true;
    }
    return false;
}

fn marks(window: *Window, context: *ui.Frame) !void {
    const card = try window.widgets.openCard(context, "On the Map", .{});
    const intel = window.session.profile().child("intel");
    var map = window.session.profile().child("map_panel");
    map.index = MAP_INDEX;
    var colors = map.child("colors");
    colors.index = MAP_INDEX;
    window.widgets.describeRow("Circles the systems named in your intel channels.");
    try markRow(window, context, map, "show_intel", colors, "intel_color", "Marked Systems");
    const marked = try widgets.openGroup(context, .str("knots.intel.marked"), map.get("show_intel"));
    window.widgets.describeRow("The circle shrinks over this time, then disappears.");
    try window.bind.number(context, intel, "shrink_sec", "Keep Intel For", .{ .unit = "s" });
    window.intel_preview.lightRow(window, .{ .layer = .intel });
    window.widgets.describeRow("Recolors the circle once someone calls the system clear or clr.");
    try markRow(window, context, intel, "show_clear", colors, "clear_intel_color", "Cleared Systems");
    try marked.close(context);
    try card.close(context);
}

/// A circle's colour and its switch, lighting it on the preview; `switch_ref`: a session.Ref to the settings with `show_field`.
fn markRow(window: *Window, context: *ui.Frame, switch_ref: anytype, comptime show_field: []const u8, colors: ColorsRef, comptime color_field: []const u8, label: []const u8) !void {
    const row = try window.widgets.openBinding(context, .str("knots.intel.mark:" ++ show_field), label);
    window.widgets.useRowPart(lang.text("Color"));
    try window.bind.rgbBox(context, colors, color_field);
    window.widgets.useRowPart(null);
    try window.bind.switchBox(context, switch_ref, show_field);
    try row.close(context);
    if (row.is_clicked) switch_ref.set(show_field, !switch_ref.get(show_field));
    window.intel_preview.lightColorRow(window, context, colors, color_field, .{ .color = @field(highlight.Color, color_field) });
}

/// A row for each rule that reads intel, which the Chat Alerts page edits.
fn channels(window: *Window, context: *ui.Frame) !void {
    const profile = window.session.profile().target;
    // The notice leads to making one.
    if (!hasIntelRule(profile, .all)) return;
    const card = try window.widgets.openNamedCard(context, "Channels:intel", "Channels", .{});
    for (profile.chat_alerts.items, 0..) |*rule, index| {
        if (rule.kind != .intel) continue;
        if (rule.channels.len > 0) window.widgets.describeRowAs(rule.channels);
        const key = ui.Key.str("knots.intel.rule").indexed(index);
        const row = try window.widgets.openNamedBinding(context, key, if (rule.name.len > 0) rule.name else lang.text(subject.UNNAMED_RULE));
        try context.e(Text{ .selectable = false, .key = key.indexed(2), .content = if (rule.enabled) try reachText(context, rule.max_jumps) else lang.text("Off"), .style = &style.hint_plain });
        try row.close(context);
    }
    try window.widgets.cardNote(context, .str("knots.intel.channels.note"), "Reports from these alerts' channels show at any distance.", .{ .label = "Chat Alerts", .place = .{ .page = .chat_alerts } });
    try card.close(context);
}

/// How near a report has to be for its rule to alert too.
fn reachText(context: *ui.Frame, max_jumps: u8) ![]const u8 {
    return switch (max_jumps) {
        0 => lang.text("Alerts in the same system"),
        1 => lang.text("Alerts within 1 jump"),
        else => lang.format(context.arena(), "Alerts within {n} jumps", .{ .n = max_jumps }),
    };
}

fn panelWindow(window: *Window, context: *ui.Frame, panel: PanelRef) !void {
    const card = try window.widgets.openCard(context, PANEL_TITLE, .{});
    window.widgets.describeRow("Lists the reports as they come in.");
    try window.bind.toggle(context, panel, "show", "Show Panel");
    const shown = try widgets.openGroup(context, .str("knots.intel.shown"), panel.get("show"));
    const is_attached = panel.get("attached");
    window.widgets.describeRow(if (is_attached) "A card over the map, below its search." else "A panel you place yourself.");
    const row = try window.widgets.openWrappingBinding(context, .str("knots.intel.place"), "Shows");
    const picked = try window.widgets.segmented(context, .str("knots.intel.place.ways"), &.{ "Inside the Map", "In Its Own Window" }, if (is_attached) 0 else 1);
    if (picked) |index| panel.set("attached", index == 0);
    try row.close(context);
    if (!is_attached) try panel_settings.windowRows(window, context, panel, .intel);
    try shown.close(context);
    try card.close(context);
}

fn reports(window: *Window, context: *ui.Frame, panel: PanelRef) !void {
    const card = try window.widgets.openCard(context, "Reports", .{});
    const shown = try widgets.openGroup(context, .str("knots.intel.reports"), panel.get("show"));
    window.widgets.describeRow("Groups them by distance from your nearest character.");
    try window.bind.toggle(context, panel, "group_by_jumps", "Group by Jumps");
    window.widgets.describeRow("As on thumbnails: System Colors first, then unique colors.");
    try window.bind.toggle(context, panel, "color_system_names", "Color System Names");
    window.widgets.describeRow("How long ago each report came in.");
    try window.bind.toggle(context, panel, "show_timestamp", "Show Timestamps");
    window.widgets.describeRow("Repeats share a row, with a count.");
    try window.bind.toggle(context, panel, "merge_enabled", "Merge Repeats");
    const merge = try widgets.openGroup(context, .str("knots.intel.merge"), panel.get("merge_enabled"));
    window.widgets.describeRow("How close together they have to be.");
    try window.bind.number(context, panel, "merge_window_sec", "Merge Window", .{ .unit = "s" });
    try merge.close(context);
    // Inside the map, reports use the map's font.
    if (!panel.get("attached")) try panel_settings.fontRow(window, context, panel, "Used for every row's text.");
    try shown.close(context);
    try card.close(context);
}

fn pilotsAndPeek(window: *Window, context: *ui.Frame, panel: PanelRef) !void {
    const card = try window.widgets.openCard(context, "Pilots and Peek", .{});
    const shown = try widgets.openGroup(context, .str("knots.intel.pilots"), panel.get("show"));
    window.widgets.describeRow("Looks up names with CCP, to open pilots on zKillboard.");
    try window.bind.toggle(context, panel, "look_up_pilots", "Look Up Pilots");
    window.widgets.describeRow("Hovering a report shows its region on the map.");
    try window.bind.toggle(context, panel, "peek_on_hover", "Peek on Hover");
    try shown.close(context);
    try card.close(context);
}
