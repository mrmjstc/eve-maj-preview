//! Mouse input on a thumbnail and its text overlay: clicks, drags, the hover cursor and hover zoom; the client list's rows share its clicks and cursor.
const win32 = @import("../platform/win32.zig");
const input_state = @import("../platform/input_state.zig");
const topmost = @import("../platform/topmost.zig");
const window_event = @import("../platform/window_event.zig");
const window_id = @import("../platform/window_id.zig");
const app = @import("../app.zig");
const membership = @import("../hotkeys/membership.zig");
const activation = @import("activation.zig");
const thumbnail_drag = @import("../drag/thumbnail.zig");
const window = @import("../thumbnail/window.zig");
const log = @import("../log.zig");

const WindowEvent = window_event.WindowEvent;
const WindowId = window_id.WindowId;
const slog = log.Scoped("thumbnail_input");

const ClickModifier = enum { none, shift, ctrl };

/// A left press waiting for its release when clicks trigger on mouse-up; right-click drags instead.
const ClickState = struct {
    is_pending: bool = false,
    target: ?WindowId = null,
    source: ?WindowId = null,
    modifier: ClickModifier = .none,
};

var g_click_state: ClickState = .{};

/// A left press on `target` for `source`'s client: activates it, or with Shift or Ctrl toggles its exclusion or check mark.
pub fn press(target: WindowId, source: WindowId) void {
    const thumbnail_set = app.currentThumbnailSet() orelse return;
    // Shift first, so Ctrl+Shift+click still excludes as it did before Ctrl+click had a use.
    const modifier: ClickModifier = if (input_state.isShiftDown()) .shift else if (input_state.isCtrlDown()) .ctrl else .none;

    if (thumbnail_set.config.interaction.click_trigger == .mouse_down) {
        dispatchClick(source, modifier);
    } else {
        g_click_state = .{
            .is_pending = true,
            .target = target,
            .source = source,
            .modifier = modifier,
        };
    }
}

/// A left release on `target`, completing a press made there while clicks trigger on mouse-up.
pub fn release(target: WindowId) void {
    const click = g_click_state;
    g_click_state = .{};

    const thumbnail_set = app.currentThumbnailSet() orelse return;
    if (thumbnail_set.config.interaction.click_trigger != .mouse_up or !click.is_pending or click.target != target) return;
    if (click.source) |source| dispatchClick(source, click.modifier);
}

/// False when it's Default or fails to load, so Windows sets the class cursor.
pub fn applyHoverCursor() bool {
    const thumbnail_set = app.currentThumbnailSet() orelse return false;
    const resource: win32.LPCSTR = switch (thumbnail_set.config.interaction.hover_cursor) {
        .default => return false,
        .hand => win32.IDC_HAND,
        .crosshair => win32.IDC_CROSS,
        .move => win32.IDC_SIZEALL,
        .help => win32.IDC_HELP,
    };
    // SetCursor(null) hides the cursor, so a failed load must fall back to the class cursor.
    const cursor = win32.LoadCursorA(null, resource) orelse return false;
    _ = win32.SetCursor(cursor);
    return true;
}

pub fn windowProc(hwnd: win32.HWND, msg: win32.UINT, wParam: win32.WPARAM, lParam: win32.LPARAM) callconv(.c) win32.LRESULT {
    switch (msg) {
        win32.WM_ACTIVATE => raiseTextOverlay(hwnd),
        // The hover zoom shares the class but isn't a thumbnail, so it keeps the class's black brush.
        win32.WM_ERASEBKGND => if (wParam != 0) {
            const thumbnail_set = app.currentThumbnailSet() orelse return win32.DefWindowProcA(hwnd, msg, wParam, lParam);
            const thumbnail = thumbnail_set.getThumbnailByOverlayHwnd(hwnd) orelse return win32.DefWindowProcA(hwnd, msg, wParam, lParam);
            thumbnail.fillBackground(@ptrFromInt(wParam));
            return 1;
        },
        win32.WM_DPICHANGED => {
            // Position only; resizeThumbnailIfNeeded re-derives the size from our own scale formula.
            const suggested = win32.lparamToPtr(win32.RECT, lParam);
            const thumbnail_set = app.currentThumbnailSet() orelse return 0;
            const thumbnail = thumbnail_set.getThumbnailByOverlayHwnd(hwnd) orelse return 0;
            thumbnail_set.resizeThumbnailIfNeeded(thumbnail, null);

            var rect: win32.RECT = undefined;
            const size: ?window.Size = if (win32.toBool(win32.GetClientRect(thumbnail.hwnd, &rect))) .{ .width = rect.right, .height = rect.bottom } else null;
            thumbnail.moveTo(suggested.left, suggested.top, size);

            thumbnail_set.renderThumbnail(thumbnail) catch |err| {
                slog.err("Failed to render thumbnail after DPI change for '{s}': {}", .{ thumbnail.character_name, err });
            };
            return 0;
        },
        else => {},
    }
    return dispatch(false, hwnd, msg, wParam, lParam);
}

