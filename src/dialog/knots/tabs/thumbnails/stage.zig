//! The Thumbnails tab's scene: the thumbnail of the client you're in, whose texts are dragged and clicked to edit, beside small ones in the other states; main thread only.
const std = @import("std");
const ui = @import("ui");
const palette = @import("../../../../palette.zig");
const config = @import("../../../../config.zig");
const types = @import("../../../../config/types.zig");
const color_mod = @import("../../../../util/color.zig");
const draw = @import("../../../../thumbnail/draw.zig");
const trend_mark = @import("../../../../activity/trend_mark.zig");
const style = @import("../../style.zig");
const widgets = @import("../../widgets.zig");
const color_convert = @import("../../color_convert.zig");
const chips = @import("chips.zig");
const parts = @import("parts.zig");
const picture = @import("picture.zig");
const panel_preview = @import("../panel_preview.zig");
const preview_bench = @import("../preview_bench.zig");
const lang = @import("../../../../lang/lang.zig");
const window_mod = @import("../../window.zig");

const Rect = ui.component.Rect;
const Text = ui.component.Text;
const Button = ui.component.Button;
const Box = widgets.Box;
const measuredBox = widgets.measuredBox;
const Window = window_mod.Window;

const SCENE_KEY: ui.Key = .str("knots.scene");
const STAGE_KEY: ui.Key = .str("knots.stage");
const EXAMPLE_KEY: ui.Key = .str("knots.stage.example");
const EXAMPLE_WIDTH: f32 = 148;
/// Narrower examples show too little, so they're left out.
const EXAMPLE_LEAST_WIDTH: f32 = 90;
/// What the examples leave the main picture at the least.
const MAIN_LEAST_WIDTH: f32 = 200;
/// A text in a small picture is drawn at least this tall, to stay readable.
const LEAST_TEXT_SIZE: f32 = 10;
/// Within this many stage pixels a dragged chip locks flush to its anchor.
const SNAP_DISTANCE: f32 = 5;

/// A small thumbnail, in a state the main one isn't in.
const Example = enum {
    other,
    hovered,
    alert,

    /// English.
    fn caption(self: Example) []const u8 {
        return switch (self) {
            .other => "Another client",
            .hovered => "Under the mouse",
            .alert => "With an alert",
        };
    }

    fn characterName(self: Example) []const u8 {
        return switch (self) {
            .other => "Pilot Bravo",
            .hovered => "Pilot Delta",
            .alert => "Pilot Charlie",
        };
    }

    fn systemName(self: Example) []const u8 {
        return switch (self) {
            .other => chips.SAMPLE_SYSTEM,
            .hovered, .alert => "Tama",
        };
    }

    /// What a click on it picks.
    fn part(self: Example) parts.Part {
        return switch (self) {
            .other, .hovered => .borders,
            .alert => .alert,
        };
    }
};

const Drag = struct {
    part: chips.Part,
    /// Where in the chip it was grabbed.
    grab: [2]f32,
    start: [2]f64,
    has_moved: bool = false,
    /// The chip's top-left on the stage while it's dragged.
    position: [2]f32,
};

/// Reset each time the window opens.
pub const State = struct {
    drag: ?Drag = null,
};

/// The pictures' sizes in the room there is.
const Layout = struct {
    main: [2]f32,
    scale: f32,
    /// Null where there's no room for them.
    example: ?[2]f32,
    example_scale: f32,
};

/// The samples' unique colours, picked as the thumbnails would for these names; a fresh one each frame.
const SampleColors = struct {
    names: color_mod.AutoColors = .{},
    systems: color_mod.AutoColors = .{},
};

