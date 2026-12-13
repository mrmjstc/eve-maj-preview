//! X11's overlay bitmap: plain memory, which an ARGB window uploads as its picture.
const std = @import("std");
const pixel_buffer = @import("../../util/pixel_buffer.zig");

const Canvas = pixel_buffer.Canvas;

pub const OverlayBitmap = struct {
    pixels: []u32,
    width: usize,
    height: usize,

    /// From the page allocator, as it's large and rarely remade; X refuses a zero-sized window, so it's at least 1×1.
    pub fn create(width: i32, height: i32) !OverlayBitmap {
        const clamped_width = clamped(width);
        const clamped_height = clamped(height);
        const pixels = try std.heap.page_allocator.alloc(u32, clamped_width * clamped_height);
        return .{ .pixels = pixels, .width = clamped_width, .height = clamped_height };
    }

    pub fn hasSize(self: *const OverlayBitmap, width: i32, height: i32) bool {
        return self.width == clamped(width) and self.height == clamped(height);
    }

    pub fn deinit(self: *const OverlayBitmap) void {
        std.heap.page_allocator.free(self.pixels);
    }

    pub fn canvas(self: *const OverlayBitmap) Canvas {
        return .{ .pixels = self.pixels.ptr, .width = self.width, .height = self.height };
    }

    /// What linux/text.zig's Pen draws into.
    pub fn textTarget(self: *const OverlayBitmap) Canvas {
        return self.canvas();
    }
};

fn clamped(length: i32) usize {
    return @intCast(@max(length, 1));
}
