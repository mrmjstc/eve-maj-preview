//! Placing, sizing and restyling the thumbnail windows from the running profile.
const thumbnail_windows = @import("../platform/thumbnail_windows.zig");
const geometry = @import("../util/geometry.zig");
const config_mod = @import("../config.zig");
const set = @import("set.zig");
const window = @import("window.zig");
const placement = @import("../layout/placement.zig");
const spaces = @import("../layout/spaces.zig");
const monitors = @import("../layout/monitors.zig");
const log = @import("../log.zig");

const ThumbnailSet = set.ThumbnailSet;
const ThumbnailWindow = window.ThumbnailWindow;
const Size = geometry.Size;
const slog = log.Scoped("arrange");

pub const Place = struct {
    position: config_mod.Position,
    size: Size,
    /// A space's cell keeps its size on any monitor.
    is_space_cell: bool,
};

/// At the end of its space until the next reflow ranks it; outside a space, its hand-placed spot.
pub fn newPlace(thumbnail_set: *const ThumbnailSet, character_name: []const u8, monitor_bounds: ?geometry.Rect, scale: f32) !Place {
    const names = try characterNames(thumbnail_set);
    defer thumbnail_set.allocator.free(names);
    const layout = layoutOf(thumbnail_set, names);
    if (spaces.spaceFor(thumbnail_set.config, character_name)) |space_index| {
        var counts = layout.spaceCounts();
        counts[space_index] += 1;
        if (layout.spaceCells(&counts)[space_index]) |cell| {
            return .{ .position = cell.position(counts[space_index] - 1), .size = cellSize(cell), .is_space_cell = true };
        }
    }
    const size = handPlacedSize(thumbnail_set, character_name, scale);
    return .{
        .position = layout.calculateThumbnailPosition(character_name, size.width, size.height, names.len, monitor_bounds, scale),
        .size = size,
        .is_space_cell = false,
    };
}

/// Spaces size every cell from how many thumbnails they hold, so any arrival or departure reflows them all.
pub fn hasCountDependentLayout(thumbnail_set: *const ThumbnailSet) bool {
    return spaces.anyActive(thumbnail_set.config);
}

/// After a change to space membership, ranks, counts or thumbnail size.
pub fn reflowIfSpacesActive(thumbnail_set: *ThumbnailSet) void {
    if (spaces.anyActive(thumbnail_set.config)) repositionAll(thumbnail_set);
}

/// Pass `cells` when resizing every thumbnail in a batch.
pub fn resizeIfNeeded(thumbnail_set: *ThumbnailSet, thumbnail: *ThumbnailWindow, cells: ?*const placement.SpaceCells) void {
    var fresh: placement.SpaceCells = undefined;
    const current_cells = cells orelse blk: {
        fresh = spaceCells(thumbnail_set) catch |err| {
            slog.warn("Failed to work out the space cells to resize '{s}': {}", .{ thumbnail.character_name, err });
            return;
        };
        break :blk &fresh;
    };
    const target = targetSize(thumbnail_set, thumbnail.character_name, current_cells, windowScale(thumbnail));

    const current = thumbnail.windows.clientSize() orelse {
        slog.warn("Failed to read the size of '{s}' to resize it", .{thumbnail.character_name});
        return;
    };
    if (current.width == target.width and current.height == target.height) return;
    thumbnail.resize(target);
}

/// For the dialog's live preview, before the reflow and refreshVisuals.
pub fn refreshConfigCaches(thumbnail_set: *ThumbnailSet) void {
    for (thumbnail_set.thumbnails.items) |*thumbnail| {
        thumbnail.refreshConfigCache(thumbnail_set.config, thumbnail_set.auto_colors);
        thumbnail_set.refreshGroupBadge(thumbnail);
        // Measured text sizes are cached by font, not text, so a changed display name would keep the old size.
        thumbnail.render_cache.invalidate();
    }
}

/// Ignores needs_render; for the dialog's live preview, after refreshConfigCaches.
pub fn refreshVisuals(thumbnail_set: *ThumbnailSet) void {
    // So a live auto-hide toggle reacts now, not on the next focus change.
    const any_eve_has_focus = thumbnail_set.isEveWindowForeground();
    // Null leaves each resize to work out the cells itself.
    const cells: ?placement.SpaceCells = spaceCells(thumbnail_set) catch |err| blk: {
        slog.warn("Failed to work out the space cells for a visuals refresh: {}", .{err});
        break :blk null;
    };

    for (thumbnail_set.thumbnails.items) |*thumbnail| {
        _ = thumbnail_set.applyAutoVisibility(thumbnail, any_eve_has_focus);
        // Opacity is otherwise only applied at window creation.
        thumbnail.windows.setOpacity(thumbnail.cached_opacity);
        thumbnail.windows.setClickThrough(thumbnail_set.config.interaction.click_through);
        resizeIfNeeded(thumbnail_set, thumbnail, if (cells) |*shared| shared else null);
        // After the resize, since a newly registered preview takes the window's current size.
        thumbnail.applyLivePreview() catch |err| {
            slog.warn("Failed to switch the live preview of '{s}': {}", .{ thumbnail.character_name, err });
        };
        thumbnail_set.renderThumbnailLogged(thumbnail, "visuals refresh");
    }
}

/// Null if there's nothing to move or it fails.
pub fn beginDefer(thumbnail_set: *const ThumbnailSet) ?thumbnail_windows.Batch {
    return .begin(thumbnail_set.thumbnails.items.len);
}

