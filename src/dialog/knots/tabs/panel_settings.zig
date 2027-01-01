//! Settings the panels' tabs share, which every panel's section names alike and lists in one order; main thread only.
const ui = @import("ui");
const panel_window = @import("../../../platform/panel_window.zig");
const theme = @import("../../../panels/theme.zig");
const style = @import("../style.zig");
const widgets = @import("../widgets.zig");
const lang = @import("../../../lang/lang.zig");
const window_mod = @import("../window.zig");

const Rect = ui.component.Rect;
const Text = ui.component.Text;
const Theme = theme.Theme;
const Window = window_mod.Window;

/// Keeps the panels' rows apart, as the search's index draws every tab in one frame.
pub const Panel = enum { list, history, map, intel };

/// `ref`: a session.Ref to one panel's settings section, e.g. `profile().child("map_panel")`.
/// `is_shown`: false dims the rows, while the panel itself is off.
pub fn visibility(window: *Window, context: *ui.Frame, ref: anytype, comptime panel: Panel, is_shown: bool) !void {
    // Named by panel, as the Appearance tab shows the list's beside the thumbnails' own Visibility.
    const section = try window.widgets.openNamedSection(context, "Visibility:" ++ @tagName(panel), "Visibility", "Where the panel opens, how see-through it is, and when it hides.", &style.section);
    const group = try window.widgets.openGroup(context, ui.Key.str("knots.panel.visibility").indexed(@backingInt(panel)), is_shown);
    try visibilityRows(window, context, ref, panel);
    try group.close(context);
    try section.close(context);
}

/// The stage head's control for every panel's look.
/// `panel`: keys it apart from the other panels' tabs.
/// `has_hint_room`: otherwise it leaves out what it applies to.
pub fn themePicker(window: *Window, context: *ui.Frame, comptime panel: Panel, has_hint_room: bool) !void {
    const key = ui.Key.str("knots.panel.theme").indexed(@backingInt(panel));
    const label = lang.text("Panel Theme");
    window.search.captureText(label);
    const text = Rect{ .key = key, .style = &style.preview_stage_setting };
    _ = try text.open(context);
    try context.e(Text{ .selectable = false, .key = key.indexed(1), .content = label, .style = &style.preview_stage_label });
    if (has_hint_room) try context.e(Text{ .selectable = false, .key = key.indexed(2), .content = lang.text("Shared by every panel"), .style = &style.hint_plain });
    try text.close(context);
    var profile = window.session.profile();
    profile.index = @backingInt(panel);
    const previous_name = window.widgets.useControlName(label);
    try window.bind.segmentedBox(context, profile, "panel_theme", &.{ "EVE", "EVE-Maj" });
    _ = window.widgets.useControlName(previous_name);
}

/// The Window part every panel's tab has: its look, where it opens and when it hides, skipping any setting `ref`'s section lacks.
/// `ref`: as for visibility.
pub fn windowRows(window: *Window, context: *ui.Frame, ref: anytype, comptime panel: Panel) !void {
    const Settings = SettingsOf(@TypeOf(ref));
    const index = @backingInt(panel);
    if (comptime @hasField(Settings, "height")) {
        window.widgets.describeRow("Or drag its edges.");
        const size = try window.widgets.openWrappingBinding(context, ui.Key.str("knots.panel.window.size").indexed(index), "Size");
        try window.bind.sizeBoxes(context, ref, "width", "height");
        try size.close(context);
    }
    window.widgets.describeRow("Lower lets you see through the panel.");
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
        const group = try window.widgets.openGroup(context, ui.Key.str("knots.panel.window.above_overlays").indexed(index), ref.get("always_on_top"));
        window.widgets.describeRow("Keeps the panel over the thumbnails and other panels where they overlap.");
        try window.bind.toggle(context, ref, "above_overlays", "Above Thumbnails and Panels");
        try group.close(context);
    }
    if (comptime @hasField(Settings, "click_through")) {
        window.widgets.describeRow("Clicks reach the window beneath. A hotkey or the tray menu turns it back.");
        try window.bind.toggle(context, ref, "click_through", "Click Through");
    }
    if (comptime @hasField(Settings, "map_only")) {
        const group = try window.widgets.openGroup(context, .src(@src()), ref.get("click_through"));
        window.widgets.describeRow("Draws just the map over the window beneath, until Click Through is paused.");
        try window.bind.toggle(context, ref, "map_only", "Hide Background and Buttons");
        try group.close(context);
    }
    if (comptime @hasField(Settings, "hide_when_no_characters")) {
        window.widgets.describeRow("Comes back when one logs in.");
        try window.bind.toggle(context, ref, "hide_when_no_characters", "Hide When No Characters Are Logged In");
    }
    window.widgets.describeRow("Comes back when you return to EVE.");
    try window.bind.toggle(context, ref, "hide_when_no_eve_focus", "Hide When No EVE Focus");
    const delay = try window.widgets.openGroup(context, ui.Key.str("knots.panel.window.delay").indexed(index), ref.get("hide_when_no_eve_focus"));
    window.widgets.describeRow("So quick switches don't flicker.");
    try window.bind.number(context, ref, "hide_debounce_ms", "Hide Delay", .{ .shows_seconds = true, .unit = "s" });
    try delay.close(context);
}

/// A panel's font, size and weight, the font greyed out while the panel theme has its own; `hint`, in English, says what they're for.
/// `ref`: as for visibility.
pub fn fontRow(window: *Window, context: *ui.Frame, ref: anytype, hint: []const u8) !void {
    const is_font_used = themeOf(window).fonts.panel_face == null;
    window.widgets.describeRow(if (is_font_used) hint else "The EVE Theme draws in EVE's own font, so only the size and weight apply.");
    try window.bind.fontRow(context, ref, "font_name", "font_size", "font_weight", is_font_used);
}

