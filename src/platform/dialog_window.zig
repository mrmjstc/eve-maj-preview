//! The configuration window as the OS sees it, around the window knots makes: its input routed to the host first, and its place, stacking, focus and timers; Win32 on Windows, X11 on Linux.
const std = @import("std");
const builtin = @import("builtin");
const key_capture = @import("key_capture.zig");
const mailbox_mod = @import("mailbox.zig");
const window_event = @import("window_event.zig");
const window_id = @import("window_id.zig");
const geometry = @import("../util/geometry.zig");

const Mailbox = mailbox_mod.Mailbox;
const WindowId = window_id.WindowId;

const impl = switch (builtin.target.os.tag) {
    .windows => @import("windows/dialog_window.zig"),
    .linux => @import("x11/dialog_window.zig"),
    else => @compileError("Unsupported OS"),
};

/// knots' window needs filterEvent and waitForKnots, as X11's has its own connection; Windows' shares the message loop.
pub const HOOKS_KNOTS_LOOP: bool = impl.HOOKS_KNOTS_LOOP;
/// The OS says when a move by hand ends, so the window's place is saved then; on X11 it's saved as the window closes.
pub const REPORTS_MOVE_END: bool = impl.REPORTS_MOVE_END;
/// The window's corners in logical pixels, which X11's backend clips them to.
pub const CORNER_RADIUS = 8;
/// Over the message a backend shows when the window fails.
pub const ERROR_TITLE = "EVE-Maj Preview";

/// What the host sees of the window's input before knots does.
pub const Input = union(enum) {
    event: window_event.WindowEvent,
    /// What a hotkey field recording takes.
    capture: key_capture.CaptureInput,
};

/// Where the window's input goes before knots sees it.
pub const Route = struct {
    context: *anyopaque,
    /// Returns whether the host took `input`, which knots then doesn't see.
    handle: *const fn (context: *anyopaque, input: Input) bool,
};

/// One per configuration window; must stay put from attach to detach.
pub const DialogWindow = struct {
    impl: impl.DialogWindow,

    pub fn init(route: Route) DialogWindow {
        return .{ .impl = .init(route) };
    }

    /// Makes the window knots creates next start at `position`; false, logged, if it couldn't, so attach moves it there.
    pub fn beginPlacement(self: *DialogWindow, position: geometry.Point) bool {
        return self.impl.beginPlacement(position);
    }

    pub fn endPlacement(self: *DialogWindow) void {
        self.impl.endPlacement();
    }

    /// Once knots has made `raw_window`; `position` is where it goes when beginPlacement couldn't put it there, and `mailbox` where its timers run.
    pub fn attach(self: *DialogWindow, raw_window: usize, position: ?geometry.Point, mailbox: ?Mailbox) void {
        self.impl.attach(raw_window, position, mailbox);
    }

    /// Once the window has closed.
    pub fn detach(self: *DialogWindow) void {
        self.impl.detach();
    }

    /// A border in `border_argb`, where the OS draws the frame.
    pub fn styleFrame(self: *const DialogWindow, border_argb: u32) void {
        self.impl.styleFrame(border_argb);
    }

    /// Whether the app draws the border itself.
    pub fn drawsOwnFrame(self: *const DialogWindow) bool {
        return self.impl.drawsOwnFrame();
    }

    /// Arrives as close_requested, as the OS's own close does.
    pub fn requestClose(self: *const DialogWindow) void {
        self.impl.requestClose();
    }

    /// For a file picker's Request.owner.
    pub fn pickerOwner(self: *const DialogWindow) ?WindowId {
        return self.impl.pickerOwner();
    }

    /// Above thumbnails and panels too, which otherwise raise themselves over it.
    pub fn setAlwaysOnTop(self: *const DialogWindow, is_enabled: bool) void {
        self.impl.setAlwaysOnTop(is_enabled);
    }

    /// Restarts it if it's running; each firing reaches the route as a timer event with `id`.
    pub fn startTimer(self: *const DialogWindow, id: usize, interval_ms: u32) !void {
        return self.impl.startTimer(id, interval_ms);
    }

    pub fn stopTimer(self: *const DialogWindow, id: usize) void {
        self.impl.stopTimer(id);
    }

    /// Restored if it's minimized.
    pub fn focus(self: *const DialogWindow) void {
        self.impl.focus();
    }

    /// The smallest content a resize can leave, in logical pixels, or the monitor's size where that's smaller; only once attached.
    pub fn setMinimumSize(self: *DialogWindow, minimum: geometry.Size) void {
        self.impl.setMinimumSize(minimum);
    }

    /// By `change` logical pixels, keeping its left edge unless that would push it off its monitor.
    pub fn widen(self: *const DialogWindow, change: i32) void {
        self.impl.widen(change);
    }

    /// Null, logged, if it can't be read.
    pub fn topLeft(self: *const DialogWindow) ?geometry.Point {
        return self.impl.topLeft();
    }
};

/// A message for when the window can't run at all, where the user will see it.
pub fn showError(message: [*:0]const u8) void {
    impl.showError(message);
}

/// Like showError, for a window that couldn't start: what to install or update, as knots' `err` suggests.
pub fn showStartError(err: anyerror) void {
    impl.showStartError(err);
}

/// X11 only: knots' event filter; returns whether the app handled the event itself.
/// `context`: the DialogWindow.
/// `event`: an XEvent from knots' connection.
pub fn filterEvent(context: *anyopaque, event: *const anyopaque) bool {
    const window: *DialogWindow = @ptrCast(@alignCast(context));
    return window.impl.filterEvent(event);
}

/// X11 only: knots' wait, which runs the main loop's so the app's own events keep coming; `context` is unused.
pub fn waitForKnots(context: *anyopaque, fds: []std.posix.pollfd, timeout_ms: i32) void {
    impl.waitForKnots(context, fds, timeout_ms);
}
