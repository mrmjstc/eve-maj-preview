//! A live, scaled copy of another app's window drawn into one of the app's own, through DWM on Windows and the Composite extension on X11.
const builtin = @import("builtin");
const window_id = @import("window_id.zig");

const WindowId = window_id.WindowId;

const impl = switch (builtin.os.tag) {
    .windows => @import("windows/live_preview.zig"),
    .linux => @import("x11/live_preview.zig"),
    else => @compileError("Unsupported OS"),
};

/// One of the app's own windows: a thumbnail_windows.Pair's picture.
pub const Destination = impl.Destination;

/// The rectangle the copy fills, from the destination's top-left corner.
pub const Size = struct { width: i32, height: i32 };

/// DWM keeps it drawn on Windows; X11's needs every X event through its `impl.handleEvent`, to redraw on damage and exposure.
pub const LivePreview = struct {
    impl: impl.LivePreview,

    /// Shows `source`'s client area scaled to `size` in `destination`.
    pub fn start(destination: Destination, source: WindowId, size: Size) !LivePreview {
        return .{ .impl = try .start(destination, source, size) };
    }

    pub fn resize(self: *LivePreview, size: Size) void {
        self.impl.resize(size);
    }

    pub fn stop(self: *const LivePreview) void {
        self.impl.stop();
    }
};
