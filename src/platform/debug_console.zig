//! The window the debug log is mirrored to: a console Windows allocates, or on Linux a terminal window reading a pipe, unless the app already has a terminal; macOS has none.
const builtin = @import("builtin");

const impl = switch (builtin.target.os.tag) {
    .windows => @import("windows/debug_console.zig"),
    .linux => @import("linux/debug_console.zig"),
    .macos => @import("macos/debug_console.zig"),
    else => @compileError("Unsupported OS"),
};

/// Made the first time; true if QuickEdit stayed on, so a click in it can pause the next thread that logs.
/// `on_close`: runs as the user closes Windows' console, which ends the process before any defer.
pub fn show(on_close: *const fn () void) !bool {
    return impl.show(on_close);
}

/// Hides Windows' console, which a new one couldn't replace, or closes Linux's terminal; caller holds the log's mutex.
pub fn hide() void {
    impl.hide();
}

/// False when the console is the process's stderr, which the caller prints to itself; caller holds the log's mutex.
pub fn write(lines: []const u8) bool {
    return impl.write(lines);
}

/// At shutdown; caller holds the log's mutex.
pub fn close() void {
    impl.close();
}
