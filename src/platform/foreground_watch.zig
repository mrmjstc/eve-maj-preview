//! Hears when a window comes to the foreground: a WinEvent hook on Windows, and _NET_ACTIVE_WINDOW changes on X11.
const builtin = @import("builtin");
const window_id = @import("window_id.zig");

const WindowId = window_id.WindowId;

const impl = switch (builtin.target.os.tag) {
    .windows => @import("windows/foreground_watch.zig"),
    .linux => @import("x11/foreground_watch.zig"),
    .macos => @import("macos/foreground_watch.zig"),
    else => @compileError("Unsupported OS"),
};

/// Runs on the main thread; `window` is null when the foreground moved to no window.
pub const Handler = *const fn (window: ?WindowId) void;

/// One at a time, as the OS's callback reaches the handler through a global.
pub const ForegroundWatch = struct {
    impl: impl.ForegroundWatch,

    /// Doesn't log.
    pub fn open(handler: Handler) !ForegroundWatch {
        return .{ .impl = try .open(handler) };
    }

    pub fn close(self: *ForegroundWatch) void {
        self.impl.close();
    }
};
