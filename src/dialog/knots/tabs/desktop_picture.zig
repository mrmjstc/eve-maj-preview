//! What a screen preview shows over its monitors: the panels' windows, the thumbnail spaces' cells and the thumbnails placed by hand; main thread only.
const std = @import("std");
const ui = @import("ui");
const monitor_id = @import("../../../platform/monitor_id.zig");
const geometry = @import("../../../util/geometry.zig");
const config = @import("../../../config.zig");
const scout = @import("../../../clients/scout.zig");
const monitors = @import("../../../layout/monitors.zig");
const placement = @import("../../../layout/placement.zig");
const spaces = @import("../../../layout/spaces.zig");
const dialog_host = @import("../../dialog_host.zig");
const style = @import("../style.zig");
const screen_map = @import("../screen_map.zig");
const screen_math = @import("../screen_math.zig");
const lang = @import("../../../lang/lang.zig");
const window_mod = @import("../window.zig");
const log = @import("../../../log.zig");

const Panel = dialog_host.Panel;
const ScreenMap = screen_map.ScreenMap;
const Window = window_mod.Window;
const slog = log.Scoped("dialog_knots");

/// A thumbnail on the desktop, in physical pixels.
pub const Spot = struct {
    /// Borrows from the profile or the running thumbnail.
    character_name: []const u8,
    rect: geometry.Rect,
    /// Whether its client is open.
    is_running: bool,
};

/// Where each of `names` goes, a list per thumbnail space in the profile's order; empty for a space that places none.
pub const SpaceSpots = struct {
    /// Lives in the frame arena.
    lists: []const []const Spot,

    pub fn init(window: *Window, arena: std.mem.Allocator, names: []const []const u8, are_running: bool) !SpaceSpots {
        const profile = window.session.profile().target;
        const lists = try arena.alloc([]Spot, profile.thumbnail_spaces.items.len);
        @memset(lists, &.{});
        const assignment = try spaces.assign(arena, profile, names);
        const layout: placement.Layout = .{ .config = profile, .names = names, .desktop = monitors.desktopRect() };
        const cells = layout.spaceCells(&assignment.counts);
        for (spaces.listed(profile), 0..) |_, index| {
            if (cells[index] != null) lists[index] = try arena.alloc(Spot, assignment.counts[index]);
        }
        for (names, assignment.space_indices, assignment.rank) |name, space_index, rank| {
            const index = space_index orelse continue;
            const cell = cells[index] orelse continue;
            const position = cell.position(rank);
            lists[index][rank] = .{
                .character_name = name,
                .rect = .fromSized(.{ .left = position.x, .top = position.y, .width = cell.grid.cell_width, .height = cell.grid.cell_height }),
                .is_running = are_running,
            };
        }
        return .{ .lists = lists };
    }
};

/// The open clients' thumbnails; borrows from them.
pub fn runningNames(window: *Window, arena: std.mem.Allocator) ![]const []const u8 {
    const thumbnail_set = window.session.thumbnailSet() orelse return &.{};
    const names = try arena.alloc([]const u8, thumbnail_set.thumbnails.items.len);
    for (thumbnail_set.thumbnails.items, names) |*thumbnail, *name| name.* = thumbnail.character_name;
    return names;
}

/// Every thumbnail no space places: where it's saved, else where its window is now.
pub fn handPlaced(window: *Window, arena: std.mem.Allocator) ![]const Spot {
    const profile = window.session.profile().target;
    const running_names = try runningNames(window, arena);
    var spots: std.ArrayList(Spot) = .empty;
    for (profile.characters.items) |character| {
        const position = character.position orelse continue;
        if (!isHandPlaced(profile, character.name)) continue;
        try spots.append(arena, .{
            .character_name = character.name,
            .rect = savedRect(profile, character.name, position),
            .is_running = for (running_names) |name| {
                if (std.mem.eql(u8, name, character.name)) break true;
            } else false,
        });
    }
    const thumbnail_set = window.session.thumbnailSet() orelse return spots.items;
    for (thumbnail_set.thumbnails.items) |*thumbnail| {
        const name = thumbnail.character_name;
        if (!isHandPlaced(profile, name)) continue;
        if (profile.findCharacterConst(name)) |character| if (character.position != null) continue;
        const rect = thumbnail.windows.screenRect() orelse {
            slog.debug("Failed to read the thumbnail rect of '{s}'", .{name});
            continue;
        };
        try spots.append(arena, .{ .character_name = name, .rect = rect, .is_running = true });
    }
    return spots.items;
}

/// The panels that are open, dashed in `line_color`, each with its name.
pub fn addPanels(window: *const Window, context: *ui.Frame, map: *ScreenMap, line_color: [4]f32) !void {
    for (std.enums.values(Panel)) |panel| {
        const box = map.frame.visibleBox(window.session.panelRect(panel) orelse continue) orelse continue;
        try map.addPanel(context.arena(), box, line_color);
        try map.addName(context, box, lang.text(panelName(panel)), &style.panel_name);
    }
}

/// Whether an open panel is at `point`, in the preview's pixels.
pub fn hasPanelAt(window: *const Window, map: *const ScreenMap, point: [2]f32) bool {
    for (std.enums.values(Panel)) |panel| {
        const box = map.frame.visibleBox(window.session.panelRect(panel) orelse continue) orelse continue;
        if (screen_math.contains(box, point)) return true;
    }
    return false;
}

/// As a thumbnail shows it, except that one at the login screen has no name of its own.
pub fn shownCharacterName(character_name: []const u8) []const u8 {
    return if (scout.isGenericCharacterName(character_name)) lang.text("Login Screen") else character_name;
}

/// The user's name for the space, or a built-in one's, translated.
pub fn spaceName(space: *const config.ThumbnailSpace) []const u8 {
    return spaceNameWith(space, space.name);
}

/// spaceName with `own_name` for the user's, e.g. as typed so far.
pub fn spaceNameWith(space: *const config.ThumbnailSpace, own_name: []const u8) []const u8 {
    if (space.specialName()) |special| return lang.text(special);
    return if (own_name.len > 0) own_name else lang.text("Unnamed Space");
}

fn isHandPlaced(profile: *const config.Config, character_name: []const u8) bool {
    return !profile.isThumbnailHidden(character_name) and spaces.spaceFor(profile, character_name) == null;
}

/// Scaled for the monitor the thumbnail sits on, as thumbnail/arrange.zig does.
fn savedRect(profile: *const config.Config, character_name: []const u8, position: config.Position) geometry.Rect {
    const size = profile.handPlacedSize(character_name);
    const monitor: ?monitor_id.MonitorId = .nearestTo(.{ .x = position.x, .y = position.y });
    const scale = geometry.dpiToScale(if (monitor) |found| found.dpi() else geometry.DEFAULT_DPI);
    return .fromSized(.{
        .left = position.x,
        .top = position.y,
        .width = geometry.scalePixels(size.width, scale),
        .height = geometry.scalePixels(size.height, scale),
    });
}

fn panelName(panel: Panel) []const u8 {
    return switch (panel) {
        .client_list => "Client List",
        .map => "Map",
        .intel => "Intel Panel",
        .history => "Alert History",
    };
}
