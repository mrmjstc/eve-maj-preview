//! The update splash: the app mark, centred on the primary screen while a startup update installs; main thread only.
const builtin = @import("builtin");
const app_mark = @import("../app_mark.zig");
const log = @import("../log.zig");

const slog = log.Scoped("splash");

const impl = switch (builtin.os.tag) {
    .windows => @import("windows/splash.zig"),
    .linux => @import("x11/splash.zig"),
    else => @compileError("Unsupported OS"),
};

/// How many rows, from the bottom, the mark was last drawn in colour; showProgress redraws only when it changes.
var g_coloured_rows: u32 = 0;

/// Grey until showProgress colours it in; click-through and never activated, so it doesn't steal focus from a client.
pub fn show() void {
    g_coloured_rows = 0;
    impl.show() catch |err| slog.warn("Failed to show the splash screen: {}", .{err});
}

/// Colours the mark in from the bottom up as `fraction` goes from 0 to 1.
pub fn showProgress(fraction: f32) void {
    const coloured_rows = app_mark.splashColouredRows(fraction);
    if (coloured_rows == g_coloured_rows) return;
    impl.showProgress(coloured_rows) catch |err| {
        slog.warn("Failed to show the update's progress on the splash screen: {}", .{err});
        return;
    };
    g_coloured_rows = coloured_rows;
}

pub fn close() void {
    impl.close();
}
