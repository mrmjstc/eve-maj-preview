//! The Appearance tab's thumbnail preview, pinned above its sections, its texts dragged into place and clicked to edit; and the Text Overlays parts list and settings; main thread only.
const std = @import("std");
const ui = @import("ui");
const config = @import("../../../../config.zig");
const types = @import("../../../../config/types.zig");
const draw = @import("../../../../thumbnail/draw.zig");
const laser_glyphs = @import("../../../../activity/laser_glyphs.zig");
const pixel_buffer = @import("../../../../util/pixel_buffer.zig");
const style = @import("../../style.zig");
const widgets = @import("../../widgets.zig");
const color_convert = @import("../../color_convert.zig");
const chips = @import("chips.zig");
const panel_preview = @import("../panel_preview.zig");
const lang = @import("../../../../lang/lang.zig");
const window_mod = @import("../../window.zig");

const Rect = ui.component.Rect;
const Text = ui.component.Text;
const Button = ui.component.Button;
const Image = ui.component.Image;
const Tooltip = ui.component.Tooltip;
const Box = widgets.Box;
const measuredBox = widgets.measuredBox;
const Window = window_mod.Window;
const Corners = pixel_buffer.Corners;

/// The section holding the parts list, which text_overlays.zig opens.
pub const SECTION_TITLE = "Text Overlays";
const BENCH_KEY: ui.Key = .str("knots.stage.bench");
const PINNED_KEY: ui.Key = .str("knots.stage.pinned");
/// The pinned preview's tallest, so a big thumbnail shrinks rather than crowding out the settings under it.
const MAX_STAGE_HEIGHT: f32 = 180;
/// Within this many stage pixels a dragged chip locks flush to its anchor.
const SNAP_DISTANCE: f32 = 5;
const CLIENT_BACKGROUND = 0xFF2A3240;

const Drag = struct {
    index: usize,
    /// Where in the chip it was grabbed.
    grab: [2]f32,
    start: [2]f64,
    has_moved: bool = false,
    /// The chip's top-left on the stage while it's dragged.
    position: [2]f32,
};

const Drop = struct { anchor: types.TextPosition, offset: [2]i32 };

/// Reset each time the window opens.
pub const State = struct {
    drag: ?Drag = null,
};

/// Kept from one opening of the window to the next.
pub const Kept = struct {
    picker: panel_preview.Picker(chips.Part) = .{ .part_key = .str("knots.stage.chip"), .selected = .character_name, .settings_section = widgets.sectionKey(SECTION_TITLE) },
};

/// At the thumbnail's size, shrunk to fit the strip and MAX_STAGE_HEIGHT; pinned above the Appearance tab's scrolling sections.
pub fn showPinned(window: *Window, context: *ui.Frame) !void {
    const thumbnail = &window.session.profile().target.thumbnail;
    const width: f32 = @floatFromInt(@max(thumbnail.width, 1));
    const height: f32 = @floatFromInt(@max(thumbnail.height, 1));
    const arena = context.arena();
    const ui_state = context.ui();
    const card = Rect{ .key = PINNED_KEY.indexed(1), .style = &style.bench_section };
    _ = try card.open(context);
    var bench: panel_preview.Bench = try .open(context, PINNED_KEY);
    const room = bench.available_width;
    const frame_padding = comptime style.stage_frame.padding.?;
    const stage_room = room - frame_padding.left() - frame_padding.right();
    const width_scale = if (stage_room > 0 and width > stage_room) stage_room / width else 1;
    const scale = @min(width_scale, MAX_STAGE_HEIGHT / height);
    const stage_size = [2]f32{ @round(width * scale), @round(height * scale) };

    try bench.openStage(context, scale, &window.kept.stage.picker.shows_off);
    const frame = Rect{ .key = .src(@src()), .style = &style.stage_frame };
    _ = try frame.open(context);

    const stage_key: ui.Key = .str("knots.stage");
    _ = try ui_state.state.getOrCreate(.measured, ui_state.allocator, stage_key.hash());
    const stage_box = measuredBox(ui_state, stage_key);
    const opacity = @as(f32, @floatFromInt(thumbnail.thumbnail_opacity)) / 255.0;
    // Opaque, since the real fill ignores alpha.
    const background = if (thumbnail.show_live_preview) CLIENT_BACKGROUND else thumbnail.blankFill(window.session.profile().target.focusedBorderColor()) | 0xFF000000;
    const stage_style = try arena.create(ui.Style);
    stage_style.* = .{
        .width = .fixed(stage_size[0]),
        .height = .fixed(stage_size[1]),
        .background = .{ .color = scaleAlpha(background, opacity) },
        .overflow = .hidden,
    };
    const stage = Rect{ .key = stage_key, .style = stage_style };
    _ = try stage.open(context);
    if (thumbnail.show_live_preview) try stageBackground(window, context, stage_size, opacity);

    inline for (chips.CHIPS, 0..) |chip, index| {
        try showChip(window, context, chip, index, stage_box, stage_size, scale);
    }
    try focusedBorder(context, window.session.profile().target, stage_size);

    try stage.close(context);
    try frame.close(context);
    try bench.endStage(context);
    try bench.close(context);
    try card.close(context);
}