/// The visibility rows every panel shares, in one order, skipping any `ref`'s section lacks; for a panel sharing a section with others.
/// `ref`: as for visibility.
pub fn visibilityRows(window: *Window, context: *ui.Frame, ref: anytype, comptime panel: Panel) !void {
    const index = @backingInt(panel);
    try window.bind.toggle(context, ref, "remember_position", "Remember Position");
    try window.widgets.hintText(context, ui.Key.str("knots.panel.remember.hint").indexed(index), "Opens the panel where you last left it.");
    if (comptime @hasField(SettingsOf(@TypeOf(ref)), "lock_position")) {
        try window.bind.toggle(context, ref, "lock_position", "Lock Position");
        try window.widgets.hintText(context, ui.Key.str("knots.panel.lock.hint").indexed(index), "Its header no longer drags the panel.");
    }
    try window.bind.toggle(context, ref, "always_on_top", "Always on Top");
    try window.widgets.hintText(context, ui.Key.str("knots.panel.on_top.hint").indexed(index), "Keeps the panel above other windows, game clients included.");
    if (comptime panel_window.ABOVE_OVERLAYS_IS_SUPPORTED and @hasField(SettingsOf(@TypeOf(ref)), "above_overlays")) {
        const group = try window.widgets.openGroup(context, ui.Key.str("knots.panel.above_overlays").indexed(index), ref.get("always_on_top"));
        try window.bind.toggle(context, ref, "above_overlays", "Above Thumbnails and Panels");
        try window.widgets.hintText(context, ui.Key.str("knots.panel.above_overlays.hint").indexed(index), "Keeps the panel over the thumbnails and other panels where they overlap.");
        try group.close(context);
    }
    try window.bind.slider(context, ref, "opacity", "Opacity", .{ .display = .percent_of_255 });
    try window.widgets.hintText(context, ui.Key.str("knots.panel.opacity.hint").indexed(index), "Lower lets you see through the panel.");
    if (comptime @hasField(SettingsOf(@TypeOf(ref)), "click_through")) {
        try window.bind.toggle(context, ref, "click_through", "Click Through");
        try window.widgets.hintText(context, ui.Key.str("knots.panel.click_through.hint").indexed(index), "Clicks go to the window beneath the panel, so its buttons and dragging stop working. To use it again, press the Toggle Panel Click Through hotkey or untick Enable Panel Click Through in the tray menu.");
    }
    if (comptime @hasField(SettingsOf(@TypeOf(ref)), "map_only")) {
        const group = try window.widgets.openGroup(context, .src(@src()), ref.get("click_through"));
        try window.bind.toggle(context, ref, "map_only", "Hide Background and Buttons");
        try window.widgets.hintText(context, .src(@src()), "Draws just the systems, gates, names, intel and your characters over the window beneath, without the background, buttons and lists. Pausing Click Through brings them back.");
        try group.close(context);
    }
    try autoHide(window, context, ref, panel);
}

/// The edited profile's.
pub fn themeOf(window: *const Window) *const Theme {
    return theme.chosen(window.session.profile().target.panel_theme);
}

/// A panel's font, size and weight, the font dimmed while the panel theme has its own; `ref` as for visibility.
pub fn fontBoxes(window: *Window, context: *ui.Frame, ref: anytype, comptime panel: Panel) !void {
    const name = try widgets.openInlineGroup(context, ui.Key.str("knots.panel.font").indexed(@backingInt(panel)), themeOf(window).fonts.panel_face == null);
    try window.bind.fontBox(context, ref, "font_name");
    try name.close(context);
    try window.bind.fontSizeBoxes(context, ref, "font_size", "font_weight");
}

/// Goes under fontBoxes' row, saying why the font is dimmed.
pub fn fontHint(window: *Window, context: *ui.Frame, comptime panel: Panel) !void {
    if (themeOf(window).fonts.panel_face == null) return;
    try window.widgets.hintText(context, ui.Key.str("knots.panel.font.hint").indexed(@backingInt(panel)), "The EVE Theme draws in EVE's own font, so only the size and weight apply.");
}

/// When the panel hides by itself; `ref` as for visibility.
fn autoHide(window: *Window, context: *ui.Frame, ref: anytype, comptime panel: Panel) !void {
    const index = @backingInt(panel);
    if (comptime @hasField(SettingsOf(@TypeOf(ref)), "hide_when_no_characters")) {
        try window.bind.toggle(context, ref, "hide_when_no_characters", "Hide When No Characters Are Logged In");
        try window.widgets.hintText(context, ui.Key.str("knots.panel.characters.hint").indexed(index), "The panel comes back when a character logs in.");
    }
    try window.bind.toggle(context, ref, "hide_when_no_eve_focus", "Hide When No EVE Focus");
    try window.widgets.hintText(context, ui.Key.str("knots.panel.focus.hint").indexed(index), "The panel comes back when you return to EVE.");
    const delay = try window.widgets.openGroup(context, ui.Key.str("knots.panel.delay").indexed(index), ref.get("hide_when_no_eve_focus"));
    try window.bind.number(context, ref, "hide_debounce_ms", "Hide Delay", .{ .shows_seconds = true, .unit = "s" });
    try window.widgets.hintText(context, ui.Key.str("knots.panel.delay.hint").indexed(index), "Waits this long, so quick switches don't flicker.");
    try delay.close(context);
}

/// The settings struct a session.Ref points into.
fn SettingsOf(comptime Ref: type) type {
    return @typeInfo(@FieldType(Ref, "target")).pointer.child;
}
