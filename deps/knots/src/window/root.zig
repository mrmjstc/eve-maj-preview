const std = @import("std");
const input = @import("input");

pub const Window = @import("Window.zig");
pub const TextInputState = @import("TextInputState.zig");

test {
    _ = @import("window_drop_paths");
    _ = TextInputState;
    _ = @import("EventQueue.zig");
}

pub const Config = struct {
    height: u32,
    width: u32,
    title: []const u8,
    resizable: bool = true,
    min_size: ?input.Size = null,
    max_size: ?input.Size = null,
    canvas_selector: ?[:0]const u8 = null,
    decorations: Decorations = .native,
    /// sRGB color the window shows until its first frame is presented.
    /// `App` fills it from the UI theme's background when left null.
    background: ?[3]u8 = null,
    /// Wayland app ID, which desktops match against a .desktop file. Defaults to the executable name.
    app_id: ?[]const u8 = null,
    /// EVE-Maj patch: the host's own blocking wait, run in place of the X11 backend's, so the host's events keep coming while a window is open; null polls the window's alone.
    external_wait: ?ExternalWait = null,
    /// EVE-Maj patch: sees each of the window's X events before the X11 backend, and takes it by returning true; null lets the backend have them all.
    event_filter: ?EventFilter = null,
};

/// EVE-Maj patch: `event` is Xlib's XEvent.
pub const EventFilter = struct {
    context: *anyopaque,
    filter: *const fn (context: *anyopaque, event: *const anyopaque) bool,
};

/// EVE-Maj patch: waits until one of `fds` is ready or `timeout_ms` passes (-1 for no limit), running the host's own events meanwhile; it may return early.
pub const ExternalWait = struct {
    context: *anyopaque,
    wait: *const fn (context: *anyopaque, fds: []PollFd, timeout_ms: i32) void,
};

/// EVE-Maj patch: Windows has no poll, and no backend there waits through ExternalWait.
pub const PollFd = if (@import("builtin").os.tag == .windows) void else std.posix.pollfd;

pub const Decorations = enum {
    native,
    none,
};

pub const HitRegion = input.HitRegion;

pub const ResizeEvent = struct {
    logical: input.Size,
    physical: input.Size,
    content_scale: f32,
};

pub const FrameHandler = struct {
    ctx: *anyopaque,
    step: *const fn (ctx: *anyopaque) void,
};

pub const DisplayMode = input.DisplayMode;
