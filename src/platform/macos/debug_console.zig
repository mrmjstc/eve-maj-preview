//! No debug window on macOS: an app started from a terminal prints the log there itself, and any other has the log file.
pub fn show(_: *const fn () void) !bool {
    return false;
}

pub fn hide() void {}

pub fn write(_: []const u8) bool {
    return false;
}

pub fn close() void {}
