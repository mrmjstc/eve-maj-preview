//! The Texts page's preview: the thumbnail of the client you're in, whose texts are dragged to move them and clicked to pick them; main thread only.
const std = @import("std");
const ui = @import("ui");
const types = @import("../../../../config/types.zig");
const draw = @import("../../../../thumbnail/draw.zig");
const style = @import("../../style.zig");
const widgets = @import("../../widgets.zig");
const color_convert = @import("../../color_convert.zig");
const chips = @import("chips.zig");
const picture = @import("picture.zig");
const sample_text = @import("sample_text.zig");
const preview_scene = @import("../preview_scene.zig");
const lang = @import("../../../../lang/lang.zig");
const window_mod = @import("../../window.zig");

const Button = ui.component.Button;
const Box = widgets.Box;
const measuredBox = widgets.measuredBox;
const Window = window_mod.Window;

const STAGE_KEY: ui.Key = .str("knots.stage");
const CHIP_KEY: ui.Key = .str("knots.stage.chip");
/// Within this many stage pixels a dragged chip locks flush to its anchor.
const SNAP_DISTANCE: f32 = 5;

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
    /// Outlined while its row in the list is hovered.
    lit: ?chips.Part = null,
};

pub fn show(window: *Window, context: *ui.Frame, scene: *const preview_scene.Scene) !void {
    const arena = context.arena();
    const ui_state = context.ui();
    const profile = window.session.profile().target;
    const thumbnail = &profile.thumbnail;
    const size = picture.sizeOf(thumbnail.width, thumbnail.height);
    const scale = scene.scaleFor(size);
    const main: sample_text.Picture = .{ .size = picture.scaledSize(size, scale), .scale = scale };
    if (main.size[0] < 1 or main.size[1] < 1) return;

    var colors: sample_text.Colors = .{};
    const border_color = colors.ofBorder(arena, profile, chips.SAMPLE_NAME);
    _ = try ui_state.state.getOrCreate(.measured, ui_state.allocator, STAGE_KEY.hash());
    const stage_box = measuredBox(ui_state, STAGE_KEY);
    const stage = try picture.open(window, context, STAGE_KEY, main.size, picture.fillOf(thumbnail, border_color), thumbnail.thumbnail_opacity);
    inline for (comptime std.enums.values(chips.Part)) |part| {
        try showChip(window, context, part, sample_text.mainLook(window, arena, part, &colors), stage_box, main);
    }
    if (thumbnail.show_border_when_focused) try picture.border(context, STAGE_KEY.indexed(2), .{ .width = thumbnail.border_width, .style = thumbnail.border_style, .color = border_color, .opacity = picture.overlayOpacity(thumbnail) }, main.size, scale);
    try stage.close(context);
}

/// Dragged to move the text or clicked to pick it; one that's off is skipped, or a ghost while it's picked.
fn showChip(window: *Window, context: *ui.Frame, comptime part: chips.Part, look: chips.Look, stage_box: Box, main: sample_text.Picture) !void {
    const ui_state = context.ui();
    const kept = &window.kept.thumbnail_texts;
    const is_selected = kept.selected == part;
    if (!look.is_shown and !is_selected) return;
    const key = CHIP_KEY.indexed(@backingInt(part));
    const id = key.hash();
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

    var position = picture.textPosition(look, chip_size, main.size, main.scale);
    if (window.stage.drag) |*drag| if (drag.part == part) {
        if (ui_state.input.mouseButton(.left).down) {
            if (@abs(mouse[0] - drag.start[0]) + @abs(mouse[1] - drag.start[1]) > widgets.DRAG_THRESHOLD) drag.has_moved = true;
            if (drag.has_moved) drag.position = dragTarget(mouse, drag.grab, stage_box, chip_size, main.size, main.scale, range);
            position = drag.position;
        } else {
            if (drag.has_moved) {
                chips.place(window, part, dropResult(drag.position, chip_size, main.size, main.scale, range));
                position = drag.position;
            }
            kept.select(context, part);
            window.stage.drag = null;
            context.requestRedraw();
        }
    };

    const is_outlined = is_selected or window.stage.lit == part;
    const chip_style = try sample_text.boxStyle(context.arena(), look, position, chip_size, main);
    if (is_outlined) chip_style.border_color = .accent;
    if (!look.is_shown) chip_style.background = .{ .color = style.CHIP_OFF_FILL };
    const button = Button{ .key = key, .style = chip_style };
    const response = try button.openResponse(context);
    try ui_state.setAccessibilityName(response.id, lang.text(comptime chips.CHIPS.get(part).label));
    if (response.hovered) ui_state.requestCursor(.move);
    try sample_text.lines(window, context, key, part, look, main.scale, if (look.is_shown) color_convert.fromArgb(look.color) else style.TEXT);
    // Hover, light and selection draw the accent outline instead.
    if (!look.is_shown and !response.hovered and !is_outlined) try widgets.dashedOutline(context, widgets.partKey(key, .outline), chip_size, picture.textPadding(main.scale));
    try button.close(context);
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

/// Anchored to the third of the thumbnail the chip's centre is in, with offsets from there in real pixels.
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
    const center = [2]f32{ position[0] + chip_size[0] / 2, position[1] + chip_size[1] / 2 };
    const column: u8 = if (center[0] < stage_size[0] / 3) 0 else if (center[0] < stage_size[0] * 2 / 3) 1 else 2;
    const row: u8 = if (center[1] < stage_size[1] / 3) 0 else if (center[1] < stage_size[1] * 2 / 3) 1 else 2;
    // TextPosition's tags run in reading order, three to a row.
    return @fromBackingInt(@intCast(row * 3 + column));
}

comptime {
    // zoneFor relies on TextPosition's reading order.
    std.debug.assert(@backingInt(types.TextPosition.top_left) == 0);
    std.debug.assert(@backingInt(types.TextPosition.center) == 4);
    std.debug.assert(@backingInt(types.TextPosition.bottom_right) == 8);
}
