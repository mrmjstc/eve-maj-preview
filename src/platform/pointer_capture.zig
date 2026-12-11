//! Keeping the pointer's events on one of the app's own windows while a drag runs, wherever the pointer goes.
const builtin = @import("builtin");
const win32 = @import("win32.zig");
const thumbnail_windows = @import("thumbnail_windows.zig");
const pointer = @import("x11/pointer.zig");
const log = @import("../log.zig");

const OwnWindow = thumbnail_windows.OwnWindow;
const slog = log.Scoped("pointer_capture");

pub fn capture(window: OwnWindow) void {
    if (builtin.os.tag == .windows) {
        _ = win32.SetCapture(window);
        return;
    }
    if (!pointer.grab(window)) slog.warn("Failed to grab the pointer for a drag, so it ends if the pointer leaves the window", .{});
}

pub fn release() void {
    if (builtin.os.tag == .windows) {
        _ = win32.ReleaseCapture();
        return;
    }
    pointer.ungrab();
}