/// The EVENT_OBJECT_DESTROY hook ThumbnailSet.init sets on our own process's windows.
pub fn windowDestroyProc(_: win32.HWINEVENTHOOK, _: win32.DWORD, hwnd: win32.HWND, _: win32.LONG, _: win32.LONG, _: win32.DWORD, _: win32.DWORD) callconv(.c) void {
    const thumbnail_set = app.currentThumbnailSet() orelse return;
    thumbnail_set.removeDestroyedOverlay(hwnd);
}

pub fn textWindowProc(hwnd: win32.HWND, msg: win32.UINT, wParam: win32.WPARAM, lParam: win32.LPARAM) callconv(.c) win32.LRESULT {
    return dispatch(true, hwnd, msg, wParam, lParam);
}

fn dispatch(is_text_overlay: bool, hwnd: win32.HWND, msg: win32.UINT, wParam: win32.WPARAM, lParam: win32.LPARAM) win32.LRESULT {
    const event = WindowEvent.fromMessage(msg, wParam, lParam) orelse return win32.DefWindowProcA(hwnd, msg, wParam, lParam);
    if (!handle(.fromHwnd(hwnd), event, is_text_overlay)) return win32.DefWindowProcA(hwnd, msg, wParam, lParam);
    return event.handledResult();
}

/// Batched with the hover zoom's raise, so the text is never composited above the zoom in between.
fn raiseTextOverlay(hwnd: win32.HWND) void {
    const text_hwnd = win32.linkedWindow(hwnd) orelse return;
    var hdwp = win32.BeginDeferWindowPos(3) orelse {
        slog.debug("Failed to begin raising the text overlay", .{});
        return;
    };
    hdwp = win32.deferRaiseTopmost(hdwp, text_hwnd) orelse {
        slog.debug("Failed to raise the text overlay", .{});
        return;
    };
    if (app.currentThumbnailSet()) |thumbnail_set| {
        hdwp = thumbnail_set.deferRaiseHoverZoom(hdwp) orelse {
            slog.debug("Failed to raise the hover zoom with the text overlay", .{});
            return;
        };
    }
    _ = win32.EndDeferWindowPos(hdwp);
    topmost.restoreCeiling();
}

fn handleThumbnailShiftClick(running: *app.App, source: WindowId) void {
    const thumbnail_set = running.rebuilt.thumbnail_set orelse return;

    if (!thumbnail_set.config.exclusion.enable_shift_click_exclude) {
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

    if (!thumbnail_set.config.check_mark.enable_ctrl_click_check) {
        activation.activate(running, source);
        return;
    }

    membership.toggleCheckMark(&running.commands(), source);
    thumbnail_set.renderDirtyThumbnails(null);
}

fn dispatchClick(source: WindowId, modifier: ClickModifier) void {
    const running = app.g_app orelse return;
    switch (modifier) {
        .none => activation.activate(running, source),
        .shift => handleThumbnailShiftClick(running, source),
        .ctrl => handleThumbnailCtrlClick(running, source),
    }
}

fn handleLeftPress(hwnd: win32.HWND) void {
    const source_hwnd = window.sourceHwnd(hwnd) orelse return;
    press(.fromHwnd(hwnd), .fromHwnd(source_hwnd));
}

fn handlePointerMove(hwnd: win32.HWND) void {
    const thumbnail_set = app.currentThumbnailSet() orelse return;
    thumbnail_drag.move(thumbnail_set, hwnd);

    const thumbnail = thumbnail_set.getThumbnailByOverlayHwnd(hwnd) orelse return;
    if (!thumbnail_set.config.interaction.hover_zoom_enabled or thumbnail.is_dragged) return;

    // Re-armed on every move, since the cursor crosses between the thumbnail and its text overlay.
    if (!win32.trackMouseLeave(hwnd)) slog.debug("Failed to track mouse leave for '{s}'", .{thumbnail.character_name});
    thumbnail_set.showHoverZoom(thumbnail);
}

/// The input a thumbnail and its text overlay handle identically; false for an event left to the OS.
fn handle(overlay: WindowId, event: WindowEvent, is_text_overlay: bool) bool {
    const hwnd = overlay.toHwnd();
    switch (event) {
        .left_press => handleLeftPress(hwnd),
        .left_release => release(overlay),
        .right_press => |point| if (app.currentThumbnailSet()) |thumbnail_set| thumbnail_drag.start(thumbnail_set, hwnd, point),
        // Capture lost mid-drag, e.g. to UAC or Win+L, ends it where it got to; end ignores the one releasing the capture sends.
        .right_release, .capture_lost => {
            // A drag started on the text overlay still saves the thumbnail's position.
            const thumbnail_hwnd = (if (is_text_overlay) win32.linkedWindow(hwnd) else hwnd) orelse return true;
            const thumbnail_set = app.currentThumbnailSet() orelse return true;
            thumbnail_drag.end(thumbnail_set, hwnd, thumbnail_hwnd);
        },
        .pointer_move => handlePointerMove(hwnd),
        .pointer_leave => if (app.currentThumbnailSet()) |thumbnail_set| thumbnail_set.checkHoverZoom(),
        .set_cursor => return applyHoverCursor(),
        .wheel, .key_press, .text_input, .focus_lost, .resized, .paint, .close_requested, .timer, .move_ended, .caption_double_click => return false,
    }
    return true;
}
