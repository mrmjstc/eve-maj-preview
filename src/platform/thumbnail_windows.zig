//! The two windows that show one client, the live preview's and the text overlay's above it, and the batches that move or show many at once.
const std = @import("std");
const builtin = @import("builtin");
const live_preview = @import("live_preview.zig");
const monitor_id = @import("monitor_id.zig");
const overlay_bitmap = @import("overlay_bitmap.zig");
const window_event = @import("window_event.zig");
const window_id = @import("window_id.zig");
const dirty_rows = @import("../util/dirty_rows.zig");
const geometry = @import("../util/geometry.zig");

const MonitorId = monitor_id.MonitorId;
const OwnWindow = window_id.OwnWindow;
const OverlayBitmap = overlay_bitmap.OverlayBitmap;
const Point = geometry.Point;
const Size = geometry.Size;
const WindowEvent = window_event.WindowEvent;
const WindowId = window_id.WindowId;

pub const NativeEvent = live_preview.NativeEvent;

const impl = switch (builtin.target.os.tag) {
    .windows => @import("windows/thumbnail_windows.zig"),
    .linux => @import("x11/thumbnail_windows.zig"),
    else => @compileError("Unsupported OS"),
};

/// False on X11, which drops what's drawn to a hidden window.
pub const DRAWS_WHILE_HIDDEN = impl.DRAWS_WHILE_HIDDEN;

/// What happens on any pair's windows, which input handling above thumbnail/ decides.
pub const Handler = struct {
    /// Input on either window, and on X11 on any other; false leaves it to the OS.
    input: *const fn (window: OwnWindow, event: WindowEvent) bool,
    /// X11 only: any window the server exposed, as it doesn't keep an overlay's contents.
    exposed: *const fn (window: OwnWindow) void,
    /// Windows only: a picture was activated, which brings it above its overlay.
    activated: *const fn (window: OwnWindow) void,
    /// Windows only: a picture moved to a monitor with another DPI; `top_left` is where Windows suggests, as the size follows the app's own scale.
    dpi_changed: *const fn (window: OwnWindow, top_left: Point) void,
    /// Windows only: one of the app's own windows went away, which may be a pair's that the app didn't destroy.
    destroyed: *const fn (window: OwnWindow) void,
};

pub const CreateOptions = struct {
    /// Borrowed for the call; null for no title, as the hover zoom's windows have.
    title: ?[]const u8 = null,
    x: i32 = 0,
    y: i32 = 0,
    size: Size = .{ .width = 0, .height = 0 },
    /// The picture's, applied by the compositor.
    opacity: u8 = 255,
    /// Clicks go to whatever is beneath; the hover zoom is always so.
    is_click_through: bool,
    /// What `sourceOf` gives back for either window; null for none.
    source: ?WindowId = null,
};