/// `room` is the scene's size, zero until it's laid out.
pub fn show(window: *Window, context: *ui.Frame, room: [2]f32) !void {
    if (room[1] <= 0) return;
    const profile = window.session.profile().target;
    const thumbnail = &profile.thumbnail;
    const examples = offeredExamples(window);
    const caption_height = try widgets.lineHeight(context, &style.preview_caption) + style.preview_captioned.gap.?;
    const size = [2]f32{ @floatFromInt(@max(thumbnail.width, 1)), @floatFromInt(@max(thumbnail.height, 1)) };
    const layout = fit(size, .{ room[0] - 2 * preview_bench.SCENE_MARGIN, room[1] - 2 * preview_bench.SCENE_MARGIN }, caption_height, examples.len);
    if (layout.main[0] < 1 or layout.main[1] < 1) return;

    var colors: SampleColors = .{};
    const row = Rect{ .key = SCENE_KEY, .style = &style.preview_pictures };
    _ = try row.open(context);
    try mainPicture(window, context, &layout, &colors);
    if (layout.example) |example_size| {
        const column = Rect{ .key = SCENE_KEY.indexed(1), .style = &style.preview_examples };
        _ = try column.open(context);
        for (examples) |example| try examplePicture(window, context, example, example_size, layout.example_scale, &colors);
        try column.close(context);
    }
    try row.close(context);
}

/// Simple Mode has no game alerts.
fn offeredExamples(window: *Window) []const Example {
    const all = std.enums.values(Example);
    return if (window.session.global().get("simple_mode")) all[0..2] else all;
}

/// The examples in a column beside the main picture, which takes the rest; `caption_height` is under each.
fn fit(size: [2]f32, room: [2]f32, caption_height: f32, example_count: usize) Layout {
    const count: f32 = @floatFromInt(example_count);
    const example_room = (room[1] - style.preview_examples.gap.? * (count - 1)) / count - caption_height;
    const example_scale = @min(EXAMPLE_WIDTH / size[0], example_room / size[1]);
    const example = scaledSize(size, example_scale);
    const beside = room[0] - example[0] - style.preview_pictures.gap.?;
    const has_examples = example[0] >= EXAMPLE_LEAST_WIDTH and beside >= MAIN_LEAST_WIDTH;
    const main_room = [2]f32{ if (has_examples) beside else room[0], room[1] - caption_height };
    const scale = @min(preview_bench.MAX_ENLARGEMENT, @min(main_room[0] / size[0], main_room[1] / size[1]));
    return .{ .main = scaledSize(size, scale), .scale = scale, .example = if (has_examples) example else null, .example_scale = example_scale };
}

fn scaledSize(size: [2]f32, scale: f32) [2]f32 {
    return .{ @round(size[0] * scale), @round(size[1] * scale) };
}

