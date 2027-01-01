//! The configuration window's Appearance tab: how clients are shown, then the thumbnails' and the Client List's settings, a few of each in Simple Mode, and system colours; main thread only.
const ui = @import("ui");
const live_preview = @import("../../../platform/live_preview.zig");
const config = @import("../../../config.zig");
const session = @import("../session.zig");
const style = @import("../style.zig");
const widgets = @import("../widgets.zig");
const client_list = @import("client_list.zig");
const text_overlays = @import("text_overlays.zig");
const stage = @import("thumbnails/stage.zig");
const system_colors = @import("system_colors.zig");
const lang = @import("../../../lang/lang.zig");
const window_mod = @import("../window.zig");
const log = @import("../../../log.zig");

const Rect = ui.component.Rect;
const ThumbnailRef = session.Ref(config.Thumbnail);
const DisplayRef = session.Ref(config.Display);
const Window = window_mod.Window;
const slog = log.Scoped("dialog_knots");

/// The boxes can go up to the setting's own maximum.
const MAX_SIZE_SLIDER = 1280;

/// The first matches a running client; the last is whatever the size boxes say.
const RATIOS = [_]Ratio{
    .{ .label = "Match EVE", .ratio = null },
    .{ .label = "16:9", .ratio = 16.0 / 9.0 },
    .{ .label = "16:10", .ratio = 16.0 / 10.0 },
    .{ .label = "21:9", .ratio = 43.0 / 18.0 },
    .{ .label = "4:3", .ratio = 4.0 / 3.0 },
    .{ .label = "Custom", .ratio = null },
};
const RATIO_LABELS = blk: {
    var names: [RATIOS.len][]const u8 = undefined;
    for (RATIOS, &names) |ratio, *name| name.* = ratio.label;
    break :blk names;
};
const MATCH_CLIENT_INDEX = 0;
const CUSTOM_INDEX = RATIOS.len - 1;

const Ratio = struct { label: []const u8, ratio: ?f32 };

/// One border state's row: its label and hint, and the Thumbnail fields it binds.
const BorderFields = struct {
    label: []const u8,
    hint: []const u8,
    show_field: []const u8,
    width_field: []const u8,
    style_field: []const u8,
    color_field: []const u8,
};

const SliderShape = struct { width: i32, height: i32, ratio: f32 };

/// Kept from one opening of the window to the next.
pub const Kept = struct {
    /// The exact ratio the size slider last applied, reused while the size is still what it set, so rounding can't drift the shape.
    slider_shape: ?SliderShape = null,
};

/// The view mode's previews, side by side in Both, which form pins above the tab's scrolling sections.
pub fn showPinnedPreviews(window: *Window, context: *ui.Frame) !void {
    const view_mode = window.session.profile().target.display.view_mode;
    if (!view_mode.showsThumbnails() and !view_mode.showsClientList()) return;
    const strip = Rect{ .key = .src(@src()), .style = &style.pinned_previews };
    _ = try strip.open(context);
    // Shown even while texts are off, since it also previews size, border and opacity.
    if (view_mode.showsThumbnails()) try stage.showPinned(window, context);
    if (view_mode.showsClientList()) try client_list.showPinned(window, context);
    try strip.close(context);
}

pub fn show(window: *Window, context: *ui.Frame) !void {
    const thumbnail = window.session.profile().child("thumbnail");
    const display = window.session.profile().child("display");
    try displayMode(window, context, display);
    const view_mode = display.get("view_mode");
    const is_simple_mode = window.session.global().get("simple_mode");
    if (view_mode.showsThumbnails()) {
        if (is_simple_mode) try simpleTexts(window, context, thumbnail) else try text_overlays.show(window, context);
        try dimensions(window, context, thumbnail);
        try livePreview(window, context, thumbnail, is_simple_mode);
        try borders(window, context, thumbnail);
        try visibility(window, context, thumbnail, is_simple_mode);
        if (is_simple_mode) try simplePlacement(window, context);
    }
    if (view_mode.showsClientList()) {
        if (is_simple_mode) try client_list.showSimple(window, context) else try client_list.show(window, context);
    }
    if (is_simple_mode) return;
    if (view_mode.showsThumbnails() or view_mode.showsClientList()) try system_colors.show(window, context);
}

