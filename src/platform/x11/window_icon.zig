//! Puts the app's icon on its own windows, for desktops that find no menu entry to take it from.
const std = @import("std");
const xlib = @import("xlib.zig");
const connection_mod = @import("connection.zig");
const log = @import("../../log.zig");

const Connection = connection_mod.Connection;
const slog = log.Scoped("window_icon");

/// The icon's width and height in pixels; desktops scale it to the sizes they show.
const SIZE = 128;

/// Straight 0xAARRGGBB, SIZE pixels a row.
pub const Pixels = [SIZE * SIZE]u32;
/// Fills in the icon; doesn't log.
pub const Source = *const fn (pixels: *Pixels) anyerror!void;

/// Main thread only; windows get no icon until setSource.
var g_source: ?Source = null;

/// `source` is called for each window, so the icon isn't kept in memory in between.
pub fn setSource(source: Source) void {
    g_source = source;
}

pub fn apply(connection: *const Connection, window: xlib.Window) void {
    const source = g_source orelse return;
    var pixels: Pixels = undefined;
    source(&pixels) catch |err| {
        slog.warn("Failed to unpack the app's icon, so a window goes without it: {}", .{err});
        return;
    };
    // Xlib takes a 32-bit property's items as C longs.
    var items: [2 + pixels.len]c_ulong = undefined;
    items[0] = SIZE;
    items[1] = SIZE;
    for (items[2..], pixels) |*item, pixel| item.* = pixel;
    _ = xlib.XChangeProperty(connection.display, window, connection.atoms.net_wm_icon, xlib.XA_CARDINAL, 32, xlib.PropModeReplace, std.mem.sliceAsBytes(&items).ptr, items.len);
}
