//! macOS's thumbnail windows: one window for both, whose live preview the system scales under the overlay's picture.
const std = @import("std");
const displays = @import("displays.zig");
const native = @import("native.zig");
const own_window = @import("own_window.zig");
const window_input = @import("window_input.zig");
const cursor = @import("../cursor.zig");
const monitor_id = @import("../monitor_id.zig");
const overlay_bitmap = @import("../overlay_bitmap.zig");
const thumbnail_windows = @import("../thumbnail_windows.zig");
const window_id = @import("../window_id.zig");
const dirty_rows = @import("../../util/dirty_rows.zig");
const geometry = @import("../../util/geometry.zig");

const CreateOptions = thumbnail_windows.CreateOptions;
const Handler = thumbnail_windows.Handler;
const MonitorId = monitor_id.MonitorId;
const NativeEvent = thumbnail_windows.NativeEvent;
const OverlayBitmap = overlay_bitmap.OverlayBitmap;
const OwnWindow = window_id.OwnWindow;
const Rect = geometry.Rect;
const Size = geometry.Size;
const WindowId = window_id.WindowId;

pub const DRAWS_WHILE_HIDDEN = true;

pub const Pair = struct {
    window: usize,

    pub fn init(allocator: std.mem.Allocator, options: CreateOptions) !Pair {
        const title = try allocator.dupeSentinel(u8, options.title orelse "", 0);
        defer allocator.free(title);
        const window = try own_window.create(.{
            .rect = .fromSized(.{ .left = options.x, .top = options.y, .width = options.size.width, .height = options.size.height }),
            .title = title.ptr,
            .is_click_through = options.is_click_through,
            .input = onInput,
            .source = if (options.source) |source| source.toInt() else 0,
        });
        native.maj_window_show_overlay(window, false);
        native.maj_window_set_background_opacity(window, options.opacity);
        return .{ .window = window };
    }

    pub fn deinit(self: *Pair) void {
        native.maj_window_destroy(self.window);
    }

    pub fn pictureWindow(self: *const Pair) OwnWindow {
        return .fromInt(self.window);
    }

    pub fn owns(self: *const Pair, window: OwnWindow) bool {
        return window.toInt() == self.window;
    }

    pub fn exists(self: *const Pair) bool {
        return native.maj_window_is_own(self.window);
    }

    pub fn isShown(self: *const Pair) bool {
        return native.maj_window_is_shown(self.window);
    }

    pub fn show(self: *const Pair, is_shown: bool) void {
        if (self.isShown() == is_shown) return;
        native.maj_window_show_overlay(self.window, is_shown);
        own_window.show(self.window, is_shown);
    }

    pub fn showPictureAt(self: *const Pair, rect: Rect) void {
        native.maj_window_set_rect(self.window, rect);
        own_window.show(self.window, true);
        native.maj_window_raise(self.window);
    }

    pub fn showOverlayAt(self: *const Pair, rect: Rect) void {
        native.maj_window_set_rect(self.window, rect);
        native.maj_window_show_overlay(self.window, true);
        native.maj_window_raise(self.window);
    }

    pub fn isOverlayShown(self: *const Pair) bool {
        return native.maj_window_is_overlay_shown(self.window);
    }

    pub fn hide(self: *const Pair) void {
        own_window.show(self.window, false);
        native.maj_window_show_overlay(self.window, false);
    }

    pub fn screenRect(self: *const Pair) ?Rect {
        return own_window.rect(self.window);
    }

    pub fn clientSize(self: *const Pair) ?Size {
        return (self.screenRect() orelse return null).size();
    }

    pub fn moveTo(self: *const Pair, x: i32, y: i32, size: ?Size) void {
        own_window.moveTo(self.window, .{ .x = x, .y = y }, size);
    }

    pub fn resize(self: *const Pair, size: Size) void {
        own_window.resize(self.window, size);
    }

    pub fn setOpacity(self: *const Pair, opacity: u8) void {
        native.maj_window_set_background_opacity(self.window, opacity);
    }

    pub fn setClickThrough(self: *const Pair, is_click_through: bool) void {
        native.maj_window_set_click_through(self.window, is_click_through);
    }

    pub fn setBackground(self: *const Pair, color: u32) void {
        native.maj_window_set_background(self.window, color);
    }

    pub fn repaint(self: *const Pair, color: u32) void {
        self.setBackground(color);
    }

    pub fn present(self: *const Pair, bitmap: *const OverlayBitmap, opacity: u8) void {
        native.maj_window_present(self.window, .fromCanvas(bitmap.canvas()), opacity);
    }

    /// The whole picture, as a layer takes no part of one.
    pub fn presentRows(self: *const Pair, bitmap: *const OverlayBitmap, opacity: u8, _: dirty_rows.Band) void {
        self.present(bitmap, opacity);
    }

    pub fn dpi(_: *const Pair) u32 {
        return displays.DPI;
    }

    pub fn monitor(self: *const Pair) ?MonitorId {
        const rect = self.screenRect() orelse return null;
        return .fromInt((displays.forRect(rect) orelse return null).id);
    }

    pub fn pictureId(self: *const Pair) usize {
        return self.window;
    }
};

/// Applies each change at once, as AppKit shows them together at the end of the loop's turn.
pub const Batch = struct {
    pub fn begin(pair_count: usize) ?Batch {
        return if (pair_count == 0) null else .{};
    }

    pub fn place(_: *Batch, pair: *const Pair, x: i32, y: i32, size: ?Size) bool {
        pair.moveTo(x, y, size);
        return true;
    }

    pub fn raise(_: *Batch, pair: *const Pair) bool {
        native.maj_window_raise(pair.window);
        return true;
    }

    pub fn show(self: *Batch, pair: *const Pair) bool {
        pair.show(true);
        return self.raise(pair);
    }

    pub fn end(_: *const Batch) void {}
};

/// Main thread only.
var g_handler: ?Handler = null;

pub fn registerClasses(handler: Handler) !void {
    g_handler = handler;
}

pub fn unregisterHandler() void {
    g_handler = null;
}

/// Input comes from the window itself.
pub fn handleNativeEvent(_: NativeEvent) void {}

pub fn sourceOf(window: OwnWindow) ?WindowId {
    const source = native.maj_window_source(window.toInt());
    return if (source == 0) null else .fromInt(source);
}

fn onInput(window: usize, event: native.Event) callconv(.c) void {
    const decoded = window_input.receive(window, event) orelse return;
    const handler = g_handler orelse return;
    const own: OwnWindow = .fromInt(window);
    const is_handled = handler.input(own, decoded);
    switch (decoded) {
        // AppKit doesn't ask for the cursor, so it's picked again after each move.
        .pointer_move => if (is_handled and !handler.input(own, .set_cursor)) cursor.reset(own.windowId()),
        .pointer_leave => cursor.reset(own.windowId()),
        else => {},
    }
}
