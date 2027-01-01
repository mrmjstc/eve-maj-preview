//! Picks the mark drawn over an excluded or checked thumbnail: a sample thumbnail with it, beside a button for each; main thread only.
const std = @import("std");
const ui = @import("ui");
const session = @import("../../session.zig");
const config = @import("../../../../config.zig");
const labels = @import("../../labels.zig");
const style = @import("../../style.zig");
const widgets = @import("../../widgets.zig");
const color_convert = @import("../../color_convert.zig");
const chips = @import("../thumbnails/chips.zig");
const picture = @import("../thumbnails/picture.zig");
const lang = @import("../../../../lang/lang.zig");
const window_mod = @import("../../window.zig");

const Button = ui.component.Button;
const Mark = picture.Mark;
const Rect = ui.component.Rect;
const ThumbnailRef = session.Ref(config.Thumbnail);
const Window = window_mod.Window;

const TILES_PER_LINE = 4;
/// The most room the sample takes, as tall as two lines of buttons.
const SAMPLE_ROOM = [2]f32{ 136, 76 };
const SAMPLE_NAME = "Pilot Delta";
const TILE_MARK_SIZE = [2]f32{ 42, 24 };

/// Two rows: the mark, then its colour and opacity.
/// `field`: the config.Thumbnail setting the mark is saved in.
/// `color_field`: the one its colour is saved in.
pub fn rows(window: *Window, context: *ui.Frame, comptime kind: std.meta.Tag(Mark), comptime field: []const u8, comptime color_field: []const u8, hint: []const u8) !void {
    const thumbnail = window.session.profile().child("thumbnail");
    const key: ui.Key = .str("knots.mouse.mark:" ++ field);
    window.widgets.describeRow(hint);
    const row = try window.widgets.openStackedBinding(context, key, "Mark Style");
    try sample(window, context, key.indexed(20), @unionInit(Mark, @tagName(kind), thumbnail.get(field)), thumbnail.get(color_field));
    try tiles(window, context, key.indexed(21), kind, field, thumbnail);
    try row.close(context);
    try window.bind.rgbAlpha(context, thumbnail, color_field, "Mark Color");
}

/// A thumbnail with the mark on it, as the profile draws one.
fn sample(window: *Window, context: *ui.Frame, key: ui.Key, mark: Mark, color: u32) !void {
    const profile = window.session.profile().target;
    const thumbnail = &profile.thumbnail;
    const size = [2]f32{ @floatFromInt(@max(1, thumbnail.width)), @floatFromInt(@max(1, thumbnail.height)) };
    const scale = picture.scaleToFit(size, SAMPLE_ROOM);
    const shown_size = [2]f32{ @round(size[0] * scale), @round(size[1] * scale) };
    const stage = try picture.open(window, context, key, shown_size, picture.fillOf(thumbnail, profile.focusedBorderColor()), thumbnail.thumbnail_opacity);
    try picture.mark(context, key.indexed(2), mark, color, shown_size, .{ .position = .absolute, .opacity = picture.overlayOpacity(thumbnail) });
    const name_look = chips.look(window, .character_name, thumbnail.thumbnail_opacity);
    if (name_look.is_shown) try picture.text(context, key.indexed(3), name_look, SAMPLE_NAME, shown_size, scale, picture.readableScale(name_look, scale));
    if (picture.inactiveBorder(thumbnail)) |look| try picture.border(context, key.indexed(4), look, shown_size, scale);
    try stage.close(context);
}

fn tiles(window: *Window, context: *ui.Frame, key: ui.Key, comptime kind: std.meta.Tag(Mark), comptime field: []const u8, thumbnail: ThumbnailRef) !void {
    const Style = @FieldType(Mark, @tagName(kind));
    const values = comptime std.enums.values(Style);
    const names = comptime labels.enumLabels(Style);
    const group = Rect{ .key = key, .style = &style.mark_tiles };
    _ = try group.open(context);
    var start: usize = 0;
    while (start < values.len) : (start += TILES_PER_LINE) {
        const line = Rect{ .key = key.indexed(1).indexed(start), .style = &style.mark_tile_line };
        _ = try line.open(context);
        for (start..start + TILES_PER_LINE) |index| {
            const tile_key = key.indexed(2).indexed(index);
            // Keeps a short line's buttons as wide as a full one's.
            if (index >= values.len) {
                try context.e(Rect{ .key = tile_key, .style = &style.mark_tile_gap });
                continue;
            }
            const value = values[index];
            if (try tile(window, context, tile_key, @unionInit(Mark, @tagName(kind), value), names[index], value == thumbnail.get(field))) thumbnail.set(field, value);
        }
        try line.close(context);
    }
    try group.close(context);
}

/// Returns whether it was clicked.
fn tile(window: *Window, context: *ui.Frame, key: ui.Key, mark: Mark, name: []const u8, is_selected: bool) !bool {
    const is_none = switch (mark) {
        inline else => |value| value == .none,
    };
    const shown = lang.text(name);
    window.search.captureText(shown);
    const button = Button{ .key = key, .style = if (is_selected) &style.mark_tile_selected else &style.mark_tile };
    const response = try button.openResponse(context);
    try context.ui().setAccessibilityName(response.id, try window.widgets.rowAction(context, shown));
    if (is_none) {
        try widgets.boxedShownText(context, key.indexed(1), shown, &style.mark_tile_name_box, if (is_selected) &style.segment_label_selected else &style.segment_label);
    } else {
        const ink = color_convert.toArgb(if (is_selected) style.INK_DARK else style.TEXT_SECONDARY);
        try picture.mark(context, key.indexed(1), mark, ink, TILE_MARK_SIZE, .{});
    }
    try button.close(context);
    return response.clicked;
}
