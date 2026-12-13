//! The configuration window as the OS sees it, around the window knots makes: its input routed to the host first, and its place, stacking, focus and timers; Win32 on Windows, X11 on Linux.
const builtin = @import("builtin");
const window_event = @import("window_event.zig");
const key_capture = @import("key_capture.zig");

const impl = switch (builtin.os.tag) {
    .windows => @import("windows/dialog_window.zig"),
    .linux => @import("x11/dialog_window.zig"),
    else => @compileError("Unsupported OS"),
};

/// A message for when the window can't run at all, where the user will see it.
pub const showError = impl.showError;
/// X11 only: knots' event filter and wait, its window's timers from the main loop, and the main loop's turn the wait runs.
pub const filterEvent = impl.filterEvent;
pub const waitForKnots = impl.waitForKnots;
pub const handleTimer = impl.handleTimer;
pub const setLoopWait = impl.setLoopWait;

/// What the host sees of the window's input before knots does.
pub const Input = union(enum) {
    event: window_event.WindowEvent,
    /// What a hotkey field recording takes.
    capture: key_capture.CaptureInput,
};

/// Whether the host took `input`, which knots then doesn't see.
pub const Route = struct {
    context: *anyopaque,
    handle: *const fn (context: *anyopaque, input: Input) bool,
};

/// One per configuration window, made with `init(route)`; its methods are the same on both systems.
pub const DialogWindow = impl.DialogWindow;
