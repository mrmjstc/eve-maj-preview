//! The Placement tab's scene: the desktop in miniature, whose spaces are clicked to pick them and dragged to move or resize them; main thread only.
const std = @import("std");
const ui = @import("ui");
const geometry = @import("../../../../util/geometry.zig");
const config = @import("../../../../config.zig");
const layout_placement = @import("../../../../layout/placement.zig");
const monitors = @import("../../../../layout/monitors.zig");
const spaces = @import("../../../../layout/spaces.zig");
const region_math = @import("../../../tools/region_math.zig");
const region_mod = @import("../../region.zig");
const style = @import("../../style.zig");
const widgets = @import("../../widgets.zig");
const color_convert = @import("../../color_convert.zig");
const screen_map = @import("../../screen_map.zig");
const screen_math = @import("../../screen_math.zig");
const space_hues = @import("../../space_hues.zig");
const desktop_picture = @import("../desktop_picture.zig");
const preview_bench = @import("../preview_bench.zig");
const parts = @import("parts.zig");
const lang = @import("../../../../lang/lang.zig");
const window_mod = @import("../../window.zig");

const Box = screen_math.Box;
// knots doesn't export it by name.
const CursorShape = @FieldType(ui.UI, "cursor_shape");
const Layout = parts.Layout;
const Part = parts.Part;
const Rect = geometry.Rect;
const ScreenMap = screen_map.ScreenMap;
const Spot = desktop_picture.Spot;
const Window = window_mod.Window;

const MAP_KEY: ui.Key = .str("knots.placement.screen");
/// How faded a switched-off space is, in the list and on the picture alike.
pub const DISABLED_SPACE_ALPHA = 0.35;
/// The next thumbnails shown lining up from the Start Position.
const NEW_SPOT_COUNT = 3;
/// A dragged edge catches another this near, in the picture's pixels.
const SNAP_DISTANCE: f32 = 5;
/// The least a region is dragged down to, in desktop pixels.
const MIN_LENGTH = 40;

/// A space's region while it's being dragged on the picture.
const RegionDrag = struct {
    space_id: u32,
    handle: region_math.Handle,
    /// The mouse as it was pressed.
    start: [2]f64,
    /// The region then, so the steps of a long drag don't add up their rounding.
    region: Rect,
    has_moved: bool = false,
};

/// Reset each time the window opens.
pub const State = struct {
    drag: ?RegionDrag = null,
    /// The space whose row in the list is under the cursor.
    lit_space_id: ?u32 = null,
};

/// What a press on the picture picks.
const Hit = union(enum) {
    space: struct { index: usize, handle: region_math.Handle },
    part: Part,
};

/// The desktop's contents for one frame, in the order they're drawn.
const Scene = struct {
    layout: Layout,
    /// Empty unless spaces place the thumbnails.
    items: []const config.ThumbnailSpace,
    /// Indexed like `items`.
    space_spots: []const []const Spot,
    hand_placed: []const Spot,
};

pub fn show(window: *Window, context: *ui.Frame, bench: *const preview_bench.Bench, layout: Layout) !void {
    const margins = 2 * preview_bench.SCENE_MARGIN;
    // Not laid out yet.
    if (bench.room[0] <= margins or bench.room[1] <= margins) return;
    var map: ScreenMap = try .initIn(context, MAP_KEY, .{ bench.room[0] - margins, bench.room[1] - margins });
    try followMouse(window, context, &map, try sceneOf(window, context.arena(), layout));
    // Read again, as a drag has just moved a region.
    const scene = try sceneOf(window, context.arena(), layout);

    const picker = &window.kept.placement.picker;
    try desktop_picture.addPanels(window, context, &map, if (isOutlined(picker, .panel_snapping)) accent(context) else style.MUTED.value);
    for (scene.hand_placed) |spot| try addThumbnail(context, &map, spot, layout == .hand and isOutlined(picker, .dragging));
    switch (layout) {
        .hand => if (isOutlined(picker, .new_thumbnails)) try addNewSpots(window, context, &map, scene.hand_placed),
        .spaces => try addSpaces(window, context, &map, &scene),
        .panels_only => {},
    }
    try map.show(context, true);
}

/// Shows the settings of the space with this id.
pub fn pickSpace(window: *Window, context: *ui.Frame, space_id: u32) void {
    const kept = &window.kept.placement;
    if (kept.space_id != space_id) context.requestRedraw();
    kept.space_id = space_id;
    kept.picker.select(context, .space);
}

fn sceneOf(window: *Window, arena: std.mem.Allocator, layout: Layout) !Scene {
    const profile = window.session.profile().target;
    const places_spaces = layout == .spaces;
    const running_names = try desktop_picture.runningNames(window, arena);
    const shows_running = running_names.len > 0;
    return .{
        .layout = layout,
        .items = if (places_spaces) profile.thumbnail_spaces.items else &.{},
        .space_spots = if (places_spaces) (try desktop_picture.SpaceSpots.init(window, arena, if (shows_running) running_names else try knownNames(profile, arena), shows_running)).lists else &.{},
        .hand_placed = if (layout == .panels_only) &.{} else try desktop_picture.handPlaced(window, arena),
    };
}

