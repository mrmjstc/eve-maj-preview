//! The Mouse tab's picture of Zoom on Hover: three thumbnails, and the zoomed copy of the middle one; main thread only.
const ui = @import("ui");
const geometry = @import("../../../../util/geometry.zig");
const zoom = @import("../../../../layout/zoom.zig");
const style = @import("../../style.zig");
const widgets = @import("../../widgets.zig");
const picture = @import("../thumbnails/picture.zig");
const window_mod = @import("../../window.zig");

const Rect = ui.component.Rect;
const Window = window_mod.Window;

const PICTURE_KEY: ui.Key = .str("knots.mouse.zoom.picture");
const HEIGHT: f32 = 196;
/// What's left clear at the picture's edges, as if they were the monitor's.
const MARGIN: f32 = 8;
/// The most room a thumbnail takes before it's zoomed.
const SMALL_ROOM = [2]f32{ 150, 84 };
/// SMALL_ROOM while zooming is off, in a picture only as tall as it needs.
const OFF_ROOM = [2]f32{ 120, 68 };
const OFF_HEIGHT: f32 = OFF_ROOM[1] + 2 * MARGIN;
/// Narrower thumbnails show too little, so a stronger zoom shrinks to fit instead, as it does on a monitor.
const SMALL_LEAST_WIDTH: f32 = 72;
/// The one in the middle is under the mouse.
const SAMPLE_NAMES = [_][]const u8{ "Pilot Bravo", "Pilot Alpha", "Pilot Charlie" };

pub fn show(window: *Window, context: *ui.Frame) !void {
    const ui_state = context.ui();
    const box = Rect{ .key = PICTURE_KEY, .style = &style.preview_strip };
    _ = try box.open(context);
    const height = if (window.session.profile().target.interaction.hover_zoom_enabled) HEIGHT else OFF_HEIGHT;
    const scene_style = try context.arena().create(ui.Style);
    scene_style.* = style.preview_strip_fill.with(.{ .height = .fixed(height) });
    const scene = Rect{ .key = PICTURE_KEY.indexed(1), .style = scene_style };
    _ = try ui_state.state.getOrCreate(.measured, ui_state.allocator, scene.key.hash());
    _ = try scene.open(context);
    const width = widgets.measuredBox(ui_state, scene.key).w();
    // Not laid out yet, so draw once more knowing the room there is.
    if (width > 0) try thumbnails(window, context, .{ width, height }) else context.requestRedraw();
    try scene.close(context);
    try box.close(context);
}

fn thumbnails(window: *Window, context: *ui.Frame, room: [2]f32) !void {
    const profile = window.session.profile().target;
    const thumbnail = &profile.thumbnail;
    const size = picture.sizeOf(thumbnail.width, thumbnail.height);
    const is_zooming = profile.interaction.hover_zoom_enabled;
    const zoom_factor = if (is_zooming) @as(f32, @floatFromInt(profile.interaction.hover_zoom_percent)) / 100 else 1;
    const scale = if (is_zooming) smallScale(size, zoom_factor, room) else picture.scaleToFit(size, OFF_ROOM);
    const small = picture.scaledSize(size, scale);
    const top = @round((room[1] - small[1]) / 2);
    const middle = @round((room[0] - small[0]) / 2);
    // Far enough apart to clear a copy zoomed from the middle, where there's room.
    const clear_gap = small[0] * (zoom_factor - 1) / 2 + 2 * MARGIN;
    const step = small[0] + @round(@min(clear_gap, (room[0] - 4 * MARGIN - 3 * small[0]) / 2));
    const lefts = [_]f32{ middle - step, middle, middle + step };
    for (lefts, SAMPLE_NAMES, 0..) |left, name, index| {
        const border = if (index == 1) picture.hoveredBorder(thumbnail) else picture.inactiveBorder(thumbnail);
        try placed(window, context, PICTURE_KEY.indexed(2).indexed(index), .{ left, top, left + small[0], top + small[1] }, name, border, scale);
    }
    if (!is_zooming) return;
    const base: geometry.Rect = .fromSized(.{ .left = @intFromFloat(lefts[1]), .top = @intFromFloat(top), .width = @intFromFloat(small[0]), .height = @intFromFloat(small[1]) });
    const monitor: geometry.Rect = .{ .left = MARGIN, .top = MARGIN, .right = @intFromFloat(room[0] - MARGIN), .bottom = @intFromFloat(room[1] - MARGIN) };
    const zoomed = zoom.zoomedRect(base, profile.interaction.hover_zoom_percent, profile.interaction.hover_zoom_anchor, monitor);
    const zoomed_box = [4]f32{ @floatFromInt(zoomed.left), @floatFromInt(zoomed.top), @floatFromInt(zoomed.right), @floatFromInt(zoomed.bottom) };
    try placed(window, context, PICTURE_KEY.indexed(3), zoomed_box, SAMPLE_NAMES[1], picture.hoveredBorder(thumbnail), scale);
}

/// Small enough that the zoomed copy has room whichever part of the thumbnail stays put.
/// `zoom_factor`: 2 for twice the size.
fn smallScale(size: [2]f32, zoom_factor: f32, room: [2]f32) f32 {
    // From the thumbnail's middle to the zoomed copy's furthest edge, in thumbnails.
    const reach = zoom_factor - 0.5;
    const fitted = [2]f32{ (room[0] / 2 - MARGIN) / reach, (room[1] / 2 - MARGIN) / reach };
    const largest = picture.scaleToFit(size, SMALL_ROOM);
    return @min(largest, @max(picture.scaleToFit(size, fitted), SMALL_LEAST_WIDTH / size[0]));
}

/// `box`: its left, top, right and bottom in the scene.
fn placed(window: *Window, context: *ui.Frame, key: ui.Key, box: [4]f32, name: []const u8, border: ?picture.Border, scale: f32) !void {
    const thumbnail = &window.session.profile().target.thumbnail;
    const size = [2]f32{ box[2] - box[0], box[3] - box[1] };
    const holder_style = try context.arena().create(ui.Style);
    holder_style.* = .{ .position = .absolute, .offset = .{ box[0], box[1] } };
    const holder = Rect{ .key = key, .style = holder_style };
    _ = try holder.open(context);
    const stage = try picture.open(window, context, key.indexed(1), size, picture.fillOf(thumbnail, window.session.profile().target.focusedBorderColor()), thumbnail.thumbnail_opacity);
    try picture.nameText(window, context, key.indexed(2), name, size, scale);
    if (border) |look| try picture.border(context, key.indexed(3), look, size, scale);
    try stage.close(context);
    try holder.close(context);
}
