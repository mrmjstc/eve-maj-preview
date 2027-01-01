//! The Overview's picture of the desktop: the thumbnail spaces with a cell for each thumbnail, the thumbnails placed by hand and the panels' windows; main thread only.
const std = @import("std");
const ui = @import("ui");
const geometry = @import("../../../util/geometry.zig");
const layout_placement = @import("../../../layout/placement.zig");
const monitors = @import("../../../layout/monitors.zig");
const spaces = @import("../../../layout/spaces.zig");
const dialog_host = @import("../../dialog_host.zig");
const style = @import("../style.zig");
const screen_map = @import("../screen_map.zig");
const space_hues = @import("../space_hues.zig");
const color_convert = @import("../color_convert.zig");
const placement = @import("placement.zig");
const lang = @import("../../../lang/lang.zig");
const window_mod = @import("../window.zig");

const Rect = ui.component.Rect;
const Panel = dialog_host.Panel;
const ScreenMap = screen_map.ScreenMap;
const Window = window_mod.Window;

pub fn show(window: *Window, context: *ui.Frame) !void {
    const card = try window.widgets.openCard(context, "Your Screen", .{ .link = .{ .page = .placement } });
    const inset = Rect{ .key = .src(@src()), .style = &style.overview_screen };
    _ = try inset.open(context);
    var map: ScreenMap = try .init(context, .str("knots.overview.screen"), .large);
    try addPanels(window, context, &map);
    if (window.session.showsThumbnails()) {
        try addSpaces(window, context, &map);
        try placement.addHandPlaced(window, context, &map);
    }
    try map.show(context, false);
    try inset.close(context);
    try card.close(context);
}

fn addPanels(window: *Window, context: *ui.Frame, map: *ScreenMap) !void {
    for (std.enums.values(Panel)) |panel| {
        const rect = window.session.panelRect(panel) orelse continue;
        const box = map.frame.visibleBox(rect) orelse continue;
        try map.addPanel(context.arena(), box);
        try map.addName(context, box, lang.text(panelName(panel)), &style.panel_name);
    }
}

fn panelName(panel: Panel) []const u8 {
    return switch (panel) {
        .client_list => "Client List",
        .map => "Map",
        .intel => "Intel Panel",
        .history => "Alert History",
    };
}

/// Each space that places thumbnails, with the cells its running clients fill.
fn addSpaces(window: *Window, context: *ui.Frame, map: *ScreenMap) !void {
    const arena = context.arena();
    const profile = window.session.profile().target;
    const layout: layout_placement.Layout = .{ .config = profile, .names = try thumbnailNames(window, arena), .desktop = monitors.desktopRect() };
    const counts = layout.spaceCounts();
    const cells = layout.spaceCells(&counts);
    const items = spaces.listed(profile);
    const hues = try space_hues.colors(arena, items);
    for (items, 0..) |*space, index| {
        const cell = cells[index] orelse continue;
        const box = map.frame.visibleBox(cell.region) orelse continue;
        const hue = color_convert.fromArgb(hues[index]).value;
        try map.addTinted(arena, box, hue, screen_map.SPACE_TINT);
        for (0..counts[index]) |rank| {
            const position = cell.position(rank);
            const rect: geometry.Rect = .fromSized(.{ .left = position.x, .top = position.y, .width = cell.grid.cell_width, .height = cell.grid.cell_height });
            try map.addTinted(arena, map.frame.visibleBox(rect) orelse continue, hue, screen_map.CELL_TINT);
        }
        try map.addName(context, box, placement.shownName(space), &style.space_name);
    }
}

/// Borrows from the thumbnails; none while the app has none.
fn thumbnailNames(window: *Window, arena: std.mem.Allocator) ![]const []const u8 {
    const thumbnail_set = window.session.thumbnailSet() orelse return &.{};
    const names = try arena.alloc([]const u8, thumbnail_set.thumbnails.items.len);
    for (thumbnail_set.thumbnails.items, names) |*thumbnail, *name| name.* = thumbnail.character_name;
    return names;
}
