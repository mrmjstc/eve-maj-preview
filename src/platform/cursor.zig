//! The pointer's shape over one of the app's own windows: set at once on Windows, as WM_SETCURSOR asks, and defined on the window on X11.
const builtin = @import("builtin");
const window_id = @import("window_id.zig");

const WindowId = window_id.WindowId;

const impl = switch (builtin.target.os.tag) {
    .windows => @import("windows/cursor.zig"),
    .linux => @import("x11/cursor.zig"),
    .macos => @import("macos/cursor.zig"),
    else => @compileError("Unsupported OS"),
};

pub const Shape = enum { hand, crosshair, move, help };

/// False if it couldn't be shown, so Windows falls back to the class cursor.
pub fn show(window: WindowId, shape: Shape) bool {
    return impl.show(window, shape);
}

/// Back to the parent's cursor on X11; Windows shows the class cursor itself.
pub fn reset(window: WindowId) void {
    impl.reset(window);
}
