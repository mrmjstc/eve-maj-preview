//! Mouse input on a thumbnail and its text overlay: clicks, drags, the hover cursor, border and zoom; the client list's rows share its clicks and cursor.
const input_state = @import("../platform/input_state.zig");
const cursor = @import("../platform/cursor.zig");
const thumbnail_windows = @import("../platform/thumbnail_windows.zig");
const window_event = @import("../platform/window_event.zig");
const window_id = @import("../platform/window_id.zig");
const geometry = @import("../util/geometry.zig");
const app = @import("../app.zig");
const membership = @import("../hotkeys/membership.zig");
const activation = @import("activation.zig");
const thumbnail_drag = @import("../drag/thumbnail.zig");
const log = @import("../log.zig");

const OwnWindow = window_id.OwnWindow;
const Point = geometry.Point;
const Rect = geometry.Rect;
const WindowEvent = window_event.WindowEvent;
const WindowId = window_id.WindowId;
const slog = log.Scoped("thumbnail_input");

/// ThumbnailSet.init registers it for every pair's windows.
pub const HANDLER: thumbnail_windows.Handler = .{
    .input = handleInput,
    .exposed = redrawExposed,
    .activated = raiseTextOverlay,
    .dpi_changed = handleDpiChanged,
    .destroyed = removeDestroyed,
};

const ClickModifier = enum { none, shift, ctrl };

/// A left press waiting for its release when clicks trigger on mouse-up; right-click drags instead.
pub const PendingClick = struct {
    target: WindowId,
    source: WindowId,
    modifier: ClickModifier,
};

/// A left press on `target` for `source`'s client: activates it, or with Shift or Ctrl toggles its exclusion or check mark.
pub fn press(target: WindowId, source: WindowId) void {
    const running = app.g_app orelse return;
    const thumbnail_set = running.rebuilt.thumbnail_set orelse return;
    // Shift first, so Ctrl+Shift+click still excludes as it did before Ctrl+click had a use.
    const modifier: ClickModifier = if (input_state.isShiftDown()) .shift else if (input_state.isCtrlDown()) .ctrl else .none;

    if (thumbnail_set.config.interaction.click_trigger == .mouse_down) {
        dispatchClick(running, source, modifier);
    } else {
        running.pending_click = .{ .target = target, .source = source, .modifier = modifier };
    }
}

/// A left release on `target`, over `source`'s client if any, completing a press made there while clicks trigger on mouse-up.
pub fn release(target: WindowId, source: ?WindowId) void {
    const running = app.g_app orelse return;
    const click = running.pending_click orelse return;
    running.pending_click = null;

    const thumbnail_set = running.rebuilt.thumbnail_set orelse return;
    if (thumbnail_set.config.interaction.click_trigger != .mouse_up or click.target != target or source != click.source) return;
    dispatchClick(running, click.source, click.modifier);
}

/// False when it's Default or fails to load, so the window's own cursor shows.
pub fn applyHoverCursor(window: WindowId) bool {
    const thumbnail_set = app.currentThumbnailSet() orelse return false;
    const shape: cursor.Shape = switch (thumbnail_set.config.interaction.hover_cursor) {
        .default => return false,
        .hand => .hand,
        .crosshair => .crosshair,
        .move => .move,
        .help => .help,
    };
    return cursor.show(window, shape);
}

/// X11 sends a release to the window that was pressed, wherever the pointer has gone since.
fn isInside(window: WindowId, point: Point) bool {
    const size = window.clientSize() orelse {
        slog.debug("Failed to read the size of a clicked window, ignoring the click", .{});
        return false;
    };
    const area: Rect = .fromSized(.{ .left = 0, .top = 0, .width = size.width, .height = size.height });
    return area.containsPoint(point);
}

fn removeDestroyed(own: OwnWindow) void {
    const thumbnail_set = app.currentThumbnailSet() orelse return;
    thumbnail_set.removeDestroyedOverlay(own);
}

/// A thumbnail's only, as the hover zoom takes no input.
fn handleInput(own: OwnWindow, event: WindowEvent) bool {
    const thumbnail_set = app.currentThumbnailSet() orelse return false;
    if (thumbnail_set.thumbnailByWindow(own) == null) return false;
    return handle(own, event);
}

fn redrawExposed(own: OwnWindow) void {
    const thumbnail_set = app.currentThumbnailSet() orelse return;
    thumbnail_set.redrawExposed(own);
}