fn mainPicture(window: *Window, context: *ui.Frame, layout: *const Layout, colors: *SampleColors) !void {
    const arena = context.arena();
    const ui_state = context.ui();
    const profile = window.session.profile().target;
    const thumbnail = &profile.thumbnail;
    const picker = &window.kept.thumbnails.picker;
    const block = Rect{ .key = SCENE_KEY.indexed(2), .style = &style.preview_captioned };
    _ = try block.open(context);
    _ = try ui_state.state.getOrCreate(.measured, ui_state.allocator, STAGE_KEY.hash());
    const stage_box = measuredBox(ui_state, STAGE_KEY);
    const border_color = if (thumbnail.use_unique_character_border_colors) colors.names.colorFor(arena, chips.SAMPLE_NAME, &.{}) else profile.focusedBorderColor();
    const stage = try picture.open(window, context, STAGE_KEY, layout.main, fillOf(thumbnail, border_color), thumbnail.thumbnail_opacity);

    const button_style = try arena.create(ui.Style);
    button_style.* = style.preview_picture_button.with(.{ .width = .fixed(layout.main[0]), .height = .fixed(layout.main[1]) });
    const button = Button{ .key = picker.keyOf(.picture), .style = button_style };
    const response = try context.interact(button);
    try ui_state.setAccessibilityName(response.id, lang.text(parts.Part.label(.picture)));
    if (response.hovered) ui_state.requestCursor(.pointer);
    if (response.clicked) picker.select(context, .picture);

    inline for (comptime std.enums.values(chips.Part)) |part| {
        var look = chips.look(window, part, thumbnail.thumbnail_opacity);
        switch (part) {
            .character_name => look.color = sampleNameColor(arena, thumbnail, look.color, chips.SAMPLE_NAME, colors),
            .system_name => look.color = sampleSystemColor(arena, profile, look.color, chips.SAMPLE_SYSTEM, colors),
            .group_badge, .session_timer, .alert, .incoming_dps, .outgoing_dps, .mining_rate, .bounty_rate, .resource_usage, .ping => {},
        }
        if (parts.isOffered(window.session.global().target, .ofText(part))) {
            try showChip(window, context, part, look, stage_box, layout);
        } else if (look.is_shown and chips.CHIPS.get(part).chatlog_notice == null) {
            // Simple Mode reads no logs, so it shows none of the texts that need them.
            try fixedChip(window, context, part, look, layout);
        }
    }
    if (thumbnail.show_border_when_focused) try picture.border(context, SCENE_KEY.indexed(3), .{ .width = thumbnail.border_width, .style = thumbnail.border_style, .color = border_color, .opacity = overlayOpacity(thumbnail) }, layout.main, layout.scale);
    try stage.close(context);

    const percent: u32 = @intFromFloat(@round(layout.scale * 100));
    const shown_caption = lang.text("The client you're in");
    try context.e(Text{
        .selectable = false,
        .key = SCENE_KEY.indexed(4),
        .content = if (percent == 100) shown_caption else try arena.print("{s} \u{00B7} {d}%", .{ shown_caption, percent }),
        .style = &style.preview_caption,
    });
    try block.close(context);
}

fn examplePicture(window: *Window, context: *ui.Frame, example: Example, size: [2]f32, scale: f32, colors: *SampleColors) !void {
    const arena = context.arena();
    const ui_state = context.ui();
    const profile = window.session.profile().target;
    const thumbnail = &profile.thumbnail;
    const key = EXAMPLE_KEY.indexed(@backingInt(example));
    const button = Button{ .key = key, .style = &style.preview_example };
    const response = try button.openResponse(context);
    const caption = lang.text(example.caption());
    try ui_state.setAccessibilityName(response.id, caption);
    if (response.hovered) ui_state.requestCursor(.pointer);
    if (response.clicked) window.kept.thumbnails.picker.select(context, example.part());

    const own_border = if (thumbnail.use_unique_character_border_colors) colors.names.colorFor(arena, example.characterName(), &.{}) else profile.focusedBorderColor();
    const stage = try picture.open(window, context, key.indexed(1), size, fillOf(thumbnail, own_border), thumbnail.thumbnail_opacity);
    var name_look = chips.look(window, .character_name, thumbnail.thumbnail_opacity);
    if (name_look.is_shown) {
        name_look.color = sampleNameColor(arena, thumbnail, name_look.color, example.characterName(), colors);
        try picture.text(context, key.indexed(2), name_look, example.characterName(), size, scale, readableScale(name_look, scale));
    }
    var system_look = chips.look(window, .system_name, thumbnail.thumbnail_opacity);
    if (system_look.is_shown and !window.session.global().get("simple_mode")) {
        system_look.color = sampleSystemColor(arena, profile, system_look.color, example.systemName(), colors);
        try picture.text(context, key.indexed(3), system_look, example.systemName(), size, scale, readableScale(system_look, scale));
    }
    if (example == .alert) {
        var alert_look = chips.look(window, .alert, thumbnail.thumbnail_opacity);
        if (profile.notifications.alertFor(.warp_scrambled).text_color) |own_color| alert_look.color = (own_color & 0x00FFFFFF) | (alert_look.color & 0xFF000000);
        if (alert_look.is_shown) try picture.text(context, key.indexed(4), alert_look, lang.text("Warp Scrambled"), size, scale, readableScale(alert_look, scale));
    }
    if (exampleBorder(profile, example)) |look| try picture.border(context, key.indexed(5), look, size, scale);
    try stage.close(context);
    try context.e(Text{ .selectable = false, .key = key.indexed(6), .content = caption, .style = &style.preview_caption });
    try button.close(context);
}

