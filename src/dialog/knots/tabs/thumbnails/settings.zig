//! The Look page's Picture, Borders, Visibility and Placement cards; main thread only.
const ui = @import("ui");
const live_preview = @import("../../../../platform/live_preview.zig");
const config = @import("../../../../config.zig");
const session = @import("../../session.zig");
const widgets = @import("../../widgets.zig");
const lang = @import("../../../../lang/lang.zig");
const window_mod = @import("../../window.zig");

const ThumbnailRef = session.Ref(config.Thumbnail);
const Window = window_mod.Window;

/// One border state's row: its label and hint, and the Thumbnail fields it binds.
const BorderFields = struct {
    label: []const u8,
    hint: []const u8,
    show_field: []const u8,
    width_field: []const u8,
    style_field: []const u8,
    color_field: []const u8,
};

pub fn picture(window: *Window, context: *ui.Frame, thumbnail: ThumbnailRef) !void {
    const card = try window.widgets.openCard(context, "Picture", .{});
    try pictureRows(window, context, thumbnail);
    try card.close(context);
}

pub fn borders(window: *Window, context: *ui.Frame, thumbnail: ThumbnailRef) !void {
    const card = try window.widgets.openCard(context, "Borders", .{});
    try borderRow(window, context, thumbnail, .{
        .label = "Focused Border",
        .hint = "The client you're in.",
        .show_field = "show_border_when_focused",
        .width_field = "border_width",
        .style_field = "border_style",
        .color_field = "border_color",
    }, thumbnail.get("use_unique_character_border_colors"));
    const unique = try widgets.openGroup(context, .str("knots.border.unique"), thumbnail.get("show_border_when_focused"));
    window.widgets.describeRow("Each character's focused border gets its own color.");
    try window.bind.toggle(context, thumbnail, "use_unique_character_border_colors", "Unique Character Colors");
    try unique.close(context);
    try borderRow(window, context, thumbnail, .{
        .label = "Inactive Border",
        .hint = "Every other client.",
        .show_field = "show_border_when_inactive",
        .width_field = "inactive_border_width",
        .style_field = "inactive_border_style",
        .color_field = "inactive_border_color",
    }, false);
    try borderRow(window, context, thumbnail, .{
        .label = "Hover Border",
        .hint = "The one under the mouse.",
        .show_field = "show_border_when_hovered",
        .width_field = "hover_border_width",
        .style_field = "hover_border_style",
        .color_field = "hover_border_color",
    }, false);
    try card.close(context);
}

pub fn visibility(window: *Window, context: *ui.Frame, thumbnail: ThumbnailRef) !void {
    const is_simple_mode = window.session.global().get("simple_mode");
    const card = try window.widgets.openNamedCard(context, "Visibility:thumbnails", "Visibility", .{});
    window.widgets.describeRow("Lower is more see-through.");
    try window.bind.slider(context, thumbnail, "thumbnail_opacity", "Opacity", .{ .display = .percent_of_255 });
    if (!is_simple_mode) {
        window.widgets.describeRow("When off, texts stay solid while the thumbnail fades.");
        try window.bind.toggle(context, thumbnail, "apply_opacity_to_overlay_texts", "Apply Opacity to Overlay Texts");
    }
    window.widgets.describeRow("Hides the thumbnail of the client you're in.");
    try window.bind.toggle(context, thumbnail, "active_thumbnail_hidden", "Hide Active Thumbnail");
    if (!is_simple_mode) try hiding(window, context, thumbnail);
    try card.close(context);
}

/// Simple Mode's stand-in for Placement's Enable Dragging, inverted.
pub fn placement(window: *Window, context: *ui.Frame) !void {
    const interaction = window.session.profile().child("interaction");
    const card = try window.widgets.openNamedCard(context, "Placement:thumbnails", "Placement", .{});
    // Click Through already stops dragging, as on Placement.
    const lock = try widgets.openGroup(context, .str("knots.thumbnails.lock"), !interaction.get("click_through"));
    window.widgets.describeRow("Unlocked, right-drag moves one; hold Ctrl to move all.");
    try window.bind.invertedToggle(context, interaction, "enable_dragging", "Lock Thumbnail Positions");
    try lock.close(context);
    try card.close(context);
}

