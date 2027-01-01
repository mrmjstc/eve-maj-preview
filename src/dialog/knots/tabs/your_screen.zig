//! The Overview's picture of the desktop: the thumbnail spaces with a cell for each thumbnail, the thumbnails placed by hand and the panels' windows; main thread only.
const ui = @import("ui");
const spaces = @import("../../../layout/spaces.zig");
const style = @import("../style.zig");
const screen_map = @import("../screen_map.zig");
const space_hues = @import("../space_hues.zig");
const color_convert = @import("../color_convert.zig");
const desktop_picture = @import("desktop_picture.zig");
const window_mod = @import("../window.zig");

const Rect = ui.component.Rect;
const ScreenMap = screen_map.ScreenMap;
const Window = window_mod.Window;

pub fn show(window: *Window, context: *ui.Frame) !void {
    const card = try window.widgets.openCard(context, "Your Screen", .{ .link = .{ .page = .placement } });
    const inset = Rect{ .key = .src(@src()), .style = &style.overview_screen };
    _ = try inset.open(context);
    var map: ScreenMap = try .init(context, .str("knots.overview.screen"), .large);
    try desktop_picture.addPanels(window, context, &map, style.MUTED.value);
    if (window.session.showsThumbnails()) {
        try addSpaces(window, context, &map);
        for (try desktop_picture.handPlaced(window, context.arena())) |spot| {
            try map.addSavedPosition(context, map.frame.visibleBox(spot.rect) orelse continue);
        }
    }
    try map.show(context, false);
    try inset.close(context);
    try card.close(context);
}

/// Each space that places thumbnails, with the cells its running clients fill.
fn addSpaces(window: *Window, context: *ui.Frame, map: *ScreenMap) !void {
    const arena = context.arena();
    const items = spaces.listed(window.session.profile().target);
    const spots: desktop_picture.SpaceSpots = try .init(window, arena, try desktop_picture.runningNames(window, arena), true);
    const hues = try space_hues.colors(arena, items);
    for (items, hues, 0..) |*space, argb, index| {
        const box = map.frame.visibleBox(spaces.activeRect(space) orelse continue) orelse continue;
        const hue = color_convert.fromArgb(argb).value;
        try map.addTinted(arena, box, hue, screen_map.SPACE_TINT);
        for (spots.lists[index]) |spot| try map.addTinted(arena, map.frame.visibleBox(spot.rect) orelse continue, hue, screen_map.CELL_TINT);
        try map.addName(context, box, desktop_picture.spaceName(space), &style.space_name);
    }
}
