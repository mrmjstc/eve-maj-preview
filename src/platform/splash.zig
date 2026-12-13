//! The update splash: the app mark, centred on the primary screen while a startup update installs; main thread only.
const builtin = @import("builtin");

const impl = switch (builtin.os.tag) {
    .windows => @import("windows/splash.zig"),
    .linux => @import("x11/splash.zig"),
    else => @compileError("Unsupported OS"),
};

/// Grey until showProgress colours it in; click-through and never activated, so it doesn't steal focus from a client.
pub fn show() void {
    impl.show();
}

/// Colours the mark in from the bottom up as `fraction` goes from 0 to 1.
pub fn showProgress(fraction: f32) void {
    impl.showProgress(fraction);
}

pub fn close() void {
    impl.close();
}
