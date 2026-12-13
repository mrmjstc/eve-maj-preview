//! The region select's window: one over every monitor and above everything, that takes the keyboard and shows the cursor the overlay picks; a layered popup on Windows, an ARGB override-redirect window on X11.
const builtin = @import("builtin");
const window_event = @import("window_event.zig");

const impl = switch (builtin.os.tag) {
    .windows => @import("windows/region_window.zig"),
    .linux => @import("x11/region_window.zig"),
    else => @compileError("Unsupported OS"),
};

pub const Cursor = enum { arrow, crosshair, hand, text, move, resize_horizontal, resize_vertical, resize_diagonal_down, resize_diagonal_up };

/// `handle` says whether it took the event; one it didn't goes to the OS.
pub const Handler = struct {
    context: *anyopaque,
    handle: *const fn (context: *anyopaque, event: window_event.WindowEvent) bool,
};

/// What the window is made with: Windows' module handle, nothing on X11.
pub const Instance = impl.Instance;
/// `open(instance, rect, handler)`: hidden over `rect` until `reveal` takes the keyboard; must stay put until `hide`.
/// `present(bitmap)`: shows a thumbnail_windows.OverlayBitmap.
/// `setCursor(cursor)`: false if the cursor couldn't be shown.
pub const RegionWindow = impl.RegionWindow;
/// X11 only: the main loop hands every X event here.
pub const handleXEvent = impl.handleXEvent;