/// Simple Mode's only text setting, in place of the text bench.
fn simpleTexts(window: *Window, context: *ui.Frame, thumbnail: ThumbnailRef) !void {
    const section = try window.widgets.openSection(context, "Text Overlays", "", &style.section);
    try window.bind.toggle(context, thumbnail.child("character_name_text"), "uses_unique_colors", "Unique Name Colors");
    try window.widgets.hintText(context, .src(@src()), "Each character's name gets its own color.");
    try section.close(context);
}

fn dimensions(window: *Window, context: *ui.Frame, thumbnail: ThumbnailRef) !void {
    const section = try window.widgets.openSection(context, "Dimensions", "The pixel size each thumbnail is rendered at.", &style.section);
    try aspectRatio(window, context, thumbnail);

    const row = try window.widgets.openBinding(context, .str("knots.thumbnails.size"), "Thumbnail Size");
    var width: f32 = @floatFromInt(thumbnail.get("width"));
    const ratio = sliderRatio(window, thumbnail);
    // Stops where either side hits its bound, or saving clamps that side alone and breaks the ratio.
    const min_width = @max(@as(f32, config.Thumbnail.width_range[0]), @as(f32, config.Thumbnail.height_range[0]) * ratio);
    const max_width = @max(min_width, @min(@as(f32, MAX_SIZE_SLIDER), @as(f32, config.Thumbnail.height_range[1]) * ratio));
    if (try window.widgets.slider(context, .str("knots.thumbnails.size.slider"), &width, .{ .min = min_width, .max = max_width })) {
        const new_width: i32 = @intFromFloat(@round(width));
        const new_height: i32 = @intFromFloat(@round(width / ratio));
        thumbnail.setFields(.{ .width = new_width, .height = new_height });
        // Read back, since validation may have clamped either side.
        window.kept.display.slider_shape = .{ .width = thumbnail.get("width"), .height = thumbnail.get("height"), .ratio = ratio };
    }
    try window.bind.sizeBoxes(context, thumbnail, "width", "height");
    try row.close(context);
    try window.widgets.hintText(context, .src(@src()), "The slider keeps the shape; type in the boxes for any size.");
    try section.close(context);
}

/// The ratio last picked on the slider while the size still matches it, else the size's own ratio.
fn sliderRatio(window: *Window, thumbnail: ThumbnailRef) f32 {
    const width = thumbnail.get("width");
    const height = thumbnail.get("height");
    if (window.kept.display.slider_shape) |shape| {
        if (shape.width == width and shape.height == height) return shape.ratio;
    }
    return @as(f32, @floatFromInt(width)) / @as(f32, @floatFromInt(@max(height, 1)));
}

/// Picking a ratio keeps the width and fits the height to it; Custom leaves the size as typed.
fn aspectRatio(window: *Window, context: *ui.Frame, thumbnail: ThumbnailRef) !void {
    const row = try window.widgets.openBinding(context, .str("knots.thumbnails.ratio"), "Aspect Ratio");
    const picked = try window.widgets.segmented(context, .str("knots.thumbnails.ratio.options"), &RATIO_LABELS, currentRatio(thumbnail.get("width"), thumbnail.get("height")));
    try row.close(context);
    try window.widgets.hintText(context, .src(@src()), "Match EVE copies the shape of an open EVE window.");

    const index = picked orelse return;
    const width: f32 = @floatFromInt(thumbnail.get("width"));
    const ratio: f32 = if (index == MATCH_CLIENT_INDEX) clientRatio(window) orelse {
        window.status.show(.info, "No EVE client is open to match; open one and pick this again", .{});
        return;
    } else RATIOS[index].ratio orelse return;
    thumbnail.set("height", @intFromFloat(@round(width / ratio)));
}

/// The preset the size already has, give or take rounding; Custom when none fits.
fn currentRatio(width: i32, height: i32) usize {
    for (RATIOS, 0..) |preset, index| {
        const ratio = preset.ratio orelse continue;
        const fitted: i32 = @intFromFloat(@round(@as(f32, @floatFromInt(width)) / ratio));
        if (@abs(fitted - height) <= 1) return index;
    }
    return CUSTOM_INDEX;
}

/// The first open, non-minimized client's game-area ratio.
fn clientRatio(window: *Window) ?f32 {
    const scout = window.session.appContext().scout;
    for (scout.eveWindows()) |client| {
        // A minimized window's client area reads as 0x0.
        if (!client.is_eve_client or client.window.isMinimized()) continue;
        const size = client.window.clientSize() orelse {
            slog.debug("Failed to read a client's size to match its shape", .{});
            continue;
        };
        if (size.width > 0 and size.height > 0) return @as(f32, @floatFromInt(size.width)) / @as(f32, @floatFromInt(size.height));
    }
    return null;
}

