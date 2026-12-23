//! macOS's overlay window: a borderless window that lets clicks through.
const native = @import("native.zig");
const own_window = @import("own_window.zig");
const overlay_bitmap = @import("../overlay_bitmap.zig");
const geometry = @import("../../util/geometry.zig");
const log = @import("../../log.zig");

const OverlayBitmap = overlay_bitmap.OverlayBitmap;
const slog = log.Scoped("overlay_window");

pub const OverlayWindow = struct {
    window: ?usize = null,

    pub fn deinit(self: *OverlayWindow) void {
        native.maj_window_destroy(self.window orelse return);
        self.window = null;
    }

    pub fn show(self: *OverlayWindow, rect: geometry.Rect, bitmap: *const OverlayBitmap) void {
        const window = self.window orelse own_window.create(.{ .rect = rect, .title = "EVE-Maj Preview overlay", .is_click_through = true }) catch |err| {
            slog.err("Failed to create an overlay window: {}", .{err});
            return;
        };
        self.window = window;
        native.maj_window_set_rect(window, rect);
        native.maj_window_present(window, .fromCanvas(bitmap.canvas()), 255);
        own_window.show(window, true);
        native.maj_window_raise(window);
    }

    pub fn hide(self: *const OverlayWindow) void {
        own_window.show(self.window orelse return, false);
    }
};