fn pictureRows(window: *Window, context: *ui.Frame, thumbnail: ThumbnailRef) !void {
    const was_live = thumbnail.get("show_live_preview");
    window.widgets.describeRow("Off is lighter on your PC, but stops Zoom on Hover.");
    try window.bind.toggle(context, thumbnail, "show_live_preview", "Live Picture");
    if (window.session.global().get("simple_mode")) {
        // Simple Mode has no Blank Color, so a blank thumbnail takes the dimmed border.
        if (thumbnail.get("show_live_preview") != was_live) thumbnail.set("blank_dims_border", true);
        return;
    }
    if (live_preview.FRAME_RATE_IS_SUPPORTED) {
        window.widgets.describeRow("Lower is lighter on your PC.");
        try window.bind.number(context, thumbnail, "preview_frame_rate", "Preview Frame Rate", .{ .unit = "fps" });
    }
    // Never greyed out, as a character can have a plain fill while Live Picture is on.
    window.widgets.describeRow("Plain fills take a dark shade of each character's border.");
    try window.bind.toggle(context, thumbnail, "blank_dims_border", "Use Dimmed Border Color");
    const color = try widgets.openGroup(context, .str("knots.thumbnails.fill.color"), !thumbnail.get("blank_dims_border"));
    window.widgets.describeRow("Plain fills take this while the switch above is off.");
    try window.bind.rgb(context, thumbnail, "blank_thumbnail_color", "Blank Color");
    try color.close(context);
}

/// When every thumbnail hides.
fn hiding(window: *Window, context: *ui.Frame, thumbnail: ThumbnailRef) !void {
    window.widgets.describeRow("Comes back when a second one opens.");
    try window.bind.toggle(context, thumbnail, "hide_when_one_client", "Hide When Only One Client Is Running");
    window.widgets.describeRow("Comes back when you return to EVE.");
    try window.bind.toggle(context, thumbnail, "hide_when_no_eve_focus", "Hide When No EVE Focus");
    const delay = try widgets.openGroup(context, .str("knots.thumbnails.hide_delay"), thumbnail.get("hide_when_no_eve_focus"));
    window.widgets.describeRow("So quick switches don't flicker.");
    try window.bind.number(context, thumbnail, "hide_debounce_ms", "Hide Delay", .{ .shows_seconds = true, .unit = "s" });
    try delay.close(context);
}

/// Its line's width, style and colour, then the switch they need.
fn borderRow(window: *Window, context: *ui.Frame, thumbnail: ThumbnailRef, comptime fields: BorderFields, is_color_overridden: bool) !void {
    const is_shown = thumbnail.get(fields.show_field);
    window.widgets.describeRow(fields.hint);
    const row = try window.widgets.openBinding(context, .str("knots.border.row:" ++ fields.label), fields.label);
    const line = try widgets.openInlineGroup(context, .str("knots.border.line:" ++ fields.label), is_shown);
    window.widgets.useRowPart(lang.text("Width"));
    try window.bind.unitNumberBox(context, thumbnail, fields.width_field, "px", .{});
    window.widgets.useRowPart(lang.text("Style"));
    try window.bind.choiceBox(context, thumbnail, fields.style_field);
    window.widgets.useRowPart(lang.text("Color"));
    // Unique colours replace it per character.
    const color = try widgets.openInlineGroup(context, .str("knots.border.color:" ++ fields.label), !is_color_overridden or !is_shown);
    if (comptime @FieldType(config.Thumbnail, fields.color_field) == ?u32) {
        try window.bind.optionalColorBox(context, thumbnail, fields.color_field, window.session.profile().target.accent_color);
    } else {
        try window.bind.colorBox(context, thumbnail, fields.color_field);
    }
    try color.close(context);
    window.widgets.useRowPart(null);
    try line.close(context);
    try window.bind.switchBox(context, thumbnail, fields.show_field);
    try row.close(context);
    if (row.is_clicked) thumbnail.set(fields.show_field, !is_shown);
}
