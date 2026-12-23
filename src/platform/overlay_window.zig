//! A topmost, click-through window showing an overlay bitmap, as a drag's ghost outlines and hint box are.
const builtin = @import("builtin");
const overlay_bitmap = @import("overlay_bitmap.zig");
const geometry = @import("../util/geometry.zig");

const OverlayBitmap = overlay_bitmap.OverlayBitmap;

const impl = switch (builtin.target.os.tag) {
    .windows => @import("windows/overlay_window.zig"),
    .linux => @import("x11/overlay_window.zig"),
    .macos => @import("macos/overlay_window.zig"),
    else => @compileError("Unsupported OS"),
};

/// Made on the first show and hidden between shows; main thread only.
pub const OverlayWindow = struct {
    impl: impl.OverlayWindow = .{},

    pub fn deinit(self: *OverlayWindow) void {
        self.impl.deinit();
    }

    /// `bitmap` is `rect`'s size; logs its own failures.
    pub fn show(self: *OverlayWindow, rect: geometry.Rect, bitmap: *const OverlayBitmap) void {
        self.impl.show(rect, bitmap);
    }

    pub fn hide(self: *const OverlayWindow) void {
        self.impl.hide();
    }
};