/// Every character the profile knows, to fill the spaces with while no client is open.
fn knownNames(profile: *const config.Config, arena: std.mem.Allocator) ![]const []const u8 {
    var names: std.array_hash_map.String(void) = .empty;
    for (profile.characters.items) |character| try names.put(arena, character.name, {});
    for (profile.hotkey_groups.items) |group| {
        for (group.characters.items) |name| try names.put(arena, name, {});
    }
    return names.keys();
}

/// Picks what's pressed, and drags a region by where it's held.
fn followMouse(window: *Window, context: *ui.Frame, map: *const ScreenMap, scene: Scene) !void {
    const ui_state = context.ui();
    const mouse = ui_state.input.mouse_pos;
    const state = &window.placement;
    if (state.drag) |*drag| {
        ui_state.requestCursor(cursorFor(drag.handle));
        if (!ui_state.input.mouseButton(.left).down) {
            state.drag = null;
            context.requestRedraw();
            return;
        }
        if (@abs(mouse[0] - drag.start[0]) + @abs(mouse[1] - drag.start[1]) > widgets.DRAG_THRESHOLD) drag.has_moved = true;
        if (drag.has_moved) region_mod.place(window.session, drag.space_id, try draggedRegion(context.arena(), map, scene.items, drag, mouse));
        context.requestRedraw();
        return;
    }
    const point = try map.mousePoint(ui_state) orelse return;
    const hit = hitAt(window, map, &scene, point) orelse return;
    const is_pressed = ui_state.leftPressed(map.key.hash(), .within);
    switch (hit) {
        .part => |part| {
            ui_state.requestCursor(.pointer);
            if (is_pressed) window.kept.placement.picker.select(context, part);
        },
        .space => |held| {
            ui_state.requestCursor(cursorFor(held.handle));
            if (!is_pressed) return;
            const space = &scene.items[held.index];
            pickSpace(window, context, space.id);
            state.drag = .{ .space_id = space.id, .handle = held.handle, .start = mouse, .region = spaces.rect(space) orelse return };
        },
    }
}

/// The topmost thing at `point`: the picked region, then the others from the last drawn back, then a thumbnail or panel.
fn hitAt(window: *Window, map: *const ScreenMap, scene: *const Scene, point: [2]f32) ?Hit {
    const at: geometry.Point = .{ .x = @round(point[0]), .y = @round(point[1]) };
    const picked = if (scene.layout == .spaces) parts.pickedSpace(&window.kept.placement, scene.items) else null;
    if (picked) |index| if (handleOf(map, &scene.items[index], at)) |handle| return .{ .space = .{ .index = index, .handle = handle } };
    var index = scene.items.len;
    while (index > 0) {
        index -= 1;
        if (handleOf(map, &scene.items[index], at)) |handle| return .{ .space = .{ .index = index, .handle = handle } };
    }
    if (scene.layout == .hand) {
        for (scene.hand_placed) |spot| {
            if (screen_math.contains(map.frame.visibleBox(spot.rect) orelse continue, point)) return .{ .part = .dragging };
        }
    }
    return if (desktop_picture.hasPanelAt(window, map, point)) .{ .part = .panel_snapping } else null;
}

fn handleOf(map: *const ScreenMap, space: *const config.ThumbnailSpace, at: geometry.Point) ?region_math.Handle {
    const box = regionBox(map, space) orelse return null;
    const handle = region_math.handleAt(.fromSized(.{ .left = @round(box[0]), .top = @round(box[1]), .width = @round(box[2]), .height = @round(box[3]) }), at);
    return if (handle == .none) null else handle;
}

/// Null for a switched-off built-in space, which the picture leaves out rather than fades.
fn regionBox(map: *const ScreenMap, space: *const config.ThumbnailSpace) ?Box {
    if (!space.enabled and space.specialName() != null) return null;
    return map.frame.visibleBox(spaces.rect(space) orelse return null);
}

/// Held to the desktop, and snapped to its monitors' edges and the other regions'.
fn draggedRegion(arena: std.mem.Allocator, map: *const ScreenMap, items: []const config.ThumbnailSpace, drag: *const RegionDrag, mouse: [2]f64) !Rect {
    var others: std.ArrayList(Rect) = .empty;
    const screens: layout_placement.Screens = .current();
    try others.appendSlice(arena, screens.slice());
    for (items) |*space| {
        if (space.id != drag.space_id) try others.append(arena, spaces.rect(space) orelse continue);
    }
    const scale = map.frame.scale;
    const delta: geometry.Point = .{ .x = @round((mouse[0] - drag.start[0]) / scale), .y = @round((mouse[1] - drag.start[1]) / scale) };
    return region_math.dragged(drag.region, drag.handle, delta, .{
        .others = others.items,
        // One drawn on a monitor that's since gone may reach past the desktop.
        .bounds = monitors.desktopRect().enclosing(drag.region),
        .min_length = @min(MIN_LENGTH, drag.region.width(), drag.region.height()),
        .snap_distance = @round(SNAP_DISTANCE / scale),
    });
}