/// The parts list beside the selected text's settings, for the Text Overlays section under its switch.
pub fn showDesk(window: *Window, context: *ui.Frame) !void {
    var bench: panel_preview.Bench = try .open(context, BENCH_KEY);
    try bench.openDesk(context, &style.bench_desk_flush);
    try window.kept.stage.picker.partList(window, context, &partRows(window), partSwitch);
    try bench.openInspector(context);
    inline for (chips.CHIPS, 0..) |chip, index| {
        if (index == @backingInt(window.kept.stage.picker.selected)) try chips.showSettings(window, context, chip, index);
    }
    try bench.close(context);
}

/// Every text's row in the parts list, its dot in the text's colour.
fn partRows(window: *Window) [chips.CHIPS.len]panel_preview.Picker(chips.Part).Row {
    var part_rows: [chips.CHIPS.len]panel_preview.Picker(chips.Part).Row = undefined;
    inline for (chips.CHIPS, 0..) |chip, index| {
        const part: chips.Part = @fromBackingInt(index);
        const look = chips.look(window, chip);
        part_rows[index] = .{
            .part = part,
            .label = chip.label,
            .is_shown = look.off_switch == null,
            .color = look.color,
            .starts_group = part.startsGroup(),
        };
    }
    return part_rows;
}

fn partSwitch(window: *Window, context: *ui.Frame, part: chips.Part) !void {
    inline for (chips.CHIPS, 0..) |chip, index| {
        if (index == @backingInt(part)) try chips.showSwitch(window, context, chip);
    }
}

