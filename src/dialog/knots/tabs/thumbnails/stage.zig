//! The pinned thumbnail preview, whose texts are dragged and clicked to edit, and the Text Overlays parts list and settings; main thread only.
const std = @import("std");
const ui = @import("ui");
const types = @import("../../../../config/types.zig");
const draw = @import("../../../../thumbnail/draw.zig");
const trend_mark = @import("../../../../activity/trend_mark.zig");
const style = @import("../../style.zig");
const widgets = @import("../../widgets.zig");
const color_convert = @import("../../color_convert.zig");
const chips = @import("chips.zig");
const picture = @import("picture.zig");
const panel_preview = @import("../panel_preview.zig");
const lang = @import("../../../../lang/lang.zig");
const window_mod = @import("../../window.zig");

const Rect = ui.component.Rect;
const Text = ui.component.Text;
const Button = ui.component.Button;
const Tooltip = ui.component.Tooltip;
const Box = widgets.Box;
const measuredBox = widgets.measuredBox;
const Window = window_mod.Window;

/// The section holding the parts list, which text_overlays.zig opens.
pub const SECTION_TITLE = "Text Overlays";
const BENCH_KEY: ui.Key = .str("knots.stage.bench");
const PINNED_KEY: ui.Key = .str("knots.stage.pinned");
/// The pinned preview's tallest, so a big thumbnail shrinks rather than crowding out the settings under it.
const MAX_STAGE_HEIGHT: f32 = 180;
/// Within this many stage pixels a dragged chip locks flush to its anchor.
const SNAP_DISTANCE: f32 = 5;
const PART_COUNT = std.enums.values(chips.Part).len;

const Drag = struct {
    part: chips.Part,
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
    const border_color = window.session.profile().target.focusedBorderColor();
    const fill: picture.Fill = if (thumbnail.show_live_preview) .live else .{ .blank = thumbnail.blankFill(border_color) };
    const stage = try picture.open(window, context, stage_key, stage_size, fill, thumbnail.thumbnail_opacity);

    inline for (comptime std.enums.values(chips.Part)) |part| try showChip(window, context, part, stage_box, stage_size, scale);
    if (thumbnail.show_border_when_focused) try picture.border(context, .str("knots.stage.border"), thumbnail, .{ thumbnail.width, thumbnail.height }, stage_size, border_color);

    try stage.close(context);
    try frame.close(context);
    try bench.endStage(context);
    try bench.close(context);
    try card.close(context);
}

/// The parts list beside the selected text's settings, for the Text Overlays section under its switch.
pub fn showDesk(window: *Window, context: *ui.Frame) !void {
    var bench: panel_preview.Bench = try .open(context, BENCH_KEY);
    const part_rows = partRows(window);
    try bench.openDesk(context, &style.bench_desk_flush, try panel_preview.Picker(chips.Part).listWidth(context, &part_rows));
    try window.kept.stage.picker.partList(window, context, &part_rows, partSwitch);
    chips.captureSettings(window);
    try bench.openInspector(context);
    switch (window.kept.stage.picker.selected) {
        inline else => |part| try chips.showSettings(window, context, part),
    }
    try bench.close(context);
}

/// Every text's row in the parts list, its dot in the text's colour.
fn partRows(window: *Window) [PART_COUNT]panel_preview.Picker(chips.Part).Row {
    var part_rows: [PART_COUNT]panel_preview.Picker(chips.Part).Row = undefined;
    inline for (comptime std.enums.values(chips.Part), &part_rows) |part, *row| {
        const look = chips.look(window, part);
        row.* = .{
            .part = part,
            .label = chips.CHIPS.get(part).label,
            .is_shown = look.off_switch == null,
            .color = look.color,
            .starts_group = part.startsGroup(),
        };
    }
    return part_rows;
}

fn partSwitch(window: *Window, context: *ui.Frame, part: chips.Part) !void {
    switch (part) {
        inline else => |known| try chips.showSwitch(window, context, known),
    }
}

