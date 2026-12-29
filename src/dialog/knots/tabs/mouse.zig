//! The configuration window's Mouse tab: how thumbnails and the client list react to the mouse, Shift+Click exclusion and Ctrl+Click check marks; main thread only.
const ui = @import("ui");
const config = @import("../../../config.zig");
const session = @import("../session.zig");
const style = @import("../style.zig");
const lang = @import("../../../lang/lang.zig");
const window_mod = @import("../window.zig");

const Window = window_mod.Window;

pub fn show(window: *Window, context: *ui.Frame) !void {
    try interaction(window, context);
    try exclusion(window, context);
    try checkMark(window, context);
}

fn interaction(window: *Window, context: *ui.Frame) !void {
    const section = try window.widgets.openSection(context, "Interaction", "How thumbnails and the client list react to the mouse.", &style.section);
    const ref = window.session.profile().child("interaction");
    try window.bind.toggle(context, ref, "click_through", "Click Through");
    try window.widgets.hintText(context, .src(@src()), "Clicks go through thumbnails and the client list to what's behind.");
    const is_click_through = ref.get("click_through");

    const mouse_options = try window.widgets.openGroup(context, .src(@src()), !is_click_through);
    try window.bind.segmented(context, ref, "click_trigger", "Click Trigger", &.{ "Mouse Down", "Mouse Up" });
    try window.widgets.hintText(context, .src(@src()), "Mouse Up waits until you let go, so sliding off first cancels the click.");
    try window.bind.choice(context, ref, "hover_cursor", "Hover Cursor");
    try window.widgets.hintText(context, .src(@src()), "The pointer shown over thumbnails and the client list.");
    try mouse_options.close(context);
    if (window.session.showsThumbnails()) try hoverZoom(window, context, ref, is_click_through);
    try section.close(context);
}

fn hoverZoom(window: *Window, context: *ui.Frame, ref: session.Ref(config.Interaction), is_click_through: bool) !void {
    const zoom_options = try window.widgets.openGroup(context, .src(@src()), !is_click_through);
    try window.bind.toggle(context, ref, "hover_zoom_enabled", "Zoom on Hover");
    try window.widgets.hintText(context, .src(@src()), "Shows a bigger copy of a thumbnail while you hover over it.");
    const zoom = try window.widgets.openGroup(context, .src(@src()), ref.get("hover_zoom_enabled"));
    try window.bind.number(context, ref, "hover_zoom_percent", "Zoom Size", .{ .unit = "%" });
    try window.widgets.hintText(context, .src(@src()), "Shrinks to fit if it would go off the monitor.");
    try window.bind.choice(context, ref, "hover_zoom_anchor", "Zoom Anchor");
    try window.widgets.hintText(context, .src(@src()), "The part of the thumbnail that stays put as it grows.");
    try zoom.close(context);
    try zoom_options.close(context);
}

fn exclusion(window: *Window, context: *ui.Frame) !void {
    const section = try window.widgets.openSection(context, "Character Exclusion", "Controls Shift+Click exclusion of characters from hotkey cycling.", &style.section);
    const ref = window.session.profile().child("exclusion");
    try window.bind.toggle(context, ref, "enable_shift_click_exclude", "Enable Shift+Click to Exclude");
    try window.widgets.hintText(context, .src(@src()), "Shift+click a thumbnail to skip its character when cycling.");
    try window.bind.toggle(context, ref, "auto_minimize_excluded", "Auto-Minimize Excluded Characters");
    try window.widgets.hintText(context, .src(@src()), "Minimizes them straight away, without the delay.");
    try window.bind.toggle(context, ref, "logout_clears_exclusion", "Logging Out Clears Exclusion");
    try window.widgets.hintText(context, .src(@src()), "A character stops being excluded once you log it out or close its client.");
    if (window.session.showsThumbnails()) try exclusionOverlay(window, context);
    try section.close(context);
}

fn exclusionOverlay(window: *Window, context: *ui.Frame) !void {
    // Check Marks has rows with the same labels.
    const previous_group = window.widgets.useRowGroup(lang.text("Character Exclusion"));
    defer _ = window.widgets.useRowGroup(previous_group);
    const thumbnail = window.session.profile().child("thumbnail");
    try window.bind.choice(context, thumbnail, "exclusion_overlay_style", "Mark Style");
    try window.widgets.hintText(context, .src(@src()), "How excluded thumbnails are marked.");
    try window.bind.rgb(context, thumbnail, "exclusion_overlay_color", "Mark Color");
    try window.widgets.hintText(context, .src(@src()), "The tint laid over excluded thumbnails.");
    try window.bind.alphaSlider(context, thumbnail, "exclusion_overlay_color", "Mark Opacity");
    try window.widgets.hintText(context, .src(@src()), "How strongly excluded thumbnails are tinted.");
}

fn checkMark(window: *Window, context: *ui.Frame) !void {
    const section = try window.widgets.openSection(context, "Check Marks", "Controls Ctrl+Click check marks on characters.", &style.section);
    const ref = window.session.profile().child("check_mark");
    try window.bind.toggle(context, ref, "enable_ctrl_click_check", "Enable Ctrl+Click to Check");
    try window.widgets.hintText(context, .src(@src()), "Ctrl+click a thumbnail to mark its character with a check.");
    try window.bind.toggle(context, ref, "logout_clears_check_mark", "Logging Out Clears Check Mark");
    try window.widgets.hintText(context, .src(@src()), "A character loses its check mark once you log it out or close its client.");
    if (window.session.showsThumbnails()) try checkMarkOverlay(window, context);
    try section.close(context);
}

fn checkMarkOverlay(window: *Window, context: *ui.Frame) !void {
    const previous_group = window.widgets.useRowGroup(lang.text("Check Marks"));
    defer _ = window.widgets.useRowGroup(previous_group);
    const thumbnail = window.session.profile().child("thumbnail");
    try window.bind.choice(context, thumbnail, "check_mark_overlay_style", "Mark Style");
    try window.widgets.hintText(context, .src(@src()), "How checked thumbnails are marked.");
    try window.bind.rgb(context, thumbnail, "check_mark_overlay_color", "Mark Color");
    try window.widgets.hintText(context, .src(@src()), "The color the check is drawn in.");
    try window.bind.alphaSlider(context, thumbnail, "check_mark_overlay_color", "Mark Opacity");
    try window.widgets.hintText(context, .src(@src()), "How solid the check is drawn.");
}