/// Null for none.
fn exampleBorder(profile: *const config.Config, example: Example) ?picture.Border {
    const thumbnail = &profile.thumbnail;
    const opacity = overlayOpacity(thumbnail);
    const inactive: ?picture.Border = if (thumbnail.show_border_when_inactive) .{
        .width = thumbnail.inactive_border_width,
        .style = thumbnail.inactive_border_style,
        .color = thumbnail.inactive_border_color,
        .opacity = opacity,
    } else null;
    return switch (example) {
        .other => inactive,
        .hovered => if (thumbnail.show_border_when_hovered) .{
            .width = thumbnail.hover_border_width,
            .style = thumbnail.hover_border_style,
            .color = thumbnail.hover_border_color,
            .opacity = opacity,
        } else inactive,
        .alert => if (profile.notifications.enabled) .{
            .width = thumbnail.border_width,
            .style = thumbnail.border_style,
            .color = profile.notifications.alertFor(.warp_scrambled).border_color orelse palette.ERROR,
            .opacity = opacity,
        } else inactive,
    };
}

fn fillOf(thumbnail: *const config.Thumbnail, border_color: u32) picture.Fill {
    return if (thumbnail.show_live_preview) .live else .{ .blank = thumbnail.blankFill(border_color) };
}

/// The border fades with the texts, as one layer over the picture.
fn overlayOpacity(thumbnail: *const config.Thumbnail) f32 {
    return if (thumbnail.apply_opacity_to_overlay_texts) @as(f32, @floatFromInt(thumbnail.thumbnail_opacity)) / 255.0 else 1;
}

/// `color`, unless names have their own; keeps its alpha.
fn sampleNameColor(arena: std.mem.Allocator, thumbnail: *const config.Thumbnail, color: u32, name: []const u8, colors: *SampleColors) u32 {
    if (!thumbnail.character_name_text.uses_unique_colors) return color;
    return (colors.names.colorFor(arena, name, &.{}) & 0x00FFFFFF) | (color & 0xFF000000);
}

/// System Colors first, as on the thumbnails; keeps `color`'s alpha.
fn sampleSystemColor(arena: std.mem.Allocator, profile: *const config.Config, color: u32, name: []const u8, colors: *SampleColors) u32 {
    const own = profile.findSystemColor(name) orelse if (profile.thumbnail.system_name_text.uses_unique_colors) colors.systems.colorFor(arena, name, &.{}) else return color;
    return (own & 0x00FFFFFF) | (color & 0xFF000000);
}

fn readableScale(look: chips.Look, scale: f32) f32 {
    return @max(scale, LEAST_TEXT_SIZE / @as(f32, @floatFromInt(@max(look.font_size, 1))));
}