fn livePreview(window: *Window, context: *ui.Frame, thumbnail: ThumbnailRef, is_simple_mode: bool) !void {
    const section = try window.widgets.openSection(context, "Live Preview", "A live picture of each client, or a plain fill behind the texts.", &style.section);
    const was_live = thumbnail.get("show_live_preview");
    try window.bind.toggle(context, thumbnail, "show_live_preview", "Show Live Preview");
    try window.widgets.hintText(context, .src(@src()), "Off shows a plain fill, which is lighter on your PC; hover zoom then does nothing.");
    if (is_simple_mode) {
        // Simple Mode has no Blank Color, so a blank thumbnail takes the dimmed border.
        if (thumbnail.get("show_live_preview") != was_live) thumbnail.set("blank_dims_border", true);
        return section.close(context);
    }
    if (live_preview.FRAME_RATE_IS_SUPPORTED) {
        // Never greyed out, as a character can have a live preview while Show Live Preview is off.
        try window.bind.number(context, thumbnail, "preview_frame_rate", "Preview Frame Rate", .{ .unit = "fps" });
        try window.widgets.hintText(context, .src(@src()), "How often thumbnails and the hover zoom update; lower is lighter on your PC.");
    }
    const blank = try window.widgets.openGroup(context, .src(@src()), !thumbnail.get("show_live_preview"));
    try window.bind.toggle(context, thumbnail, "blank_dims_border", "Use Dimmed Border Color");
    try window.widgets.hintText(context, .src(@src()), "A dark shade of each character's focused border color.");
    const fixed_color = try window.widgets.openGroup(context, .src(@src()), !thumbnail.get("blank_dims_border"));
    try window.bind.rgb(context, thumbnail, "blank_thumbnail_color", "Blank Color");
    try window.widgets.hintText(context, .src(@src()), "Fills thumbnails without a live preview. Characters can choose their own.");
    try fixed_color.close(context);
    try blank.close(context);
    try section.close(context);
}

fn borders(window: *Window, context: *ui.Frame, thumbnail: ThumbnailRef) !void {
    const section = try window.widgets.openSection(context, "Borders", "Draw a styled border around thumbnails based on their focus state.", &style.section);
    const uses_unique = thumbnail.get("use_unique_character_border_colors");
    try borderRow(window, context, thumbnail, .{
        .label = "Focused Border",
        .hint = "The border on the thumbnail of the client you're in.",
        .show_field = "show_border_when_focused",
        .width_field = "border_width",
        .style_field = "border_style",
        .color_field = "border_color",
    }, uses_unique);
    try borderRow(window, context, thumbnail, .{
        .label = "Inactive Border",
        .hint = "The border on every other thumbnail.",
        .show_field = "show_border_when_inactive",
        .width_field = "inactive_border_width",
        .style_field = "inactive_border_style",
        .color_field = "inactive_border_color",
    }, false);
    try borderRow(window, context, thumbnail, .{
        .label = "Hover Border",
        .hint = "The border on the thumbnail under the mouse; the focused border and alert colors or flashes keep theirs.",
        .show_field = "show_border_when_hovered",
        .width_field = "hover_border_width",
        .style_field = "hover_border_style",
        .color_field = "hover_border_color",
    }, false);
    const unique_group = try window.widgets.openGroup(context, .src(@src()), thumbnail.get("show_border_when_focused"));
    try window.bind.toggle(context, thumbnail, "use_unique_character_border_colors", "Unique Character Focused Border Colors");
    try window.widgets.hintText(context, .src(@src()), "Each character gets its own color, in place of the Focused Border color.");
    try unique_group.close(context);
    try section.close(context);
}