/// With its sample text and a tooltip saying how to use it; one that's off is skipped, or a ghost while it's selected or Show Off is on.
fn showChip(window: *Window, context: *ui.Frame, comptime part: chips.Part, stage_box: Box, stage_size: [2]f32, scale: f32) !void {
    const ui_state = context.ui();
    const chip = comptime chips.CHIPS.get(part);
    const key = window.kept.stage.picker.keyOf(part);
    const id = key.hash();
    const look = chips.look(window, part);
    const state = window.kept.stage.picker.stateOf(part, look.off_switch == null);
    if (state.isHidden()) return;
    _ = try ui_state.state.getOrCreate(.measured, ui_state.allocator, id);
    const box = measuredBox(ui_state, key);
    // First frame: not laid out yet, so draw once more with its real size.
    if (box.w() == 0) context.requestRedraw();
    const chip_size = [2]f32{ box.w(), box.h() };
    const range = chips.offsetRange(part);

    const mouse = ui_state.input.mouse_pos;
    if (ui_state.leftPressed(id, .within)) {
        window.stage.drag = .{
            .part = part,
            .grab = .{ @as(f32, @floatCast(mouse[0])) - box.x(), @as(f32, @floatCast(mouse[1])) - box.y() },
            .start = mouse,
            .position = .{ box.x() - stage_box.x(), box.y() - stage_box.y() },
        };
    }

    var position = picture.textPosition(look, chip_size, stage_size, scale);
    if (window.stage.drag) |*drag| if (drag.part == part) {
        if (ui_state.input.mouseButton(.left).down) {
            if (@abs(mouse[0] - drag.start[0]) + @abs(mouse[1] - drag.start[1]) > widgets.DRAG_THRESHOLD) drag.has_moved = true;
            if (drag.has_moved) drag.position = dragTarget(mouse, drag.grab, stage_box, chip_size, stage_size, scale, range);
            position = drag.position;
        } else {
            // A drag only moves the chip, so it selects without scrolling the settings into view.
            if (drag.has_moved) {
                const drop = dropResult(drag.position, chip_size, stage_size, scale, range);
                chips.place(window, part, drop.anchor, drop.offset[0], drop.offset[1]);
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
    const padding = picture.textPadding(scale);
    const chip_style = try arena.create(ui.Style);
    chip_style.* = style.overlay_text.with(.{
        .padding = .xy(padding[0], padding[1]),
        .radius = picture.textRadius(look, position, chip_size, stage_size, scale),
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
    const foreground: ui.Color = if (is_shown) color_convert.solid(look.color).color else style.TEXT;
    const font_size = @as(f32, @floatFromInt(look.font_size)) * scale;
    const line_style = try arena.create(ui.Style);
    line_style.* = .{ .direction = .row, .@"align" = .center, .gap = panel_preview.scaled(scale, trend_mark.TEXT_GAP) };
    const line = Rect{ .key = widgets.partKey(key, .line), .style = line_style };
    _ = try line.open(context);
    try context.e(Text{ .selectable = false, .key = widgets.partKey(key, .label), .content = try chips.sampleText(window, arena, part), .style = try picture.textStyle(arena, look, scale, foreground) });
    if (look.shows_trend) try panel_preview.trendMark(context, widgets.partKey(key, .trend_mark), font_size, 1);
    try line.close(context);
    // Hover, light and selection draw the accent outline instead.
    if (!is_shown and !is_hovered and !is_outlined) try widgets.dashedOutline(context, widgets.partKey(key, .outline), chip_size, padding);
    try button.close(context);
    try tip.close(context);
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

comptime {
    // zoneFor relies on TextPosition's reading order.
    std.debug.assert(@backingInt(types.TextPosition.top_left) == 0);
    std.debug.assert(@backingInt(types.TextPosition.center) == 4);
    std.debug.assert(@backingInt(types.TextPosition.bottom_right) == 8);
}
