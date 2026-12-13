//! X11's update splash: the app mark as an ARGB override-redirect window, centred on the primary monitor's work area; main thread only.
const xlib = @import("xlib.zig");
const argb_window = @import("argb_window.zig");
const connection_mod = @import("connection.zig");
const displays = @import("displays.zig");
const popup_window = @import("popup_window.zig");
const app_mark = @import("../../app_mark.zig");
const geometry = @import("../../util/geometry.zig");
const log = @import("../../log.zig");

const ArgbWindow = argb_window.ArgbWindow;
const Connection = connection_mod.Connection;
const slog = log.Scoped("splash");

const MARK_SIZE = app_mark.SPLASH_SIZE;

/// Null while the splash isn't showing.
var g_window: ?ArgbWindow = null;
/// How many rows, from the bottom, the mark was last drawn in colour; showProgress redraws only when it changes.
var g_coloured_rows: u32 = 0;
/// Static, as it's too large for the stack.
var g_mark: app_mark.SplashMark = undefined;

pub fn show() void {
    const connection = connection_mod.current() orelse return;
    g_coloured_rows = 0;
    g_window = createWindow(connection) catch |err| {
        slog.warn("Failed to show the splash screen: {}", .{err});
        return;
    };
}

pub fn showProgress(fraction: f32) void {
    const window = g_window orelse return;
    const connection = connection_mod.current() orelse return;
    const coloured_rows = app_mark.splashColouredRows(fraction);
    if (coloured_rows == g_coloured_rows) return;
    present(connection, window, coloured_rows) catch |err| {
        slog.warn("Failed to show the update's progress on the splash screen: {}", .{err});
        return;
    };
    g_coloured_rows = coloured_rows;
}

pub fn close() void {
    const window = g_window orelse return;
    const connection = connection_mod.current() orelse return;
    window.destroy(connection);
    connection.flush();
    g_window = null;
}

fn createWindow(connection: *const Connection) !ArgbWindow {
    var buffer: [displays.MAX_MONITORS]displays.Monitor = undefined;
    const monitors = displays.list(&buffer);
    const screen = if (monitors.len > 0) monitors[0].rect else displays.screenRect();
    const work_area = displays.workArea(screen);
    const position: geometry.Point = .{
        .x = work_area.left + @divTrunc(work_area.width() - MARK_SIZE, 2),
        .y = work_area.top + @divTrunc(work_area.height() - MARK_SIZE, 2),
    };

    const window: ArgbWindow = try .create(connection, position, .{ .width = MARK_SIZE, .height = MARK_SIZE }, "EVE-Maj Preview", .popup);
    errdefer window.destroy(connection);
    popup_window.setClickThrough(connection, window.window, true);
    _ = xlib.XMapRaised(connection.display, window.window);
    // An override-redirect window is mapped once the server has the request, and pixels put before then are lost.
    _ = xlib.XSync(connection.display, 0);
    try present(connection, window, g_coloured_rows);
    return window;
}

/// Rows above the bottom `coloured_rows` are grey.
fn present(connection: *const Connection, window: ArgbWindow, coloured_rows: u32) !void {
    try app_mark.unpackSplash(&g_mark, coloured_rows);
    try window.present(connection, .{ .pixels = &g_mark, .width = MARK_SIZE, .height = MARK_SIZE });
    connection.flush();
}