/// The state's width, style and colour, then its switch last so it lines up with the other rows' switches.
fn borderRow(window: *Window, context: *ui.Frame, thumbnail: ThumbnailRef, comptime fields: BorderFields, is_color_overridden: bool) !void {
    const row = try window.widgets.openBinding(context, .str("knots.border.row:" ++ fields.label), fields.label);
    const settings = try widgets.openInlineGroup(context, .str("knots.border.settings:" ++ fields.label), thumbnail.get(fields.show_field));
    window.widgets.useRowPart(lang.text("Width"));
    try window.bind.unitNumberBox(context, thumbnail, fields.width_field, "px", .{});
    window.widgets.useRowPart(lang.text("Style"));
    try window.bind.choiceBox(context, thumbnail, fields.style_field);
    window.widgets.useRowPart(lang.text("Color"));
    // Unique colours replace it per character.
    const color = try widgets.openInlineGroup(context, .str("knots.border.color:" ++ fields.label), !is_color_overridden);
    if (comptime @FieldType(config.Thumbnail, fields.color_field) == ?u32) {
        try window.bind.optionalColorBox(context, thumbnail, fields.color_field, window.session.profile().target.accent_color);
    } else {
        try window.bind.colorBox(context, thumbnail, fields.color_field);
    }
    try color.close(context);
    try settings.close(context);
    window.widgets.useRowPart(null);
    try window.bind.toggle(context, thumbnail, fields.show_field, "");
    try row.close(context);
    try window.widgets.hintText(context, .str("knots.border.hint:" ++ fields.label), fields.hint);
}

fn visibility(window: *Window, context: *ui.Frame, thumbnail: ThumbnailRef, is_simple_mode: bool) !void {
    const section = try window.widgets.openSection(context, "Visibility", "How see-through thumbnails are, and when they're hidden automatically.", &style.section);
    try window.bind.slider(context, thumbnail, "thumbnail_opacity", "Opacity", .{ .display = .percent_of_255 });
    try window.widgets.hintText(context, .src(@src()), "Lower lets you see through thumbnails.");
    if (!is_simple_mode) {
        try window.bind.toggle(context, thumbnail, "apply_opacity_to_overlay_texts", "Apply Opacity to Overlay Texts");
        try window.widgets.hintText(context, .src(@src()), "When off, texts stay solid while the thumbnail fades.");
    }
    try window.bind.toggle(context, thumbnail, "active_thumbnail_hidden", "Hide Active Thumbnail");
    try window.widgets.hintText(context, .src(@src()), "Hides the thumbnail of the client you're in.");
    if (is_simple_mode) return section.close(context);
    try window.bind.toggle(context, thumbnail, "hide_when_one_client", "Hide When Only One Client Is Running");
    try window.widgets.hintText(context, .src(@src()), "Comes back when a second one opens.");
    try window.bind.toggle(context, thumbnail, "hide_when_no_eve_focus", "Hide When No EVE Focus");
    try window.widgets.hintText(context, .src(@src()), "Thumbnails come back when you return to EVE.");
    const delay = try window.widgets.openGroup(context, .src(@src()), thumbnail.get("hide_when_no_eve_focus"));
    try window.bind.number(context, thumbnail, "hide_debounce_ms", "Hide Delay", .{ .shows_seconds = true, .unit = "s" });
    try window.widgets.hintText(context, .src(@src()), "Waits this long, so quick switches don't flicker.");
    try delay.close(context);
    try section.close(context);
}

/// Simple Mode's stand-in for Placement's Enable Dragging, inverted.
fn simplePlacement(window: *Window, context: *ui.Frame) !void {
    const section = try window.widgets.openSection(context, "Thumbnail Placement", "", &style.section);
    const interaction = window.session.profile().child("interaction");
    // Click Through already stops dragging, as on Placement.
    const lock = try window.widgets.openGroup(context, .src(@src()), !interaction.get("click_through"));
    try window.bind.invertedToggle(context, interaction, "enable_dragging", "Lock Thumbnail Positions");
    try lock.close(context);
    try window.widgets.hintText(context, .src(@src()), "Unlocked, right-drag moves a thumbnail and Ctrl+right-drag moves them all.");
    try section.close(context);
}

/// Picks which of the tab's other sections are drawn.
fn displayMode(window: *Window, context: *ui.Frame, display: DisplayRef) !void {
    const section = try window.widgets.openSection(context, "Display Mode", "How clients are shown. With None, hotkeys and alerts keep working.", &style.section);
    try window.bind.segmented(context, display, "view_mode", "Show Clients As", &.{ "Thumbnails", "Client List", "Both", "None" });
    try window.widgets.hintText(context, .src(@src()), "Client List is lighter on your PC than Thumbnails.");
    try window.bind.segmented(context, window.session.profile(), "panel_theme", "Panel Theme", &.{ "EVE Theme", "EVE-Maj Theme" });
    try window.widgets.hintText(context, .src(@src()), "How the Client List, Alert History, Intel Panel and map look. The EVE Theme draws them like EVE's own windows, in EVE's font.");
    try section.close(context);
}