/// Batched with the hover zoom's raise, so the text is never composited above the zoom in between.
fn raiseTextOverlay(own: OwnWindow) void {
    const thumbnail_set = app.currentThumbnailSet() orelse return;
    const thumbnail = thumbnail_set.thumbnailByWindow(own) orelse return;
    var batch = thumbnail_windows.Batch.begin(1) orelse {
        slog.debug("Failed to begin raising the text overlay", .{});
        return;
    };
    if (!batch.raise(&thumbnail.windows)) {
        slog.debug("Failed to raise the text overlay", .{});
        return;
    }
    if (!thumbnail_set.deferRaiseHoverZoom(&batch)) {
        slog.debug("Failed to raise the hover zoom with the text overlay", .{});
        return;
    }
    batch.end();
}

fn handleDpiChanged(own: OwnWindow, top_left: Point) void {
    const thumbnail_set = app.currentThumbnailSet() orelse return;
    const thumbnail = thumbnail_set.thumbnailByWindow(own) orelse return;
    thumbnail_set.resizeThumbnailIfNeeded(thumbnail, null);
    thumbnail.moveTo(top_left.x, top_left.y, thumbnail.windows.clientSize());
    thumbnail_set.renderThumbnail(thumbnail) catch |err| {
        slog.err("Failed to render thumbnail after DPI change for '{s}': {}", .{ thumbnail.character_name, err });
    };
}

fn handleThumbnailShiftClick(running: *app.App, source: WindowId) void {
    const thumbnail_set = running.rebuilt.thumbnail_set orelse return;

    if (!thumbnail_set.config.exclusion.enable_shift_click_exclude or !thumbnail_set.config.allowsClientMarks()) {
        // A plain click rather than swallowing the input.
        activation.activate(running, source);
        return;
    }

    membership.toggleExclusion(&running.commands(), source);
    // Now rather than on the next tick, so the exclusion shows at once.
    thumbnail_set.renderDirtyThumbnails(null);
}

fn handleThumbnailCtrlClick(running: *app.App, source: WindowId) void {
    const thumbnail_set = running.rebuilt.thumbnail_set orelse return;

    if (!thumbnail_set.config.check_mark.enable_ctrl_click_check or !thumbnail_set.config.allowsClientMarks()) {
        activation.activate(running, source);
        return;
    }

    membership.toggleCheckMark(&running.commands(), source);
    thumbnail_set.renderDirtyThumbnails(null);
}

fn dispatchClick(running: *app.App, source: WindowId, modifier: ClickModifier) void {
    switch (modifier) {
        .none => activation.activate(running, source),
        .shift => handleThumbnailShiftClick(running, source),
        .ctrl => handleThumbnailCtrlClick(running, source),
    }
}

fn handleLeftPress(own: OwnWindow) void {
    const source = thumbnail_windows.sourceOf(own) orelse return;
    press(own.windowId(), source);
}

fn handlePointerMove(own: OwnWindow) void {
    const thumbnail_set = app.currentThumbnailSet() orelse return;
    thumbnail_drag.move(thumbnail_set, own);

    const thumbnail = thumbnail_set.thumbnailByWindow(own) orelse return;
    const shows_zoom = thumbnail_set.config.interaction.hover_zoom_enabled;
    if (thumbnail.is_dragged or (!shows_zoom and !thumbnail_set.config.thumbnail.show_border_when_hovered)) return;

    // Re-armed on every move, since the cursor crosses between the thumbnail and its text overlay.
    if (!own.trackPointerLeave()) slog.debug("Failed to track mouse leave for '{s}'", .{thumbnail.character_name});
    // First, so the zoom copies the hover border from the thumbnail's settings.
    thumbnail_set.setHovered(thumbnail, true);
    if (shows_zoom) thumbnail_set.showHoverZoom(thumbnail);
}

/// The input a thumbnail's two windows handle identically; false for an event left to the OS.
fn handle(own: OwnWindow, event: WindowEvent) bool {
    switch (event) {
        .left_press => handleLeftPress(own),
        .left_release => |point| release(own.windowId(), if (isInside(own.windowId(), point)) thumbnail_windows.sourceOf(own) else null),
        .right_press => |point| if (app.currentThumbnailSet()) |thumbnail_set| thumbnail_drag.start(thumbnail_set, own, point),
        // Losing the capture mid-drag, e.g. to UAC or Win+L, ends the drag where it got to; releasing the capture sends this too, which `end` ignores.
        .right_release, .capture_lost => if (app.currentThumbnailSet()) |thumbnail_set| thumbnail_drag.end(thumbnail_set, own),
        .pointer_move => handlePointerMove(own),
        .pointer_leave => if (app.currentThumbnailSet()) |thumbnail_set| thumbnail_set.checkHover(),
        .set_cursor => return applyHoverCursor(own.windowId()),
        .wheel, .key_press, .text_input, .focus_lost, .resized, .paint, .close_requested, .timer, .move_ended, .caption_double_click => return false,
    }
    return true;
}