/// The picture, which a live preview draws into, and the overlay above it, which `present` fills with text and borders.
pub const Pair = struct {
    impl: impl.Pair,

    /// Both hidden until shown.
    pub fn init(allocator: std.mem.Allocator, options: CreateOptions) !Pair {
        return .{ .impl = try .init(allocator, options) };
    }

    pub fn deinit(self: *Pair) void {
        self.impl.deinit();
    }

    /// A live preview's destination.
    pub fn picture(self: *const Pair) OwnWindow {
        return self.impl.pictureWindow();
    }

    pub fn owns(self: *const Pair, window: OwnWindow) bool {
        return self.impl.owns(window);
    }

    /// Both windows still exist.
    pub fn exists(self: *const Pair) bool {
        return self.impl.exists();
    }

    /// A round trip to the server on X11.
    pub fn isShown(self: *const Pair) bool {
        return self.impl.isShown();
    }

    /// Whether `show(is_shown)` would change nothing.
    pub fn isShownAs(self: *const Pair, is_shown: bool) bool {
        return self.impl.isShownAs(is_shown);
    }

    /// Never activating either, which would take focus from the client; cheap when nothing changes.
    pub fn show(self: *const Pair, is_shown: bool) void {
        self.impl.show(is_shown);
    }

    /// At the top of the topmost band.
    pub fn showPictureAt(self: *const Pair, rect: geometry.Rect) void {
        self.impl.showPictureAt(rect);
    }

    /// Above the picture, once the overlay's first present is in place, so it never flashes up empty.
    pub fn showOverlayAt(self: *const Pair, rect: geometry.Rect) void {
        self.impl.showOverlayAt(rect);
    }

    pub fn isOverlayShown(self: *const Pair) bool {
        return self.impl.isOverlayShown();
    }

    /// The overlay first, so the picture never shows alone with its empty background.
    pub fn hide(self: *const Pair) void {
        self.impl.hide();
    }

    /// The picture's place on screen; null if it can't be read.
    pub fn screenRect(self: *const Pair) ?geometry.Rect {
        return self.impl.screenRect();
    }

    /// Null if it can't be read.
    pub fn clientSize(self: *const Pair) ?Size {
        return self.impl.clientSize();
    }

    /// Keeps the overlay above the picture; a null `size` keeps theirs.
    pub fn moveTo(self: *const Pair, x: i32, y: i32, size: ?Size) void {
        self.impl.moveTo(x, y, size);
    }

    /// The picture only; the overlay follows on its next present, which sizes it to the bitmap.
    pub fn resize(self: *const Pair, size: Size) void {
        self.impl.resize(size);
    }

    /// The picture's, applied by the compositor.
    pub fn setOpacity(self: *const Pair, opacity: u8) void {
        self.impl.setOpacity(opacity);
    }

    /// Both windows, since the topmost overlay is the one that gets the mouse.
    pub fn setClickThrough(self: *const Pair, is_click_through: bool) void {
        self.impl.setClickThrough(is_click_through);
    }

    /// The picture's background from its next repaint, `color` where no live preview covers it; what's drawn stays.
    pub fn setBackground(self: *const Pair, color: u32) void {
        self.impl.setBackground(color);
    }

    /// Sets the background and paints it at once, before anything drawn after this call.
    pub fn repaint(self: *const Pair, color: u32) void {
        self.impl.repaint(color);
    }

    /// Sizes the overlay to `bitmap`, at its current place, scaled by `opacity`.
    pub fn present(self: *const Pair, bitmap: *const OverlayBitmap, opacity: u8) void {
        self.impl.present(bitmap, opacity);
    }

    /// As present, sending only the rows in `rows`; the overlay must already show the rest, at this size and opacity.
    pub fn presentRows(self: *const Pair, bitmap: *const OverlayBitmap, opacity: u8, rows: dirty_rows.Band) void {
        self.impl.presentRows(bitmap, opacity, rows);
    }

    /// Of the monitor the picture is on now; X11's is the desktop's, the same on every monitor.
    pub fn dpi(self: *const Pair) u32 {
        return self.impl.dpi();
    }

    /// The monitor showing most of the picture, or the nearest; null if the lookup fails.
    pub fn monitor(self: *const Pair) ?MonitorId {
        return self.impl.monitor();
    }

    /// Stable while the pair lives.
    pub fn pictureId(self: *const Pair) usize {
        return self.impl.pictureId();
    }
};

/// Changes applied together, so a group of thumbnails moves or appears as one.
pub const Batch = struct {
    impl: impl.Batch,

    /// Null with no pairs, or if it couldn't start, which it logs.
    pub fn begin(pair_count: usize) ?Batch {
        return .{ .impl = impl.Batch.begin(pair_count) orelse return null };
    }

    /// False once the batch has failed; moves the windows alone, so the caller updates a live preview's rect.
    pub fn place(self: *Batch, pair: *const Pair, x: i32, y: i32, size: ?Size) bool {
        return self.impl.place(&pair.impl, x, y, size);
    }

    /// To the top of the topmost band, picture first, so the overlay stays above it; false once the batch has failed.
    pub fn raise(self: *Batch, pair: *const Pair) bool {
        return self.impl.raise(&pair.impl);
    }

    /// Shows both windows at the top of the topmost band, the overlay above the picture; false once the batch has failed.
    pub fn show(self: *Batch, pair: *const Pair) bool {
        return self.impl.show(&pair.impl);
    }

    /// Hides both windows; false once the batch has failed.
    pub fn hide(self: *Batch, pair: *const Pair) bool {
        return self.impl.hide(&pair.impl);
    }

    /// Applies what's queued.
    pub fn end(self: *const Batch) void {
        self.impl.end();
    }
};

/// Before the first pair; `handler` replaces any earlier one.
pub fn registerClasses(handler: Handler) !void {
    return impl.registerClasses(handler);
}

/// Drops the handler registerClasses took, so nothing reaches it once its owner has gone.
pub fn unregisterHandler() void {
    impl.unregisterHandler();
}

/// X11 only: hands a pair's input and exposure to the handler; give it every X event.
pub fn handleNativeEvent(event: NativeEvent) void {
    impl.handleNativeEvent(event);
}

/// The client a pair shows, from either of its windows, as CreateOptions.source named it; null for any other window.
pub fn sourceOf(window: OwnWindow) ?WindowId {
    return impl.sourceOf(window);
}