/// One of the main picture's texts, dragged to move it or clicked to pick it; one that's off is skipped, or a ghost while it's picked.
fn showChip(window: *Window, context: *ui.Frame, comptime text_part: chips.Part, look: chips.Look, stage_box: Box, layout: *const Layout) !void {
    const ui_state = context.ui();
    const picker = &window.kept.thumbnails.picker;
    const part: parts.Part = comptime .ofText(text_part);
    const state = picker.stateOf(part, look.is_shown);
    if (state.isHidden()) return;
    const stage_size = layout.main;
    const scale = layout.scale;
    const key = picker.keyOf(part);
    const id = key.hash();
    _ = try ui_state.state.getOrCreate(.measured, ui_state.allocator, id);
    const box = measuredBox(ui_state, key);
    // First frame: not laid out yet, so draw once more with its real size.
    if (box.w() == 0) context.requestRedraw();
    const chip_size = [2]f32{ box.w(), box.h() };
    const range = chips.offsetRange(text_part);

    const mouse = ui_state.input.mouse_pos;
    if (ui_state.leftPressed(id, .within)) {
        window.stage.drag = .{
            .part = text_part,
            .grab = .{ @as(f32, @floatCast(mouse[0])) - box.x(), @as(f32, @floatCast(mouse[1])) - box.y() },
            .start = mouse,
            .position = .{ box.x() - stage_box.x(), box.y() - stage_box.y() },
        };
    }

    var position = picture.textPosition(look, chip_size, stage_size, scale);
    if (window.stage.drag) |*drag| if (drag.part == text_part) {
        if (ui_state.input.mouseButton(.left).down) {
            if (@abs(mouse[0] - drag.start[0]) + @abs(mouse[1] - drag.start[1]) > widgets.DRAG_THRESHOLD) drag.has_moved = true;
            if (drag.has_moved) drag.position = dragTarget(mouse, drag.grab, stage_box, chip_size, stage_size, scale, range);
            position = drag.position;
        } else {
            if (drag.has_moved) {
                chips.place(window, text_part, dropResult(drag.position, chip_size, stage_size, scale, range));
                position = drag.position;
            }
            picker.select(context, part);
            window.stage.drag = null;
            context.requestRedraw();
        }
    };

    const is_outlined = state.is_selected or state.is_lit;
    const chip_style = try chipStyle(context.arena(), look, position, chip_size, layout);
    if (is_outlined) chip_style.border_color = .accent;
    if (!state.is_shown) chip_style.background = .{ .color = style.CHIP_OFF_FILL };
    const button = Button{ .key = key, .style = chip_style };
    const response = try button.openResponse(context);
    try ui_state.setAccessibilityName(response.id, lang.text(part.label()));
    if (response.hovered) ui_state.requestCursor(.move);
    try chipLines(window, context, text_part, key, look, scale, if (state.is_shown) color_convert.fromArgb(look.color) else style.TEXT);
    // Hover, light and selection draw the accent outline instead.
    if (!state.is_shown and !response.hovered and !is_outlined) try widgets.dashedOutline(context, widgets.partKey(key, .outline), chip_size, picture.textPadding(scale));
    try button.close(context);
}

/// A text with no settings in this mode, so it can't be moved or picked.
fn fixedChip(window: *Window, context: *ui.Frame, comptime text_part: chips.Part, look: chips.Look, layout: *const Layout) !void {
    const ui_state = context.ui();
    const key = window.kept.thumbnails.picker.keyOf(.ofText(text_part));
    _ = try ui_state.state.getOrCreate(.measured, ui_state.allocator, key.hash());
    const box = measuredBox(ui_state, key);
    if (box.w() == 0) context.requestRedraw();
    const size = [2]f32{ box.w(), box.h() };
    const chip = Rect{ .key = key, .style = try chipStyle(context.arena(), look, picture.textPosition(look, size, layout.main, layout.scale), size, layout) };
    _ = try chip.open(context);
    try chipLines(window, context, text_part, key, look, layout.scale, color_convert.fromArgb(look.color));
    try chip.close(context);
}

fn chipStyle(arena: std.mem.Allocator, look: chips.Look, position: [2]f32, size: [2]f32, layout: *const Layout) !*ui.Style {
    const padding = picture.textPadding(layout.scale);
    const chip_style = try arena.create(ui.Style);
    chip_style.* = style.overlay_text.with(.{
        .offset = position,
        .padding = .xy(padding[0], padding[1]),
        .radius = picture.textRadius(look, position, size, layout.main, layout.scale),
        .background = .{ .color = color_convert.fromArgb(look.background_color) },
        .direction = .column,
        // Lined up as the thumbnail lines up a text's lines.
        .@"align" = switch (draw.horizontalAlignOf(look.position)) {
            .left => .start,
            .center => .center,
            .right => .end,
        },
    });
    return chip_style;
}

