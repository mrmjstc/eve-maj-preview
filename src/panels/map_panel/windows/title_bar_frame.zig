//! The title bar's part of the Map Panel's window frame on Windows: hit-testing, the maximize button Snap Layouts opens over, and covering Windows' own bar.
const win32 = @import("../../../platform/windows/win32.zig");
const panel_window = @import("../../../platform/windows/panel_window.zig");
const geometry = @import("../../../util/geometry.zig");
const title_bar = @import("../../title_bar.zig");
const log = @import("../../../log.zig");

const TitleBar = title_bar.TitleBar;
const slog = log.Scoped("title_bar");

/// What a frame message did to the title bar.
pub const Outcome = struct {
    /// What the window procedure returns; null leaves the message to the window's own handling.
    result: ?win32.LRESULT = null,
    needs_redraw: bool = false,
};

/// Before the window's own handling of every message but WM_NCCALCSIZE.
pub fn handleMessage(bar: *TitleBar, hwnd: win32.HWND, msg: win32.UINT, wParam: win32.WPARAM, lParam: win32.LPARAM) Outcome {
    switch (msg) {
        win32.WM_NCHITTEST => return .{ .result = hitTest(hwnd, wParam, lParam) },
        win32.WM_NCACTIVATE => {
            const result = win32.DefWindowProcA(hwnd, msg, wParam, lParam);
            // DefWindowProcA paints Windows' own title bar over this one in a window only just shown.
            _ = win32.InvalidateRect(hwnd, null, win32.FALSE);
            _ = win32.UpdateWindow(hwnd);
            return .{ .result = result };
        },
        win32.WM_NCMOUSEMOVE => {
            // Windows' own button, as hitTest reports it, so Snap Layouts opens over it.
            const is_over_maximize = win32.hitTestResult(wParam) == win32.HTMAXBUTTON;
            // Asked for again on each move, as asking twice changes nothing and each leave ends it.
            if (is_over_maximize) _ = win32.trackFrameMouseLeave(hwnd);
            const needs_redraw = bar.setHovered(if (is_over_maximize) .maximize else null);
            return .{ .result = if (is_over_maximize) 0 else null, .needs_redraw = needs_redraw };
        },
        win32.WM_NCMOUSELEAVE => return .{ .needs_redraw = title_bar.isButton(bar.hovered, .maximize) and bar.setHovered(null) },
        win32.WM_NCLBUTTONDOWN, win32.WM_NCLBUTTONDBLCLK => {
            // Left to Windows, its press would draw its own button.
            if (win32.hitTestResult(wParam) != win32.HTMAXBUTTON) return .{};
            _ = win32.SetCapture(hwnd);
            bar.pressed = .maximize;
            return .{ .result = 0, .needs_redraw = true };
        },
        else => return .{},
    }
}

/// Windows' frame, the bar's buttons, and the rest of the bar to drag the window by.
fn hitTest(hwnd: win32.HWND, wParam: win32.WPARAM, lParam: win32.LPARAM) win32.LRESULT {
    const frame_hit = panel_window.hitTestFrame(hwnd, wParam, lParam);
    if (frame_hit != win32.HTCLIENT) return frame_hit;
    var point: geometry.Point = .{ .x = win32.lparamX(lParam), .y = win32.lparamY(lParam) };
    _ = win32.ScreenToClient(hwnd, &point);
    if (point.y >= title_bar.HEIGHT) return win32.HTCLIENT;
    var client: geometry.Rect = undefined;
    if (!win32.toBool(win32.GetClientRect(hwnd, &client))) {
        slog.warn("Failed to read the title bar's width, so its buttons can't be clicked: error {d}", .{win32.GetLastError()});
        return win32.HTCAPTION;
    }
    const button = title_bar.buttonAt(client.right, point) orelse return win32.HTCAPTION;
    return if (button == .maximize) win32.HTMAXBUTTON else win32.HTCLIENT;
}
