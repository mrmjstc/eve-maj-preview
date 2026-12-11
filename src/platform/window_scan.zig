//! Finding client windows on either OS: walking the top-level windows, what each one is, and hearing when one is renamed, minimized or closed.
const builtin = @import("builtin");
const window_id = @import("window_id.zig");

const WindowId = window_id.WindowId;

const impl = switch (builtin.os.tag) {
    .windows => @import("windows/window_scan.zig"),
    else => @import("x11/window_scan.zig"),
};

/// Whether windows have a class name to match filters by; X11 shows a Wine window's program, not its Windows class.
pub const HAS_CLASS_NAMES = impl.HAS_CLASS_NAMES;
pub const MAX_CLASS_NAME_LENGTH = impl.MAX_CLASS_NAME_LENGTH;
pub const MAX_PATH_LENGTH = impl.MAX_PATH_LENGTH;

/// Null stops reporting; main thread only.
pub const setReports = impl.setReports;
/// Each top-level window, front to back where the OS can say; `visit` gets `context` and the window.
pub const forEachTopLevel = impl.forEachTopLevel;
pub const isShown = impl.isShown;
/// Null if it couldn't be read.
pub const className = impl.className;
pub const processId = impl.processId;
/// Null if the process can't be queried.
pub const executablePath = impl.executablePath;
/// error.MissingWindowTitle for a window without one.
pub const title = impl.title;
/// UTC Unix seconds; null if the process can't be queried.
pub const processStartSeconds = impl.processStartSeconds;

/// Hears one process's windows being renamed, minimized or closed, through setReports' functions.
pub const ProcessWatch = impl.ProcessWatch;

/// Where a ProcessWatch reports, each with the window it's about.
pub const Reports = struct {
    renamed: *const fn (WindowId) void,
    minimized: *const fn (WindowId) void,
    destroyed: *const fn (WindowId) void,
};