/// What the text says, its trend's mark after the first line.
fn chipLines(window: *Window, context: *ui.Frame, comptime text_part: chips.Part, key: ui.Key, look: chips.Look, scale: f32, color: ui.Color) !void {
    const arena = context.arena();
    const line_style = try arena.create(ui.Style);
    line_style.* = .{ .direction = .row, .@"align" = .center, .gap = panel_preview.scaled(scale, trend_mark.TEXT_GAP) };
    const text_style = try picture.textStyle(arena, look, scale, color);
    for (try chips.sampleLines(window, arena, text_part), 0..) |content, index| {
        const line = Rect{ .key = widgets.partKey(key, .line).indexed(index), .style = line_style };
        _ = try line.open(context);
        try context.e(Text{ .selectable = false, .key = widgets.partKey(key, .label).indexed(index), .content = content, .style = text_style });
        if (index == 0 and look.shows_trend) try panel_preview.trendMark(context, widgets.partKey(key, .trend_mark), @as(f32, @floatFromInt(look.font_size)) * scale, color.value[3]);
        try line.close(context);
    }
}

/// Snapped flush to the nearest anchor when close, and held within the offset range.
fn dragTarget(mouse: [2]f64, grab: [2]f32, stage_box: Box, chip_size: [2]f32, stage_size: [2]f32, scale: f32, range: [2]f32) [2]f32 {
    const max = [2]f32{ @max(0, stage_size[0] - chip_size[0]), @max(0, stage_size[1] - chip_size[1]) };
    var raw_position = [2]f32{
        std.math.clamp(@as(f32, @floatCast(mouse[0])) - stage_box.x() - grab[0], 0, max[0]),
        std.math.clamp(@as(f32, @floatCast(mouse[1])) - stage_box.y() - grab[1], 0, max[1]),
    };
    const anchor = draw.anchorOrigin(f32, zoneFor(raw_position, chip_size, stage_size), chip_size, stage_size);
    if (std.math.hypot(raw_position[0] - anchor[0], raw_position[1] - anchor[1]) < SNAP_DISTANCE) raw_position = anchor;
    return .{
        std.math.clamp(raw_position[0], @max(0, anchor[0] + range[0] * scale), @min(max[0], anchor[0] + range[1] * scale)),
        std.math.clamp(raw_position[1], @max(0, anchor[1] + range[0] * scale), @min(max[1], anchor[1] + range[1] * scale)),
    };
}

/// The anchor is the third the chip's centre lands in; offsets are the rest, in real pixels.
fn dropResult(position: [2]f32, chip_size: [2]f32, stage_size: [2]f32, scale: f32, range: [2]f32) chips.TextPlacement {
    const zone = zoneFor(position, chip_size, stage_size);
    const anchor = draw.anchorOrigin(f32, zone, chip_size, stage_size);
    return .{
        .position = zone,
        .offset_x = @intFromFloat(@round(std.math.clamp((position[0] - anchor[0]) / scale, range[0], range[1]))),
        .offset_y = @intFromFloat(@round(std.math.clamp((position[1] - anchor[1]) / scale, range[0], range[1]))),
    };
}

fn zoneFor(position: [2]f32, chip_size: [2]f32, stage_size: [2]f32) types.TextPosition {
    const centre = [2]f32{ position[0] + chip_size[0] / 2, position[1] + chip_size[1] / 2 };
    const column: u8 = if (centre[0] < stage_size[0] / 3) 0 else if (centre[0] < stage_size[0] * 2 / 3) 1 else 2;
    const row: u8 = if (centre[1] < stage_size[1] / 3) 0 else if (centre[1] < stage_size[1] * 2 / 3) 1 else 2;
    // TextPosition's tags run in reading order, three to a row.
    return @fromBackingInt(@intCast(row * 3 + column));
}

comptime {
    // zoneFor relies on TextPosition's reading order.
    std.debug.assert(@backingInt(types.TextPosition.top_left) == 0);
    std.debug.assert(@backingInt(types.TextPosition.center) == 4);
    std.debug.assert(@backingInt(types.TextPosition.bottom_right) == 8);
}
