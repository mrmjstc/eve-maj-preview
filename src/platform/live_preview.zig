//! A live, scaled copy of another app's window drawn into one of the app's own, through DWM on Windows and the Composite extension on X11.
const builtin = @import("builtin");
const window_id = @import("window_id.zig");
const geometry = @import("../util/geometry.zig");

const OwnWindow = window_id.OwnWindow;
const Size = geometry.Size;
const WindowId = window_id.WindowId;

const impl = switch (builtin.target.os.tag) {
    .windows => @import("windows/live_preview.zig"),
    .linux => @import("x11/live_preview.zig"),
    .macos => @import("macos/live_preview.zig"),
    else => @compileError("Unsupported OS"),
};

/// An event from the OS's event loop: X11's XEvent, and nothing on Windows, whose previews need none.
pub const NativeEvent = impl.NativeEvent;

/// DWM keeps it drawn on Windows; X11's needs every X event through handleNativeEvent.
pub const LivePreview = struct {
    impl: impl.LivePreview,

    /// Shows `source`'s client area scaled to `size` in `destination`, a thumbnail_windows.Pair's picture, from its top-left corner.
    pub fn start(destination: OwnWindow, source: WindowId, size: Size) !LivePreview {
        return .{ .impl = try .start(destination, source, size) };
    }

    pub fn resize(self: *LivePreview, size: Size) void {
        self.impl.resize(size);
    }

    pub fn stop(self: *const LivePreview) void {
        self.impl.stop();
    }

    /// True once the OS has dropped it, as Windows drops every DWM thumbnail when DWM restarts; the caller still stops it.
    pub fn isLost(self: *const LivePreview) bool {
        return self.impl.isLost();
    }

    /// Redraws on damage or exposure, and follows the source's resizes.
    pub fn handleNativeEvent(self: *LivePreview, event: NativeEvent) void {
        self.impl.handleNativeEvent(event);
    }
};