/// With its sample text and a tooltip saying how to use it; skipped while hidden, a dashed ghost while otherwise off.
fn showChip(window: *Window, context: *ui.Frame, comptime chip: chips.Chip, comptime index: usize, stage_box: Box, stage_size: [2]f32, scale: f32) !void {
    const ui_state = context.ui();
    const part: chips.Part = @fromBackingInt(index);
    const key = window.kept.stage.picker.keyOf(part);
    const id = key.hash();
    const look = chips.look(window, chip);
    const state = window.kept.stage.picker.stateOf(part, look.off_switch == null);
    if (state.isHidden()) return;
    _ = try ui_state.state.getOrCreate(.measured, ui_state.allocator, id);
    const box = measuredBox(ui_state, key);
    // First frame: not laid out yet, so draw once more with its real size.
    if (box.w() == 0) context.requestRedraw();
    const chip_size = [2]f32{ box.w(), box.h() };
    const range = chips.offsetRange(chip);

    const mouse = ui_state.input.mouse_pos;
    if (ui_state.leftPressed(id, .within)) {
        window.stage.drag = .{
            .index = index,
            .grab = .{ @as(f32, @floatCast(mouse[0])) - box.x(), @as(f32, @floatCast(mouse[1])) - box.y() },
            .start = mouse,
            .position = .{ box.x() - stage_box.x(), box.y() - stage_box.y() },
        };
    }

    var position = settledPosition(look, chip_size, stage_size, scale);
    if (window.stage.drag) |*drag| if (drag.index == index) {
        if (ui_state.input.mouseButton(.left).down) {
            if (@abs(mouse[0] - drag.start[0]) + @abs(mouse[1] - drag.start[1]) > widgets.DRAG_THRESHOLD) drag.has_moved = true;
            if (drag.has_moved) drag.position = dragTarget(mouse, drag.grab, stage_box, chip_size, stage_size, scale, range);
            position = drag.position;
        } else {
            // A drag only moves the chip, so it selects without scrolling the settings into view.
            if (drag.has_moved) {
                const drop = dropResult(drag.position, chip_size, stage_size, scale, range);
                chips.place(window, chip, drop.anchor, drop.offset[0], drop.offset[1]);
                position = drag.position;
                window.kept.stage.picker.select(context, part);
            } else {
                try window.kept.stage.picker.pick(window, context, part);
            }
            window.stage.drag = null;
            context.requestRedraw();
        }
    };

    const is_outlined = state.is_selected or state.is_lit;
    const is_shown = state.is_shown;
    const arena = context.arena();
    const trigger_style = try arena.create(ui.Style);
    trigger_style.* = style.overlay_text_trigger.with(.{ .offset = position });
    const tip = Tooltip{ .key = key.indexed(2), .content = try chips.tipText(arena, look.off_switch), .style = trigger_style, .parts = .{ .popup = &style.row_tooltip } };
    _ = try tip.open(context);
    const padding = [2]f32{ draw.TEXT_PADDING_X * scale, draw.TEXT_PADDING_Y * scale };
    const corner_radius = @min(@as(f32, @floatFromInt(look.background_corner_radius)) * scale, @min(chip_size[0], chip_size[1]) / 2);
    const chip_style = try arena.create(ui.Style);
    chip_style.* = style.overlay_text.with(.{
        .padding = .xy(padding[0], padding[1]),
        .radius = .{ .radius = chipRadius(draw.freeCorners(f32, position, chip_size, stage_size), corner_radius) },
        .background = if (is_shown) .{ .color = color_convert.fromArgb(look.background_color) } else .{ .color = style.CHIP_OFF_FILL },
        .border_color = if (is_outlined) .accent else .{ .color = .transparent },
        .direction = .column,
        // Lined up as the thumbnail lines up a text's lines.
        .@"align" = switch (draw.horizontalAlignOf(look.position)) {
            .left => .start,
            .center => .center,
            .right => .end,
        },
    });
    const button = Button{ .key = key, .style = chip_style };
    const response = try button.openResponse(context);
    try ui_state.setAccessibilityName(response.id, lang.text(chip.label));
    const is_hovered = response.hovered;
    if (is_hovered) ui_state.requestCursor(.move);
    const foreground: ui.Color.Input = if (is_shown) color_convert.solid(look.color) else .{ .color = style.TEXT };
    const text_style = try arena.create(ui.Style);
    text_style.* = .{
        .font = switch (look.font_weight) {
            .regular, .italic => style.FONT_REGULAR,
            .bold, .bold_italic => style.FONT_SEMIBOLD,
        },
        .font_size = .{ .px = @as(f32, @floatFromInt(look.font_size)) * scale },
        .foreground = foreground,
    };
    const content = if (look.shows_prefix) try std.mem.concat(arena, u8, &.{ chip.prefix orelse "", chip.sample }) else chip.sample;
    const line_style = try arena.create(ui.Style);
    line_style.* = .{ .direction = .row, .@"align" = .center, .gap = panel_preview.scaled(scale, laser_glyphs.TEXT_GAP) };
    const line = Rect{ .key = widgets.partKey(key, .line), .style = line_style };
    _ = try line.open(context);
    try context.e(Text{ .selectable = false, .key = widgets.partKey(key, .label), .content = content, .style = text_style });
    if (look.shows_lasers) try panel_preview.laserGlyphs(context, widgets.partKey(key, .lasers), panel_preview.SAMPLE_LASERS, look.font_size, scale, foreground, 1);
    try line.close(context);
    // Hover, light and selection draw the accent outline instead.
    if (!is_shown and !is_hovered and !is_outlined) try widgets.dashedOutline(context, widgets.partKey(key, .outline), chip_size, padding);
    try button.close(context);
    try tip.close(context);
}

/// `radius` on each of `free`'s corners and none on the rest, as draw.fillTextBackground rounds a text's background.
fn chipRadius(free: Corners, radius: f32) ui.Radius {
    var values: [4]f32 = @splat(0);
    // In knots' order, clockwise from the top left.
    for ([_]pixel_buffer.Corner{ .top_left, .top_right, .bottom_right, .bottom_left }, &values) |corner, *value| {
        if (free.contains(corner)) value.* = radius;
    }
    return .{ .value = values };
}

