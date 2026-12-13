//! The pointer's shape, defined on the window so the X server shows it there.
const std = @import("std");
const cursor = @import("../cursor.zig");
const window_id = @import("../window_id.zig");
const connection_mod = @import("connection.zig");
const xlib = @import("xlib.zig");

const Shape = cursor.Shape;
const WindowId = window_id.WindowId;

const FONT_SHAPES: std.EnumArray(Shape, c_uint) = .init(.{
    .hand = xlib.XC_hand2,
    .crosshair = xlib.XC_crosshair,
    .move = xlib.XC_fleur,
    .help = xlib.XC_question_arrow,
});

const Defined = struct {
    window: WindowId,
    /// Null for the parent's cursor.
    shape: ?Shape,
};

/// Made on first use and freed with the connection; main thread only, as is every global here.
var g_font_cursors: std.EnumArray(Shape, xlib.Cursor) = .initFill(xlib.None);
/// The last definition, so a pointer move doesn't send the same one again.
var g_defined: ?Defined = null;

pub fn show(window: WindowId, shape: Shape) bool {
    const connection = connection_mod.current() orelse return false;
    if (std.meta.eql(g_defined, Defined{ .window = window, .shape = shape })) return true;
    if (g_font_cursors.get(shape) == xlib.None) g_font_cursors.set(shape, xlib.XCreateFontCursor(connection.display, FONT_SHAPES.get(shape)));
    _ = xlib.XDefineCursor(connection.display, window.toInt(), g_font_cursors.get(shape));
    g_defined = .{ .window = window, .shape = shape };
    return true;
}

pub fn reset(window: WindowId) void {
    const connection = connection_mod.current() orelse return;
    if (std.meta.eql(g_defined, Defined{ .window = window, .shape = null })) return;
    _ = xlib.XUndefineCursor(connection.display, window.toInt());
    g_defined = .{ .window = window, .shape = null };
}
