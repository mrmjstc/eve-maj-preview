//! The pointer's shape, defined on the window so the X server shows it there.
const std = @import("std");
const cursor = @import("../cursor.zig");
const window_id = @import("../window_id.zig");
const connection_mod = @import("connection.zig");
const handles = @import("handles.zig");
const thumbnail_stage = @import("thumbnail_stage.zig");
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
    window: xlib.Window,
    /// Null for the parent's cursor.
    shape: ?Shape,
};

/// Made on first use and freed with the connection; main thread only.
var g_font_cursors: std.EnumArray(Shape, xlib.Cursor) = .initFill(.none);
/// The last definition, so a pointer move doesn't send the same one again; main thread only.
var g_defined: ?Defined = null;

pub fn show(window: WindowId, shape: Shape) bool {
    const connection = connection_mod.current() orelse return false;
    const wanted: Defined = .{ .window = thumbnail_stage.pointedWindow(handles.windowOf(window)), .shape = shape };
    if (std.meta.eql(g_defined, wanted)) return true;
    if (g_font_cursors.get(shape) == .none) g_font_cursors.set(shape, xlib.XCreateFontCursor(connection.display, FONT_SHAPES.get(shape)));
    _ = xlib.XDefineCursor(connection.display, wanted.window, g_font_cursors.get(shape));
    g_defined = wanted;
    return true;
}

pub fn reset(window: WindowId) void {
    const connection = connection_mod.current() orelse return;
    const wanted: Defined = .{ .window = thumbnail_stage.pointedWindow(handles.windowOf(window)), .shape = null };
    if (std.meta.eql(g_defined, wanted)) return;
    _ = xlib.XUndefineCursor(connection.display, wanted.window);
    g_defined = wanted;
}
