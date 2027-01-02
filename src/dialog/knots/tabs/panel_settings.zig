//! Settings the panels' tabs share, which every panel's section names alike and lists in one order; main thread only.
const std = @import("std");
const ui = @import("ui");
const panel_window = @import("../../../platform/panel_window.zig");
const types = @import("../../../config/types.zig");
const theme = @import("../../../panels/theme.zig");
const style = @import("../style.zig");
const lang = @import("../../../lang/lang.zig");
const widgets = @import("../widgets.zig");
const window_mod = @import("../window.zig");

const Rect = ui.component.Rect;
const Text = ui.component.Text;
const Theme = theme.Theme;
const Window = window_mod.Window;

/// In types.PanelTheme's order.
const THEME_LABELS = [_][]const u8{ "EVE", "EVE-Maj" };
const THEME_LABEL = "Panel Theme";
const THEME_HINT = "Shared by every panel";

/// Keeps the panels' rows apart, as the search's index draws every tab in one frame.
pub const Panel = enum { list, history, map, intel };

/// The stage head's control for every panel's look.
/// `panel`: keys it apart from the other panels' tabs.
/// `has_hint_room`: false leaves out the hint that every panel shares it.
pub fn themePicker(window: *Window, context: *ui.Frame, comptime panel: Panel, has_hint_room: bool) !void {
    const key = ui.Key.str("knots.panel.theme").indexed(@backingInt(panel));
    const label = lang.text(THEME_LABEL);
    window.search.captureText(label);
    const text = Rect{ .key = key, .style = &style.preview_stage_setting };
    _ = try text.open(context);
    try context.e(Text{ .selectable = false, .key = key.indexed(1), .content = label, .style = &style.preview_stage_label });
    if (has_hint_room) try context.e(Text{ .selectable = false, .key = key.indexed(2), .content = lang.text(THEME_HINT), .style = &style.hint_plain });
    try text.close(context);
    var profile = window.session.profile();
    profile.index = @backingInt(panel);
    const previous_name = window.widgets.useControlName(label);
    defer _ = window.widgets.useControlName(previous_name);
    try window.bind.segmentedBox(context, profile, "panel_theme", &THEME_LABELS);
}

/// themePicker at the end of a card's heading; the caller hands what's picked to pickTheme.
pub fn themeHeading(window: *Window) widgets.HeadingPicker {
    return .{ .options = &THEME_LABELS, .selected = @backingInt(window.session.profile().get("panel_theme")), .label = THEME_LABEL, .hint = THEME_HINT };
}

/// `index`: in the options themeHeading gave.
pub fn pickTheme(window: *Window, index: usize) void {
    window.session.profile().set("panel_theme", std.enums.values(types.PanelTheme)[index]);
}

/// The Window part every panel's tab has: its look, where it opens and when it hides, skipping any setting `ref`'s section lacks.
/// `ref`: a session.Ref to one panel's settings, e.g. `profile().child("map_panel")`.
pub fn windowRows(window: *Window, context: *ui.Frame, ref: anytype, comptime panel: Panel) !void {
    const Settings = SettingsOf(@TypeOf(ref));
    const index = @backingInt(panel);
    if (comptime @hasField(Settings, "height")) {
        window.widgets.describeRow("Or drag its edges.");
        const size = try window.widgets.openWrappingBinding(context, ui.Key.str("knots.panel.window.size").indexed(index), "Size");
        try window.bind.sizeBoxes(context, ref, "width", "height");
        try size.close(context);
    }
    window.widgets.describeRow("Lower is more see-through.");
    try window.bind.slider(context, ref, "opacity", "Opacity", .{ .display = .percent_of_255 });
    window.widgets.describeRow("Opens where you last left it.");
    try window.bind.toggle(context, ref, "remember_position", "Remember Position");
    if (comptime @hasField(Settings, "lock_position")) {
        window.widgets.describeRow("Its header no longer drags it.");
        try window.bind.toggle(context, ref, "lock_position", "Lock Position");
    }
    window.widgets.describeRow("Above other windows, EVE included.");
    try window.bind.toggle(context, ref, "always_on_top", "Always on Top");
    if (comptime panel_window.ABOVE_OVERLAYS_IS_SUPPORTED and @hasField(Settings, "above_overlays")) {
        const group = try widgets.openGroup(context, ui.Key.str("knots.panel.window.above_overlays").indexed(index), ref.get("always_on_top"));
        window.widgets.describeRow("Keeps the panel over thumbnails and other panels.");
        try window.bind.toggle(context, ref, "above_overlays", "Above Thumbnails and Panels");
        try group.close(context);
    }
    if (comptime @hasField(Settings, "click_through")) {
        window.widgets.describeRow("Clicks go to what's behind. A hotkey or the tray pauses it.");
        try window.bind.toggle(context, ref, "click_through", "Click Through");
    }
    if (comptime @hasField(Settings, "map_only")) {
        const group = try widgets.openGroup(context, .src(@src()), ref.get("click_through"));
        window.widgets.describeRow("Draws only the map, until Click Through is paused.");
        try window.bind.toggle(context, ref, "map_only", "Hide Background and Buttons");
        try group.close(context);
    }
    if (comptime @hasField(Settings, "hide_when_no_characters")) {
        window.widgets.describeRow("Comes back when one logs in.");
        try window.bind.toggle(context, ref, "hide_when_no_characters", "Hide When No Characters Are Logged In");
    }
    window.widgets.describeRow("Comes back when a second one opens.");
    try window.bind.toggle(context, ref, "hide_when_one_client", "Hide When Only One Client Is Running");
    window.widgets.describeRow("Comes back when you return to EVE.");
    try window.bind.toggle(context, ref, "hide_when_no_eve_focus", "Hide When No EVE Focus");
    const delay = try widgets.openGroup(context, ui.Key.str("knots.panel.window.delay").indexed(index), ref.get("hide_when_no_eve_focus"));
    window.widgets.describeRow("So quick switches don't flicker.");
    try window.bind.number(context, ref, "hide_debounce_ms", "Hide Delay", .{ .shows_seconds = true, .unit = "s" });
    try delay.close(context);
}

/// A panel's font, size and weight, the font greyed out while the panel theme has its own; `hint`, in English, says what they're for.
/// `ref`: as for windowRows.
pub fn fontRow(window: *Window, context: *ui.Frame, ref: anytype, hint: []const u8) !void {
    const is_font_used = themeOf(window).fonts.panel_face == null;
    window.widgets.describeRow(if (is_font_used) hint else "The EVE Theme has its own font; only size and weight apply.");
    try window.bind.fontRow(context, ref, "font_name", "font_size", "font_weight", is_font_used);
}

/// The edited profile's.
pub fn themeOf(window: *const Window) *const Theme {
    return theme.chosen(window.session.profile().target.panel_theme);
}

/// The settings struct a session.Ref points into.
fn SettingsOf(comptime Ref: type) type {
    return @typeInfo(@FieldType(Ref, "target")).pointer.child;
}