/// The picked space goes last, over the others, outlined in the accent.
fn addSpaces(window: *Window, context: *ui.Frame, map: *ScreenMap, scene: *const Scene) !void {
    const arena = context.arena();
    const picked = parts.pickedSpace(&window.kept.placement, scene.items);
    const hues = try space_hues.colors(arena, scene.items);
    for (0..scene.items.len) |index| {
        if (index != picked) try addSpace(window, context, map, scene, index, hues[index]);
    }
    if (picked) |index| try addSpace(window, context, map, scene, index, hues[index]);
}

fn addSpace(window: *Window, context: *ui.Frame, map: *ScreenMap, scene: *const Scene, index: usize, argb: u32) !void {
    const arena = context.arena();
    const space = &scene.items[index];
    const box = regionBox(map, space) orelse return;
    const hue = color_convert.fromArgb(argb).value;
    const strength: f32 = if (space.enabled) 1 else DISABLED_SPACE_ALPHA;
    const tint = screen_map.SPACE_TINT;
    try map.addTinted(arena, box, hue, .{ .fill_alpha = tint.fill_alpha * strength, .outline_alpha = tint.outline_alpha * strength });
    for (scene.space_spots[index]) |spot| {
        const cell = map.frame.visibleBox(spot.rect) orelse continue;
        try map.addTinted(arena, cell, hue, screen_map.CELL_TINT);
        try map.addName(context, cell, desktop_picture.shownCharacterName(spot.character_name), &style.spot_name);
    }
    const kept = &window.kept.placement;
    const is_picked = kept.picker.selected == .space and kept.space_id == space.id;
    if (is_picked or window.placement.lit_space_id == space.id) try map.addOutline(arena, box, accent(context));
    const own_name = try window.bind.liveText(context, window.session.profile().item("thumbnail_spaces", index), "name");
    try map.addCaption(context, box, desktop_picture.spaceNameWith(space, own_name), if (space.enabled) &style.space_name else &style.space_name_off);
}

/// Dashed while its character isn't logged in.
fn addThumbnail(context: *ui.Frame, map: *ScreenMap, spot: Spot, is_outlined: bool) !void {
    const box = map.frame.visibleBox(spot.rect) orelse return;
    const line_color = if (is_outlined) accent(context) else style.MUTED.value;
    if (spot.is_running) try map.addBox(context.arena(), box, style.SURFACE_ALT.value, line_color) else try map.addDashed(context.arena(), box, line_color);
    try map.addName(context, box, desktop_picture.shownCharacterName(spot.character_name), if (spot.is_running) &style.spot_name else &style.spot_name_off);
}

/// Where the next characters with no saved position would go, from the Start Position on.
fn addNewSpots(window: *Window, context: *ui.Frame, map: *ScreenMap, hand_placed: []const Spot) !void {
    const arena = context.arena();
    const profile = window.session.profile().target;
    const monitor = monitors.resolveMonitorPlacement(&profile.display);
    const scale = geometry.dpiToScale(monitors.dpiForMonitor(if (monitor) |found| found.monitor else null));
    const size: geometry.Size = .{ .width = geometry.scalePixels(profile.thumbnail.width, scale), .height = geometry.scalePixels(profile.thumbnail.height, scale) };
    const layout: layout_placement.Layout = .{ .config = profile, .names = &.{}, .desktop = monitors.desktopRect() };
    var taken: std.ArrayList(?Rect) = .empty;
    for (hand_placed) |spot| {
        if (spot.is_running) try taken.append(arena, spot.rect);
    }
    for (0..NEW_SPOT_COUNT) |_| {
        const rect = layout.picturedSpawnRect(size, taken.items, if (monitor) |found| found.bounds else null, scale);
        try taken.append(arena, rect);
        const box = map.frame.visibleBox(rect) orelse continue;
        try map.addDashed(arena, box, color_convert.fromArgb(parts.NEW_SPOT_COLOR).value);
        try map.addName(context, box, lang.text("New"), &style.spot_name);
    }
}

fn isOutlined(picker: *const parts.Picker, part: Part) bool {
    return picker.selected == part or picker.lit == part;
}

fn accent(context: *ui.Frame) [4]f32 {
    return context.ui().theme.primary.value;
}

fn cursorFor(handle: region_math.Handle) CursorShape {
    return switch (handle) {
        .none => .default,
        .move => .move,
        .left, .right => .resize_horizontal,
        .top, .bottom => .resize_vertical,
        .top_left, .bottom_right => .resize_diagonal_nw_se,
        .top_right, .bottom_left => .resize_diagonal_ne_sw,
    };
}