/// Never writes start_x/start_y, which can be live-dragged in the running app.
pub fn repositionAll(thumbnail_set: *ThumbnailSet) void {
    const names = characterNames(thumbnail_set) catch |err| {
        slog.err("Failed to list the thumbnails to reposition: {}", .{err});
        return;
    };
    defer thumbnail_set.allocator.free(names);
    var assignment = spaces.assign(thumbnail_set.allocator, thumbnail_set.config, names) catch |err| {
        slog.err("Failed to assign thumbnails to their spaces: {}", .{err});
        return;
    };
    defer assignment.deinit(thumbnail_set.allocator);

    var batch = beginDefer(thumbnail_set) orelse return;
    const layout = layoutOf(thumbnail_set, names);
    const monitor_placement = monitors.resolveMonitorPlacement(&thumbnail_set.config.display);
    const monitor_bounds = if (monitor_placement) |resolved| resolved.bounds else null;
    const scale = geometry.dpiToScale(monitors.dpiForMonitor(if (monitor_placement) |resolved| resolved.monitor else null));
    const cells = layout.spaceCells(&assignment.counts);

    for (thumbnail_set.thumbnails.items, assignment.space_indices, assignment.rank, 0..) |*thumbnail, assigned_space, rank, index| {
        // Hidden before it moves, or it shows at its new place until the next render hides it.
        if (thumbnail.cached_is_thumbnail_hidden) thumbnail.show(false);
        if (assigned_space) |space_index| {
            if (cells[space_index]) |cell| {
                const position = cell.position(rank);
                if (!thumbnail.deferPlace(&batch, position.x, position.y, cellSize(cell))) return;
                continue;
            }
        }
        // Sized too, since it may still have a space cell's size from before it left that space.
        const size = handPlacedSize(thumbnail_set, thumbnail.character_name, windowScale(thumbnail));
        const position = layout.calculateThumbnailPosition(thumbnail.character_name, size.width, size.height, index, monitor_bounds, scale);
        if (!thumbnail.deferPlace(&batch, position.x, position.y, size)) return;
    }
    if (!thumbnail_set.renderer.hover_zoom.deferRaise(&batch)) return;
    batch.end();

    if (spaces.anyActive(thumbnail_set.config)) {
        // Avoids a one-tick delay before the border catches up to the new cell size.
        for (thumbnail_set.thumbnails.items) |*thumbnail| {
            thumbnail.render_cache.settings = null;
            thumbnail_set.renderThumbnailLogged(thumbnail, "space resize");
        }
    }
}

/// Once a second: when monitors came or went since the last call, places every thumbnail again, onto them or back where it was saved.
pub fn followScreens(thumbnail_set: *ThumbnailSet) void {
    const screens: placement.Screens = .current();
    // An empty list is a lookup that failed, not a desktop with no monitors.
    if (screens.count == 0 or screens.eql(&thumbnail_set.followed_screens)) return;
    // The dragged thumbnail would jump out from under the cursor; the next call tries again.
    if (thumbnail_set.draggedSource() != null) return;
    thumbnail_set.followed_screens = screens;
    slog.info("Monitors changed, {d} now, so the thumbnails are placed again", .{screens.count});
    repositionAll(thumbnail_set);
}

/// After another app's topmost window took the z-order band.
pub fn reassertTopmost(thumbnail_set: *ThumbnailSet) void {
    // Batched so DWM doesn't composite each step and flash thumbnails.
    var batch = beginDefer(thumbnail_set) orelse return;
    for (thumbnail_set.thumbnails.items) |*thumbnail| {
        if (!batch.raise(&thumbnail.windows)) return;
    }
    if (!thumbnail_set.renderer.hover_zoom.deferRaise(&batch)) return;
    batch.end();
}

pub fn handPlacedSize(thumbnail_set: *const ThumbnailSet, character_name: []const u8, scale: f32) Size {
    const size = thumbnail_set.config.handPlacedSize(character_name);
    return .{ .width = geometry.scalePixels(size.width, scale), .height = geometry.scalePixels(size.height, scale) };
}

fn spaceCells(thumbnail_set: *const ThumbnailSet) !placement.SpaceCells {
    const names = try characterNames(thumbnail_set);
    defer thumbnail_set.allocator.free(names);
    const layout = layoutOf(thumbnail_set, names);
    return layout.spaceCells(&layout.spaceCounts());
}

/// Borrows each name from its thumbnail; caller frees the slice with the set's allocator.
fn characterNames(thumbnail_set: *const ThumbnailSet) ![]const []const u8 {
    const names = try thumbnail_set.allocator.alloc([]const u8, thumbnail_set.thumbnails.items.len);
    for (thumbnail_set.thumbnails.items, names) |thumbnail, *name| name.* = thumbnail.character_name;
    return names;
}

/// Borrows `names`, which must be in thumbnail order.
fn layoutOf(thumbnail_set: *const ThumbnailSet, names: []const []const u8) placement.Layout {
    return .{ .config = thumbnail_set.config, .names = names, .desktop = monitors.desktopRect(), .screens = .current() };
}

/// A space's cell is already physical pixels; only a hand-placed thumbnail's configured size is DPI-scaled.
fn targetSize(thumbnail_set: *const ThumbnailSet, character_name: []const u8, cells: *const placement.SpaceCells, scale: f32) Size {
    if (placement.cellFor(thumbnail_set.config, cells, character_name)) |cell| return cellSize(cell);
    return handPlacedSize(thumbnail_set, character_name, scale);
}

fn cellSize(cell: placement.SpaceCell) Size {
    return .{ .width = cell.grid.cell_width, .height = cell.grid.cell_height };
}

fn windowScale(thumbnail: *const ThumbnailWindow) f32 {
    return geometry.dpiToScale(thumbnail.windows.dpi());
}
