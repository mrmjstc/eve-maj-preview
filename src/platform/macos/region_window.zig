//! macOS's side of the region select's window: a borderless one on each screen, as macOS shows a window on one at a time, above everything; the one last clicked holds the keyboard.
const displays = @import("displays.zig");
const native = @import("native.zig");
const own_window = @import("own_window.zig");
const window_input = @import("window_input.zig");
const monitor_id = @import("../monitor_id.zig");
const overlay_bitmap = @import("../overlay_bitmap.zig");
const region_window = @import("../region_window.zig");
const geometry = @import("../../util/geometry.zig");

const Cursor = region_window.Cursor;
const Handler = region_window.Handler;
const OverlayBitmap = overlay_bitmap.OverlayBitmap;

const Pane = struct {
    window: usize,
    /// Its part of the picture.
    part: geometry.Rect,
};

/// Must stay put from open to hide, as its input finds it by address.
pub const RegionWindow = struct {
    /// Made by open and destroyed by hide, as the desktop may have changed size between selections.
    pane_buffer: [monitor_id.MAX_COUNT]Pane = undefined,
    pane_count: usize = 0,
    handler: ?Handler = null,

    pub fn open(self: *RegionWindow, rect: geometry.Rect, handler: Handler) !void {
        self.hide();
        errdefer self.hide();
        var screen_buffer: [monitor_id.MAX_COUNT]displays.Screen = undefined;
        for (displays.list(&screen_buffer)) |screen| {
            const window = try own_window.create(.{ .rect = screen.rect, .title = "EVE-Maj Preview region", .kind = .region, .input = onInput });
            self.pane_buffer[self.pane_count] = .{ .window = window, .part = .{ .left = screen.rect.left - rect.left, .top = screen.rect.top - rect.top, .right = screen.rect.right - rect.left, .bottom = screen.rect.bottom - rect.top } };
            self.pane_count += 1;
        }
        if (self.pane_count == 0) return error.MissingScreen;
        self.handler = handler;
        g_open = self;
    }

    pub fn present(self: *RegionWindow, bitmap: *const OverlayBitmap) void {
        for (self.panes()) |pane| native.maj_window_present(pane.window, native.Image.fromPart(bitmap.canvas(), pane.part) orelse continue, 255);
    }

    pub fn reveal(self: *const RegionWindow) void {
        for (self.panes()) |pane| own_window.show(pane.window, true);
        if (self.pane_count > 0) native.maj_window_take_keyboard(self.pane_buffer[0].window);
    }

    pub fn hide(self: *RegionWindow) void {
        if (self.pane_count == 0) return;
        const open_panes = self.panes();
        self.pane_count = 0;
        if (g_open == self) g_open = null;
        for (open_panes) |pane| native.maj_window_destroy(pane.window);
        native.maj_cursor_set(.arrow);
    }

    /// False only without a window.
    pub fn setCursor(self: *RegionWindow, cursor: Cursor) bool {
        if (self.pane_count == 0) return false;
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

    fn panes(self: *const RegionWindow) []const Pane {
        return self.pane_buffer[0..self.pane_count];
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
        .pointer_move, .left_press, .left_release, .right_press => if (shown.pane_count > 0) {
            _ = handler.handle(handler.context, .set_cursor);
        },
        else => {},
    }
}