/// Where the settings put a chip, by the thumbnails' own rule with the offsets scaled.
fn settledPosition(look: chips.Look, chip_size: [2]f32, stage_size: [2]f32, scale: f32) [2]f32 {
    const offset = [2]f32{ @as(f32, @floatFromInt(look.offset_x)) * scale, @as(f32, @floatFromInt(look.offset_y)) * scale };
    return draw.placedOrigin(f32, look.position, chip_size, stage_size, offset);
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
fn dropResult(position: [2]f32, chip_size: [2]f32, stage_size: [2]f32, scale: f32, range: [2]f32) Drop {
    const zone = zoneFor(position, chip_size, stage_size);
    const anchor = draw.anchorOrigin(f32, zone, chip_size, stage_size);
    return .{
        .anchor = zone,
        .offset = .{
            @intFromFloat(@round(std.math.clamp((position[0] - anchor[0]) / scale, range[0], range[1]))),
            @intFromFloat(@round(std.math.clamp((position[1] - anchor[1]) / scale, range[0], range[1]))),
        },
    };
}

fn zoneFor(position: [2]f32, chip_size: [2]f32, stage_size: [2]f32) types.TextPosition {
    const centre = [2]f32{ position[0] + chip_size[0] / 2, position[1] + chip_size[1] / 2 };
    const column: u8 = if (centre[0] < stage_size[0] / 3) 0 else if (centre[0] < stage_size[0] * 2 / 3) 1 else 2;
    const row: u8 = if (centre[1] < stage_size[1] / 3) 0 else if (centre[1] < stage_size[1] * 2 / 3) 1 else 2;
    // TextPosition's tags run in reading order, three to a row.
    return @fromBackingInt(@intCast(row * 3 + column));
}

/// Covers the stage, centred and cropped by it.
fn stageBackground(window: *Window, context: *ui.Frame, stage_size: [2]f32, opacity: f32) !void {
    const image_style = try context.arena().create(ui.Style);
    const image_size = [2]f32{ @floatFromInt(window.images.size(.layout_preview)[0]), @floatFromInt(window.images.size(.layout_preview)[1]) };
    const cover = @max(stage_size[0] / image_size[0], stage_size[1] / image_size[1]);
    const size = [2]f32{ image_size[0] * cover, image_size[1] * cover };
    image_style.* = .{
        .position = .absolute,
        .offset = .{ (stage_size[0] - size[0]) / 2, (stage_size[1] - size[1]) / 2 },
        .width = .fixed(size[0]),
        .height = .fixed(size[1]),
        .opacity = opacity,
    };
    if (window.images.image(.layout_preview, .str("knots.stage.backdrop"), image_style)) |image| try context.e(image);
}

/// Drawn by the thumbnail's own border code at real size, then scaled with the stage.
fn focusedBorder(context: *ui.Frame, profile: *const config.Config, stage_size: [2]f32) !void {
    const thumbnail = &profile.thumbnail;
    if (!thumbnail.show_border_when_focused) return;
    const border_color = profile.focusedBorderColor();
    const width: usize = @intCast(@max(thumbnail.width, 1));
    const height: usize = @intCast(@max(thumbnail.height, 1));
    const pixels = try context.arena().alloc(u32, width * height);
    @memset(pixels, 0);
    draw.drawBorder(.{ .pixels = pixels.ptr, .width = width, .height = height }, thumbnail.border_width, border_color, thumbnail.border_style);

    const look = extern struct { width: u32, height: u32, border_width: u32, color: u32, style: u32 }{
        .width = @intCast(width),
        .height = @intCast(height),
        .border_width = thumbnail.border_width,
        .color = border_color,
        .style = @backingInt(thumbnail.border_style),
    };
    const image_style = try context.arena().create(ui.Style);
    image_style.* = .{
        .position = .absolute,
        .width = .fixed(stage_size[0]),
        .height = .fixed(stage_size[1]),
    };
    try context.e(Image{
        .key = .str("knots.stage.border"),
        .source = .{
            .pixels = .{
                .data = std.mem.sliceAsBytes(pixels),
                .width = look.width,
                .height = look.height,
                // 0xAARRGGBB words sit in memory as B, G, R, A.
                .format = .bgra8_srgb,
                .upload_policy = .versioned,
                .version = std.hash.Wyhash.hash(0, std.mem.asBytes(&look)),
            },
        },
        .style = image_style,
    });
}

fn scaleAlpha(argb: u32, alpha: f32) ui.Color {
    const base = @as(f32, @floatFromInt(argb >> 24)) / 255.0;
    const combined: u32 = @intFromFloat(@round(base * alpha * 255.0));
    return color_convert.fromArgb((argb & 0x00FFFFFF) | (combined << 24));
}

comptime {
    // zoneFor relies on TextPosition's reading order.
    std.debug.assert(@backingInt(types.TextPosition.top_left) == 0);
    std.debug.assert(@backingInt(types.TextPosition.center) == 4);
    std.debug.assert(@backingInt(types.TextPosition.bottom_right) == 8);
}
