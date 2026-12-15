//! X11's splash: an ARGB override-redirect window, centred on the primary monitor's work area; main thread only.
const xlib = @import("xlib.zig");
const argb_window = @import("argb_window.zig");
const connection_mod = @import("connection.zig");
const displays = @import("displays.zig");
const popup_window = @import("popup_window.zig");
const geometry = @import("../../util/geometry.zig");
const pixel_buffer = @import("../../util/pixel_buffer.zig");

const ArgbWindow = argb_window.ArgbWindow;
const Canvas = pixel_buffer.Canvas;
const Connection = connection_mod.Connection;

/// Null while the splash isn't showing.
var g_window: ?ArgbWindow = null;

pub fn show(image: Canvas) !void {
    const connection = connection_mod.current() orelse return error.MissingConnection;
    g_window = try createWindow(connection, image);
}

pub fn present(image: Canvas) !void {
    const window = g_window orelse return;
    const connection = connection_mod.current() orelse return;
    try presentOn(connection, window, image);
}

pub fn close() void {
    var window = g_window orelse return;
    const connection = connection_mod.current() orelse return;
    window.deinit(connection);
    connection.flush();
    g_window = null;
}

fn createWindow(connection: *const Connection, image: Canvas) !ArgbWindow {
    var buffer: [displays.MAX_MONITORS]displays.Monitor = undefined;
    const monitors = displays.list(&buffer);
    const screen = if (monitors.len > 0) monitors[0].rect else displays.screenRect();
    const work_area = displays.workArea(screen);
    const size: geometry.Size = .{ .width = @intCast(image.width), .height = @intCast(image.height) };
    const position: geometry.Point = .{
        .x = work_area.left + @divTrunc(work_area.width() - size.width, 2),
        .y = work_area.top + @divTrunc(work_area.height() - size.height, 2),
    };

    var window: ArgbWindow = try .init(connection, position, size, "EVE-Maj Preview", .popup);
    errdefer window.deinit(connection);
    popup_window.setClickThrough(connection, window.window, true);
    _ = xlib.XMapRaised(connection.display, window.window);
    // An override-redirect window is mapped once the server has the request, and pixels put before then are lost.
    _ = xlib.XSync(connection.display, 0);
    try presentOn(connection, window, image);
    return window;
}

fn presentOn(connection: *const Connection, window: ArgbWindow, image: Canvas) !void {
    try window.present(connection, image);
    connection.flush();
}
