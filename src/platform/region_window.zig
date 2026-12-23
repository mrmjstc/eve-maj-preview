//! The region select's window: one over every monitor and above everything, that takes the keyboard and shows the cursor the overlay picks; a layered popup on Windows, an ARGB override-redirect window on X11.
const builtin = @import("builtin");
const overlay_bitmap = @import("overlay_bitmap.zig");
const window_event = @import("window_event.zig");
const geometry = @import("../util/geometry.zig");

const OverlayBitmap = overlay_bitmap.OverlayBitmap;

const impl = switch (builtin.target.os.tag) {
    .windows => @import("windows/region_window.zig"),
    .linux => @import("x11/region_window.zig"),
    .macos => @import("macos/region_window.zig"),
    else => @compileError("Unsupported OS"),
};

pub const Cursor = enum { arrow, crosshair, hand, text, move, resize_horizontal, resize_vertical, resize_diagonal_down, resize_diagonal_up };

/// `handle` says whether it took the event; one it didn't goes to the OS.
pub const Handler = struct {
    context: *anyopaque,
    handle: *const fn (context: *anyopaque, event: window_event.WindowEvent) bool,
};

pub const RegionWindow = struct {
    impl: impl.RegionWindow = .{},

    /// Hidden over `rect` until `reveal`; must stay put until `hide`.
    pub fn open(self: *RegionWindow, rect: geometry.Rect, handler: Handler) !void {
        return self.impl.open(rect, handler);
    }

    /// `bitmap` must outlive the next `hide`, as X11 shows it again whenever the window is exposed.
    pub fn present(self: *RegionWindow, bitmap: *const OverlayBitmap) void {
        self.impl.present(bitmap);
    }

    /// Shows the window and takes the keyboard.
    pub fn reveal(self: *const RegionWindow) void {
        self.impl.reveal();
    }

    pub fn hide(self: *RegionWindow) void {
        self.impl.hide();
    }

    /// False leaves the OS's own cursor.
    pub fn setCursor(self: *RegionWindow, cursor: Cursor) bool {
        return self.impl.setCursor(cursor);
    }

    /// Keeps the pointer's events coming to the window during a drag, even off it.
    pub fn capturePointer(self: *const RegionWindow) void {
        self.impl.capturePointer();
    }

    pub fn releasePointer(self: *const RegionWindow) void {
        self.impl.releasePointer();
    }

    pub fn deinit(self: *RegionWindow) void {
        self.impl.deinit();
    }
};
