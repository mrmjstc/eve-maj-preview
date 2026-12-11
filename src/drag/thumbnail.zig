//! Right-button drag of a thumbnail and its linked text overlay; holding Ctrl moves every thumbnail together.
const win32 = @import("../platform/win32.zig");
const input_state = @import("../platform/input_state.zig");
const pointer_capture = @import("../platform/pointer_capture.zig");
const thumbnail_windows = @import("../platform/thumbnail_windows.zig");
const window_event = @import("../platform/window_event.zig");
const set = @import("../thumbnail/set.zig");
const snapping = @import("snapping.zig");
const arrange = @import("../thumbnail/arrange.zig");
const spaces = @import("../layout/spaces.zig");
const log = @import("../log.zig");

const OwnWindow = thumbnail_windows.OwnWindow;
const ThumbnailSet = set.ThumbnailSet;
const slog = log.Scoped("drag");

/// `grab`: where the press landed in `window`, either of a thumbnail's windows.
pub fn start(thumbnail_set: *ThumbnailSet, window: OwnWindow, grab: window_event.Point) void {
    if (!thumbnail_set.config.interaction.enable_dragging or grabbedThumbnailIsPlaced(thumbnail_set, window)) return;

    thumbnail_set.hideHoverZoom();
    thumbnail_set.drag_grab = .{
        .grabbed = window,
        .offset_x = grab.x,
        .offset_y = grab.y,
    };

    if (thumbnail_set.getThumbnailByWindow(window)) |thumbnail| {
        thumbnail.is_dragged = true;
        thumbnail_set.renderThumbnail(thumbnail) catch |err| {
            slog.err("Failed to render dragging thumbnail for '{s}': {}", .{ thumbnail.character_name, err });
        };
    }
    thumbnail_set.showDragOverlays(window);

    pointer_capture.capture(window);
}

/// Saves the thumbnail's position, whichever of its two windows (`window`) was grabbed.
pub fn end(thumbnail_set: *ThumbnailSet, window: OwnWindow) void {
    if ((thumbnail_set.drag_grab orelse return).grabbed != window) return;
    stop(thumbnail_set);

    if (thumbnail_set.getThumbnailByWindow(window)) |thumbnail| {
        thumbnail_set.renderThumbnail(thumbnail) catch |err| {
            slog.err("Failed to render thumbnail after drag for '{s}': {}", .{ thumbnail.character_name, err });
        };
    }

    if (input_state.isCtrlDown()) {
        thumbnail_set.saveAllThumbnailPositions();
    } else {
        thumbnail_set.saveThumbnailPosition(window);
    }
}

pub fn move(thumbnail_set: *ThumbnailSet, window: OwnWindow) void {
    const grab = thumbnail_set.drag_grab orelse return;
    if (grab.grabbed != window) return;

    const grabbed = thumbnail_set.getThumbnailByWindow(window) orelse {
        slog.warn("The dragged thumbnail went away during the drag, canceling it", .{});
        stop(thumbnail_set);
        return;
    };
    if (!grabbed.windows.exists()) {
        slog.warn("A dragged thumbnail's window went away, canceling the drag", .{});
        stop(thumbnail_set);
        return;
    }
    const rect = grabbed.windows.screenRect() orelse {
        slog.warn("Failed to read the dragged window's position, canceling drag", .{});
        stop(thumbnail_set);
        return;
    };

    // The real cursor, not the message's coordinates, which lag behind a window that's moving under them.
    const cursor = input_state.cursorPosition() orelse {
        slog.debug("Failed to get the cursor position while dragging a thumbnail", .{});
        return;
    };
    const new_x = cursor.x - grab.offset_x;
    const new_y = cursor.y - grab.offset_y;

    const width = win32.rectWidth(rect);
    const height = win32.rectHeight(rect);
    const unsnapped: snapping.Drag = .{ .x = new_x, .y = new_y, .width = width, .height = height, .window = window };

    if (!input_state.isCtrlDown()) {
        const snapped = snapping.applySnapping(thumbnail_set, unsnapped);
        grabbed.moveTo(snapped.x, snapped.y, .{ .width = width, .height = height });
        return;
    }

    // Thumbnail-edge and ghost snapping don't apply to a group move; screen edges still do.
    var delta_x = new_x - rect.left;
    var delta_y = new_y - rect.top;
    if (thumbnail_set.config.snapping.enabled and thumbnail_set.config.snapping.screen_edges) {
        const snapped = snapping.applyScreenEdgeSnapping(unsnapped, thumbnail_set.config.snapping.threshold);
        delta_x = snapped.x - rect.left;
        delta_y = snapped.y - rect.top;
    }

    // Batched so the whole group moves in one DWM update instead of drifting apart across separate moves.
    var batch = arrange.beginDefer(thumbnail_set) orelse return;
    for (thumbnail_set.thumbnails.items) |*thumbnail| {
        if (!thumbnail.windows.exists()) continue;
        const thumbnail_rect = thumbnail.windows.screenRect() orelse {
            slog.warn("Failed to read the position of '{s}', leaving it out of the group move", .{thumbnail.character_name});
            continue;
        };
        if (!thumbnail.deferPlace(&batch, thumbnail_rect.left + delta_x, thumbnail_rect.top + delta_y, null)) {
            slog.warn("Failed to queue the group move for '{s}'", .{thumbnail.character_name});
            return;
        }
    }
    batch.end();
}

/// True when the thumbnail sits in a thumbnail space, where a drop would last only until the next reflow.
fn grabbedThumbnailIsPlaced(thumbnail_set: *ThumbnailSet, window: OwnWindow) bool {
    const thumbnail = thumbnail_set.getThumbnailByWindow(window) orelse return false;
    return spaces.spaceFor(thumbnail_set.config, thumbnail.character_name) != null;
}

/// Cleared before any re-render, so effectiveRenderState already sees the drag as over.
fn stop(thumbnail_set: *ThumbnailSet) void {
    if (thumbnail_set.drag_grab) |grab| {
        if (thumbnail_set.getThumbnailByWindow(grab.grabbed)) |thumbnail| thumbnail.is_dragged = false;
    }
    thumbnail_set.drag_grab = null;
    pointer_capture.release();
    thumbnail_set.hideDragOverlays();
}
