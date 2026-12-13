//! Keeping the pointer's events on one of the app's own windows while a drag runs, wherever the pointer goes.
const builtin = @import("builtin");
const thumbnail_windows = @import("thumbnail_windows.zig");
const log = @import("../log.zig");

const OwnWindow = thumbnail_windows.OwnWindow;
const slog = log.Scoped("pointer_capture");

const impl = switch (builtin.os.tag) {
    .windows => @import("windows/pointer_capture.zig"),
    .linux => @import("x11/pointer.zig"),
    else => @compileError("Unsupported OS"),
};

pub fn capture(window: OwnWindow) void {
    if (!impl.grab(window)) slog.warn("Failed to grab the pointer for a drag, so it ends if the pointer leaves the window", .{});
}

pub fn release() void {
    impl.ungrab();
}
