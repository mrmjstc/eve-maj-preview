//! A splash: an image centred on the primary screen's work area, click-through and never activated, so it doesn't steal focus; main thread only.
const builtin = @import("builtin");
const pixel_buffer = @import("../util/pixel_buffer.zig");

const Canvas = pixel_buffer.Canvas;

const impl = switch (builtin.target.os.tag) {
    .windows => @import("windows/splash.zig"),
    .linux => @import("x11/splash.zig"),
    .macos => @import("macos/splash.zig"),
    else => @compileError("Unsupported OS"),
};

/// `image`, premultiplied as pixel_buffer draws, sizes the window.
pub fn show(image: Canvas) !void {
    try impl.show(image);
}

/// Redraws the splash with `image`, the size show was given; does nothing while none shows.
pub fn present(image: Canvas) !void {
    try impl.present(image);
}

pub fn close() void {
    impl.close();
}
