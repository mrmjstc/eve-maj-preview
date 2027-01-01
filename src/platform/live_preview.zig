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
    else => @compileError("Unsupported OS"),
};

/// False on Windows, where DWM keeps the previews drawn at its own pace.
pub const FRAME_RATE_IS_SUPPORTED: bool = impl.FRAME_RATE_IS_SUPPORTED;

/// True on Windows, where a DWM restart loses every preview at once; on X11 one can be lost alone.
pub const ARE_LOST_TOGETHER: bool = impl.ARE_LOST_TOGETHER;

/// An event from the OS's event loop: X11's XEvent, and nothing on Windows, whose previews need none.
pub const NativeEvent = impl.NativeEvent;

/// DWM keeps it drawn on Windows; X11's needs every X event through handleNativeEvent, and refresh while isStale.
pub const LivePreview = struct {
    impl: impl.LivePreview,

    /// Shows `source`'s client area scaled to `size` in `destination`, a thumbnail_windows.Pair's picture, from its top-left corner.
    pub fn init(destination: OwnWindow, source: WindowId, size: Size) !LivePreview {
        return .{ .impl = try .init(destination, source, size) };
    }

    pub fn resize(self: *LivePreview, size: Size) void {
        self.impl.resize(size);
    }

    pub fn deinit(self: *LivePreview) void {
        self.impl.deinit();
    }

    /// True once it no longer shows the source, as when a DWM restart drops every DWM thumbnail; the caller still deinits it.
    pub fn isLost(self: *const LivePreview) bool {
        return self.impl.isLost();
    }

    /// Whether the source has drawn something the preview doesn't show yet; never on Windows, where DWM shows it.
    pub fn isStale(self: *const LivePreview) bool {
        return self.impl.isStale();
    }

    /// Shows what the source has drawn by now.
    pub fn refresh(self: *LivePreview) void {
        self.impl.refresh();
    }

    /// Redraws on exposure and follows the source's resizes; what the source draws waits for refresh.
    pub fn handleNativeEvent(self: *LivePreview, event: NativeEvent) void {
        self.impl.handleNativeEvent(event);
    }
};
