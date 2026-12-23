//! Keeping the app's windows out of screenshots, recordings and streams.
const builtin = @import("builtin");

const impl = switch (builtin.target.os.tag) {
    .windows => @import("windows/screen_capture.zig"),
    .linux => @import("x11/screen_capture.zig"),
    .macos => @import("macos/screen_capture.zig"),
    else => @compileError("Unsupported OS"),
};

/// False on X11, which can't keep a window out of a capture.
pub const IS_SUPPORTED: bool = impl.IS_SUPPORTED;

/// Every window the app has open or opens later, the configuration window included, until called with false; main thread only.
pub fn setHidden(is_hidden: bool) void {
    impl.setHidden(is_hidden);
}
