//! A thumbnail's texts as the Thumbnails tab's pictures draw them: what each says, in which colour and where; main thread only.
const std = @import("std");
const ui = @import("ui");
const config = @import("../../../../config.zig");
const color_mod = @import("../../../../util/color.zig");
const draw = @import("../../../../thumbnail/draw.zig");
const trend_mark = @import("../../../../activity/trend_mark.zig");
const style = @import("../../style.zig");
const widgets = @import("../../widgets.zig");
const color_convert = @import("../../color_convert.zig");
const chips = @import("chips.zig");
const picture = @import("picture.zig");
const panel_preview = @import("../panel_preview.zig");
const window_mod = @import("../../window.zig");

const Rect = ui.component.Rect;
const Text = ui.component.Text;
const Window = window_mod.Window;

/// The samples' unique colours, picked as the thumbnails would for these names; a fresh one each frame.
pub const Colors = struct {
    names: color_mod.AutoColors = .{},
    systems: color_mod.AutoColors = .{},

    /// `color`, unless names have their own; keeps its alpha.
    pub fn ofName(self: *Colors, arena: std.mem.Allocator, thumbnail: *const config.Thumbnail, color: u32, name: []const u8) u32 {
        if (!thumbnail.character_name_text.uses_unique_colors) return color;
        return color_mod.withRgb(color, self.names.colorFor(arena, name, &.{}));
    }

    /// The focused border of the character called `name`.
    pub fn ofBorder(self: *Colors, arena: std.mem.Allocator, profile: *const config.Config, name: []const u8) u32 {
        return if (profile.thumbnail.use_unique_character_border_colors) self.names.colorFor(arena, name, &.{}) else profile.focusedBorderColor();
    }
};

/// The picture the texts are on.
pub const Picture = struct { size: [2]f32, scale: f32 };

/// chips.look on the picture of the client you're in, with its name's and system's own colours.
pub fn mainLook(window: *Window, arena: std.mem.Allocator, comptime part: chips.Part, colors: *Colors) chips.Look {
    const profile = window.session.profile().target;
    const thumbnail = &profile.thumbnail;
    var look = chips.look(window, part, thumbnail.thumbnail_opacity);
    switch (part) {
        .character_name => look.color = colors.ofName(arena, thumbnail, look.color, chips.SAMPLE_NAME),
        .system_name => look.color = picture.systemColor(arena, profile, look.color, chips.SAMPLE_SYSTEM, &colors.systems),
        .group_badge, .session_timer, .alert, .incoming_dps, .outgoing_dps, .mining_rate, .bounty_rate, .resource_usage, .ping => {},
    }
    return look;
}

/// Where its settings put it, unmoved by the mouse; last frame's size places it.
pub fn show(window: *Window, context: *ui.Frame, key: ui.Key, comptime part: chips.Part, look: chips.Look, on: Picture) !void {
    const ui_state = context.ui();
    _ = try ui_state.state.getOrCreate(.measured, ui_state.allocator, key.hash());
    const box = widgets.measuredBox(ui_state, key);
    // First frame: not laid out yet, so draw once more with its real size.
    if (box.w() == 0) context.requestRedraw();
    const size = [2]f32{ box.w(), box.h() };
    const chip = Rect{ .key = key, .style = try boxStyle(context.arena(), look, picture.textPosition(look, size, on.size, on.scale), size, on) };
    _ = try chip.open(context);
    try lines(window, context, key, part, look, on.scale, color_convert.fromArgb(look.color));
    try chip.close(context);
}

/// The text's background at `position`, lining its lines up as the thumbnail does.
pub fn boxStyle(arena: std.mem.Allocator, look: chips.Look, position: [2]f32, size: [2]f32, on: Picture) !*ui.Style {
    const padding = picture.textPadding(on.scale);
    const box_style = try arena.create(ui.Style);
    box_style.* = style.overlay_text.with(.{
        .offset = position,
        .padding = .xy(padding[0], padding[1]),
        .radius = picture.textRadius(look, position, size, on.size, on.scale),
        .background = .{ .color = color_convert.fromArgb(look.background_color) },
        .direction = .column,
        .@"align" = switch (draw.horizontalAlignOf(look.position)) {
            .left => .start,
            .center => .center,
            .right => .end,
        },
    });
    return box_style;
}

/// What the text says, its trend's mark after the first line.
pub fn lines(window: *Window, context: *ui.Frame, key: ui.Key, comptime part: chips.Part, look: chips.Look, scale: f32, color: ui.Color) !void {
    const arena = context.arena();
    const line_style = try arena.create(ui.Style);
    line_style.* = .{ .direction = .row, .@"align" = .center, .gap = panel_preview.scaled(scale, trend_mark.TEXT_GAP) };
    const text_style = try picture.textStyle(arena, look, scale, color);
    for (try chips.sampleLines(window, arena, part), 0..) |content, index| {
        const line = Rect{ .key = widgets.partKey(key, .line).indexed(index), .style = line_style };
        _ = try line.open(context);
        try context.e(Text{ .selectable = false, .key = widgets.partKey(key, .label).indexed(index), .content = content, .style = text_style });
        if (index == 0 and look.shows_trend) try panel_preview.trendMark(context, widgets.partKey(key, .trend_mark), @as(f32, @floatFromInt(look.font_size)) * scale, color.value[3]);
        try line.close(context);
    }
}
