//! The window the debug log is mirrored to: a console Windows allocates, or on Linux a terminal window reading a pipe, unless the app already has a terminal.
const builtin = @import("builtin");

const impl = switch (builtin.target.os.tag) {
    .windows => @import("windows/debug_console.zig"),
    .linux => @import("linux/debug_console.zig"),
    else => @compileError("Unsupported OS"),
};

/// What didn't work as the console was made, which the caller logs once it lets go of the log's mutex.
pub const Shown = struct {
    /// A click in the console can pause the next thread that logs.
    is_quick_edit_on: bool = false,
    /// The OS's error code if `on_close` won't run.
    close_watch_error: ?u32 = null,
};

/// Made the first time, then only shown again.
/// `on_close`: runs as the user closes Windows' console, which ends the process before any defer.
pub fn show(on_close: *const fn () void) !Shown {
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
