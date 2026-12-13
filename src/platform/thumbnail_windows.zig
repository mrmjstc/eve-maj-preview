//! The two windows that show one client, the live preview's and the text overlay's above it, and the moves that place many at once.
const builtin = @import("builtin");
const window_id = @import("window_id.zig");
const live_preview = @import("live_preview.zig");
const text = @import("text.zig");

const WindowId = window_id.WindowId;

pub const Size = live_preview.Size;

const impl = switch (builtin.os.tag) {
    .windows => @import("windows/thumbnail_windows.zig"),
    .linux => @import("x11/thumbnail_windows.zig"),
    else => @compileError("Unsupported OS"),
};

/// Once per process, before the first pair; Windows takes its window procedures, X11 nothing.
pub const registerClasses = impl.registerClasses;

/// One of the app's own windows, as input arrives on it: an HWND, or an X11 window.
pub const OwnWindow = impl.OwnWindow;
/// `picture`: the live preview's destination; `overlay`: the text and border's, which `present` fills.
/// `repaint(color)`: the picture's background again, `color` where no live preview covers it.
pub const Pair = impl.Pair;
/// `begin(pair_count)`: null if it couldn't start; `place` and `raise` false once it has failed, and `end` applies what's queued.
pub const Batch = impl.Batch;
/// The overlay's pixels between renders: `ensureSize`, `canvas`, `clear` and `deinit`.
pub const OverlayBitmap = impl.OverlayBitmap;
pub const WindowProcedures = impl.WindowProcedures;

pub const CreateOptions = struct {
    /// Null for no title, as the hover zoom's windows have.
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

/// The pen that draws text into an OverlayBitmap.
pub fn penFor(bitmap: *const OverlayBitmap) text.Pen {
    return impl.penFor(bitmap);
}

/// The client a pair shows, from either of its windows, as CreateOptions.source named it; null for any other window.
pub fn sourceOf(window: OwnWindow) ?WindowId {
    return impl.sourceOf(window);
}

/// Asks for one pointer_leave when the pointer next leaves `window`; false if it couldn't be armed.
pub fn trackPointerLeave(window: OwnWindow) bool {
    return impl.trackPointerLeave(window);
}

/// One of the app's own windows as a WindowId, for code that keys on either kind.
pub fn idOf(window: OwnWindow) WindowId {
    return impl.idOf(window);
}
