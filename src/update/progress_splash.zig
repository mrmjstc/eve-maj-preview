//! The splash a startup update shows: the app mark, grey above how far the download has got; main thread only.
const splash = @import("../platform/splash.zig");
const app_mark = @import("../app_mark.zig");
const pixel_buffer = @import("../util/pixel_buffer.zig");
const log = @import("../log.zig");

const slog = log.Scoped("progress_splash");

/// Static, as it's too large for the stack.
var g_mark: app_mark.SplashMark = undefined;
/// How many rows, from the bottom, the mark was last drawn in colour; showProgress redraws only when it changes.
var g_colored_rows: u32 = 0;

/// Grey until showProgress colours it in.
pub fn show() void {
    g_colored_rows = 0;
    showMark() catch |err| slog.warn("Failed to show the splash screen: {}", .{err});
}

/// Colours the mark in from the bottom up as `fraction` goes from 0 to 1.
pub fn showProgress(fraction: f32) void {
    const colored_rows = app_mark.splashColoredRows(fraction);
    if (colored_rows == g_colored_rows) return;
    presentMark(colored_rows) catch |err| {
        slog.warn("Failed to show the update's progress on the splash screen: {}", .{err});
        return;
    };
    g_colored_rows = colored_rows;
}

pub fn close() void {
    splash.close();
}

fn showMark() !void {
    try splash.show(try drawMark(0));
}

fn presentMark(colored_rows: u32) !void {
    try splash.present(try drawMark(colored_rows));
}

fn drawMark(colored_rows: u32) !pixel_buffer.Canvas {
    try app_mark.unpackSplash(&g_mark, colored_rows);
    return .{ .pixels = &g_mark, .width = app_mark.SPLASH_SIZE, .height = app_mark.SPLASH_SIZE };
}
