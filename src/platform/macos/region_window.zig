//! macOS's side of the region select's window: a borderless one over every screen, above everything, that holds the keyboard while it's shown.
const native = @import("native.zig");
const own_window = @import("own_window.zig");
const window_input = @import("window_input.zig");
const overlay_bitmap = @import("../overlay_bitmap.zig");
const region_window = @import("../region_window.zig");
const geometry = @import("../../util/geometry.zig");

const Cursor = region_window.Cursor;
const Handler = region_window.Handler;
const OverlayBitmap = overlay_bitmap.OverlayBitmap;

/// Must stay put from open to hide, as its input finds it by address.
pub const RegionWindow = struct {
    /// Made by open and destroyed by hide, as the desktop may have changed size between selections.
    window: ?usize = null,
    handler: ?Handler = null,

    pub fn open(self: *RegionWindow, rect: geometry.Rect, handler: Handler) !void {
        self.hide();
        self.window = try own_window.create(.{ .rect = rect, .title = "EVE-Maj Preview region", .kind = .region, .input = onInput });
        self.handler = handler;
        g_open = self;
    }

    pub fn present(self: *RegionWindow, bitmap: *const OverlayBitmap) void {
        native.maj_window_present(self.window orelse return, .fromCanvas(bitmap.canvas()), 255);
    }

    pub fn reveal(self: *const RegionWindow) void {
        native.maj_window_take_keyboard(self.window orelse return);
    }

    pub fn hide(self: *RegionWindow) void {
        const window = self.window orelse return;
        self.window = null;
        if (g_open == self) g_open = null;
        native.maj_window_destroy(window);
        native.maj_cursor_set(.arrow);
    }

    /// False only without a window.
    pub fn setCursor(self: *RegionWindow, cursor: Cursor) bool {
        if (self.window == null) return false;
        native.maj_cursor_set(switch (cursor) {
            .arrow => .arrow,
            .crosshair => .crosshair,
            .hand => .hand,
            .text => .text,
            .move => .move,
            .resize_horizontal => .resize_horizontal,
            .resize_vertical => .resize_vertical,
            .resize_diagonal_down => .resize_diagonal_down,
            .resize_diagonal_up => .resize_diagonal_up,
        });
        return true;
    }

    /// Nothing to do, as a drag's events keep coming to the window it started in.
    pub fn capturePointer(_: *const RegionWindow) void {}

    pub fn releasePointer(_: *const RegionWindow) void {}

    pub fn deinit(self: *RegionWindow) void {
        self.hide();
    }
};

/// The window shown now, if any; main thread only.
var g_open: ?*RegionWindow = null;

fn onInput(window: usize, event: native.Event) callconv(.c) void {
    const decoded = window_input.receive(window, event) orelse return;
    const shown = g_open orelse return;
    const handler = shown.handler orelse return;
    _ = handler.handle(handler.context, decoded);
    // AppKit doesn't ask for the cursor, so it's picked again after each pointer event; the handler may have hidden the window by now.
    switch (decoded) {
        .pointer_move, .left_press, .left_release, .right_press => if (shown.window != null) {
            _ = handler.handle(handler.context, .set_cursor);
        },
        else => {},
    }
}
