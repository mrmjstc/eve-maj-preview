//! Snapping a dragged window to screen edges, other thumbnails, panels and saved (ghost) positions.
const builtin = @import("builtin");
const win32 = @import("../platform/win32.zig");
const monitor_id = @import("../platform/monitor_id.zig");
const thumbnail_windows = @import("../platform/thumbnail_windows.zig");
const panel_window = @import("../platform/panel_window.zig");
const set = @import("../thumbnail/set.zig");
const monitors = @import("../layout/monitors.zig");
const ghost_groups = @import("ghost_groups.zig");
const snap_math = @import("snap_math.zig");
const log = @import("../log.zig");

const ThumbnailSet = set.ThumbnailSet;
const GhostGroup = ghost_groups.GhostGroup;
const slog = log.Scoped("drag");

pub const SnapPosition = snap_math.SnapPosition;

/// A window being dragged, where it would land unsnapped.
pub const Drag = struct {
    x: i32,
    y: i32,
    width: i32,
    height: i32,
    /// Never snapped to itself.
    window: thumbnail_windows.OwnWindow,

    fn movedTo(self: Drag, snapped: SnapPosition) Drag {
        var moved = self;
        moved.x = snapped.x;
        moved.y = snapped.y;
        return moved;
    }

    fn position(self: Drag) SnapPosition {
        return .{ .x = self.x, .y = self.y };
    }
};

/// For a thumbnail: screen edges, then thumbnail edges, then panel edges, then ghost positions, each snapping the previous result.
pub fn applySnapping(thumbnail_set: *ThumbnailSet, drag: Drag) SnapPosition {
    const settings = &thumbnail_set.config.snapping;
    if (!settings.enabled) return drag.position();
    const snapped = snapToEdges(thumbnail_set, settings, drag);
    if (!settings.ghost_positions) return snapped;
    return applyGhostSnapping(thumbnail_set, drag.movedTo(snapped), settings.threshold);
}

/// Like applySnapping for a panel, by the panels' own settings and without ghost positions.
pub fn applyPanelSnapping(thumbnail_set: *const ThumbnailSet, drag: Drag) SnapPosition {
    const settings = &thumbnail_set.config.panel_snapping;
    if (!settings.enabled) return drag.position();
    return snapToEdges(thumbnail_set, settings, drag);
}

pub fn applyScreenEdgeSnapping(drag: Drag, threshold: i32) SnapPosition {
    return snap_math.screenEdges(drag.x, drag.y, drag.width, drag.height, threshold, monitorBoundsOf(drag));
}

/// Screen edges, then thumbnail edges, then panel edges, as `settings` (a Snapping or PanelSnapping) turns each on.
fn snapToEdges(thumbnail_set: *const ThumbnailSet, settings: anytype, drag: Drag) SnapPosition {
    const threshold = settings.threshold;
    var result = drag.position();
    if (settings.screen_edges) result = applyScreenEdgeSnapping(drag.movedTo(result), threshold);
    if (settings.thumbnail_edges) result = applyThumbnailEdgeSnapping(thumbnail_set, drag.movedTo(result), threshold);
    // Panels are Windows' alone so far.
    if (builtin.os.tag == .windows and settings.panel_edges) result = applyPanelEdgeSnapping(drag.movedTo(result), threshold);
    return result;
}

/// The monitor the dragged window is on; on X11, the one nearest its centre where it would land.
fn monitorBoundsOf(drag: Drag) win32.RECT {
    if (builtin.os.tag == .windows) return monitors.nearestMonitorBounds(drag.window).bounds;
    const center: win32.POINT = .{ .x = drag.x + @divTrunc(drag.width, 2), .y = drag.y + @divTrunc(drag.height, 2) };
    return monitors.monitorBounds(monitor_id.MonitorId.nearestTo(center)).bounds;
}

fn applyThumbnailEdgeSnapping(thumbnail_set: *const ThumbnailSet, drag: Drag, threshold: i32) SnapPosition {
    var snap: snap_math.EdgeSnap = .init(drag.x, drag.y, drag.width, drag.height, threshold);
    for (thumbnail_set.thumbnails.items) |*thumbnail| {
        if (thumbnail.windows.owns(drag.window) or !thumbnail.windows.exists()) continue;
        const other_rect = thumbnail.windows.screenRect() orelse {
            slog.debug("Skipped snapping to '{s}': its position couldn't be read", .{thumbnail.character_name});
            continue;
        };

        snap.toward(other_rect);
    }
    return snap.position();
}

/// Lines up against the visible panels on this thread, which owns every panel and thumbnail.
fn applyPanelEdgeSnapping(drag: Drag, threshold: i32) SnapPosition {
    const Context = struct {
        snap: snap_math.EdgeSnap,
        dragging_hwnd: win32.HWND,

        fn visit(hwnd: win32.HWND, lParam: win32.LPARAM) callconv(.c) win32.BOOL {
            const context = win32.lparamToPtr(@This(), lParam);
            if (hwnd == context.dragging_hwnd or !panel_window.isPanel(hwnd)) return win32.TRUE;
            if (!win32.isWindowVisible(hwnd) or win32.isWindowIconic(hwnd)) return win32.TRUE;
            const other_rect = win32.visibleWindowRect(hwnd) orelse {
                slog.debug("Skipped snapping to a panel: its position couldn't be read", .{});
                return win32.TRUE;
            };
            context.snap.toward(other_rect);
            return win32.TRUE;
        }
    };

    var context: Context = .{ .snap = .init(drag.x, drag.y, drag.width, drag.height, threshold), .dragging_hwnd = drag.window };
    _ = win32.EnumThreadWindows(win32.GetCurrentThreadId(), Context.visit, win32.ptrToLparam(&context));
    return context.snap.position();
}

/// Docks onto a saved position within `threshold` px (Chebyshev), then aligns edges against the ghosts.
fn applyGhostSnapping(thumbnail_set: *ThumbnailSet, drag: Drag, threshold: i32) SnapPosition {
    const character_name = if (thumbnail_set.getThumbnailByWindow(drag.window)) |t| t.character_name else "";

    // A drag without outlines has no cached groups, so it gets an uncached copy.
    var owned_fallback: ?[]GhostGroup = null;
    defer if (owned_fallback) |fallback| ghost_groups.freeGroups(thumbnail_set.allocator, fallback);

    const groups: []const GhostGroup = thumbnail_set.dragGhostGroups() orelse blk: {
        const fresh = ghost_groups.collect(thumbnail_set.allocator, thumbnail_set.config, character_name) catch |err| {
            slog.warn("Failed to collect ghost positions to snap to: {}", .{err});
            return drag.position();
        };
        owned_fallback = fresh;
        break :blk fresh;
    };

    var dock: snap_math.Dock = .init(drag.x, drag.y, threshold);
    for (groups) |group| dock.consider(group.rect);

    var snap: snap_math.EdgeSnap = .init(dock.position.x, dock.position.y, drag.width, drag.height, threshold);
    for (groups) |group| snap.toward(group.rect);
    return snap.position();
}
