//! The Map Panel's window procedure on Windows: Windows' frame with the panel's own title bar in it, and the move loop's drags snapped.
const win32 = @import("../../platform/windows/win32.zig");
const event_decoder = @import("../../platform/windows/event_decoder.zig");
const gdi_overlay = @import("../../platform/windows/gdi_overlay.zig");
const windows_panel_window = @import("../../platform/windows/panel_window.zig");
const topmost = @import("../../platform/windows/topmost.zig");
const map_panel_mod = @import("../map_panel.zig");
const move_loop = @import("windows/move_loop.zig");
const title_bar_frame = @import("windows/title_bar_frame.zig");

const MapPanel = map_panel_mod.MapPanel;

pub const PanelDrag = move_loop.PanelDrag;

/// Windows' frame needs a window procedure of its own.
pub const Class = gdi_overlay.WindowClass(map_panel_mod.WINDOW_CLASS_NAME, windowProc);

/// Nothing until the window is attached.
fn titleBarFrameOutcome(owner: ?*MapPanel, hwnd: win32.HWND, msg: win32.UINT, wParam: win32.WPARAM, lParam: win32.LPARAM) title_bar_frame.Outcome {
    const map_panel = owner orelse return .{};
    const window = if (map_panel.window) |*open| open else return .{};
    return title_bar_frame.handleMessage(&window.title_bar, hwnd, msg, wParam, lParam);
}

fn windowProc(hwnd: win32.HWND, msg: win32.UINT, wParam: win32.WPARAM, lParam: win32.LPARAM) callconv(.c) win32.LRESULT {
    if (msg == win32.WM_NCCALCSIZE) return windows_panel_window.calcClientArea(hwnd, wParam, lParam);
    // Being activated lifts it over every topmost window, the settings window included.
    if (msg == win32.WM_ACTIVATE and wParam & 0xFFFF != win32.WA_INACTIVE) topmost.restoreCeiling();
    // Messages sent while the window is created come before it's attached.
    const owner = windows_panel_window.ownerOf(MapPanel, hwnd);
    const frame_outcome = titleBarFrameOutcome(owner, hwnd, msg, wParam, lParam);
    if (frame_outcome.needs_redraw) {
        if (owner) |map_panel| map_panel.redrawAfterInput();
    }
    if (frame_outcome.result) |result| return result;
    // The title bar hit-tests the frame.
    if (msg != win32.WM_NCHITTEST) {
        const thumbnail_set = if (owner) |map_panel| map_panel.host.thumbnail_set() else null;
        const panel_drag = if (owner) |map_panel| &map_panel.panel_drag else null;
        if (move_loop.handleMessage(panel_drag, thumbnail_set, hwnd, msg, wParam, lParam)) |result| return result;
    }
    const map_panel = owner orelse return win32.DefWindowProcA(hwnd, msg, wParam, lParam);
    const window = if (map_panel.window) |*open| open else return win32.DefWindowProcA(hwnd, msg, wParam, lParam);
    switch (msg) {
        win32.WM_SYSCOMMAND => {
            // A title bar drag asks to move by this, so a locked map stays put; sizing still works.
            if (wParam & 0xFFF0 == win32.SC_MOVE and window.config.map_panel.lock_position) return 0;
            return win32.DefWindowProcA(hwnd, msg, wParam, lParam);
        },
        win32.WM_GETMINMAXINFO => {
            const minimum = window.panel.minimumOuterSize() orelse return win32.DefWindowProcA(hwnd, msg, wParam, lParam);
            win32.lparamToPtr(win32.MINMAXINFO, lParam).ptMinTrackSize = .{ .x = minimum.width, .y = minimum.height };
            return 0;
        },
        else => {},
    }
    const event = event_decoder.fromMessage(msg, wParam, lParam) orelse return win32.DefWindowProcA(hwnd, msg, wParam, lParam);
    if (!map_panel.handle(window, event)) return win32.DefWindowProcA(hwnd, msg, wParam, lParam);
    return event_decoder.handledResult(event);
}
