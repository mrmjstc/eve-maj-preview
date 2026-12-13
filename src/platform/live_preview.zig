//! A live, scaled copy of another app's window drawn into one of the app's own, through DWM on Windows and the Composite extension on X11.
const builtin = @import("builtin");

const impl = switch (builtin.os.tag) {
    .windows => @import("windows/live_preview.zig"),
    .linux => @import("x11/live_preview.zig"),
    else => @compileError("Unsupported OS"),
};

/// `start`, `resize` and `stop`; X11's also has `handleEvent`, since nothing redraws it there as DWM does.
pub const LivePreview = impl.LivePreview;

/// The rectangle the copy fills, from the destination's top-left corner.
pub const Size = struct { width: i32, height: i32 };
