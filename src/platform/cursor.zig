//! The pointer's shape over one of the app's own windows: set at once on Windows, as WM_SETCURSOR asks, and defined on the window on X11.
const std = @import("std");
const builtin = @import("builtin");
const win32 = @import("win32.zig");
const window_id = @import("window_id.zig");
const xlib = @import("x11/xlib.zig");
const x11_connection = @import("x11/connection.zig");

const WindowId = window_id.WindowId;

const CURSOR_IDS: std.EnumArray(Shape, win32.LPCSTR) = .init(.{
    .hand = win32.IDC_HAND,
    .crosshair = win32.IDC_CROSS,
    .move = win32.IDC_SIZEALL,
    .help = win32.IDC_HELP,
});
const FONT_SHAPES: std.EnumArray(Shape, c_uint) = .init(.{
    .hand = xlib.XC_hand2,
    .crosshair = xlib.XC_crosshair,
    .move = xlib.XC_fleur,
    .help = xlib.XC_question_arrow,
});

pub const Shape = enum { hand, crosshair, move, help };

const Defined = struct {
    window: WindowId,
    /// Null for the parent's cursor.
    shape: ?Shape,
};

/// X11's, made on first use and freed with the connection; main thread only, as is every global here.
var g_font_cursors: std.EnumArray(Shape, xlib.Cursor) = .initFill(xlib.None);
/// X11's last definition, so a pointer move doesn't send the same one again.
var g_defined: ?Defined = null;

/// False if it couldn't be shown, so Windows falls back to the class cursor.
pub fn show(window: WindowId, shape: Shape) bool {
    if (builtin.os.tag == .windows) {
        // SetCursor(null) hides the cursor, so a failed load must fall back to the class cursor.
        const cursor = win32.LoadCursorA(null, CURSOR_IDS.get(shape)) orelse return false;
        _ = win32.SetCursor(cursor);
        return true;
    }
    const connection = x11_connection.current() orelse return false;
    if (std.meta.eql(g_defined, Defined{ .window = window, .shape = shape })) return true;
    if (g_font_cursors.get(shape) == xlib.None) g_font_cursors.set(shape, xlib.XCreateFontCursor(connection.display, FONT_SHAPES.get(shape)));
    _ = xlib.XDefineCursor(connection.display, window.toInt(), g_font_cursors.get(shape));
    g_defined = .{ .window = window, .shape = shape };
    return true;
}

/// X11 only: back to the parent's cursor; Windows shows the class cursor itself.
pub fn reset(window: WindowId) void {
    if (builtin.os.tag == .windows) return;
    const connection = x11_connection.current() orelse return;
    if (std.meta.eql(g_defined, Defined{ .window = window, .shape = null })) return;
    _ = xlib.XUndefineCursor(connection.display, window.toInt());
    g_defined = .{ .window = window, .shape = null };
}
