//! Keeping the pointer's events on one of the app's own windows while a drag runs, wherever the pointer goes.
const builtin = @import("builtin");
const window_id = @import("window_id.zig");
const log = @import("../log.zig");

const OwnWindow = window_id.OwnWindow;
const slog = log.Scoped("pointer_capture");

const impl = switch (builtin.target.os.tag) {
    .windows => @import("windows/pointer_capture.zig"),
    .linux => @import("x11/pointer.zig"),
    .macos => @import("macos/pointer.zig"),
    else => @compileError("Unsupported OS"),
};

pub fn capture(window: OwnWindow) void {
    if (!impl.grab(window)) slog.warn("Failed to grab the pointer for a drag, so it ends if the pointer leaves the window", .{});
}

pub fn release() void {
    impl.ungrab();
}
