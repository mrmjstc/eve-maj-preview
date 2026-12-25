//! The pixels a layered window shows, drawn between presents: a DIB section on Windows, plain memory on X11.
const builtin = @import("builtin");
const text = @import("text.zig");
const pixel_buffer = @import("../util/pixel_buffer.zig");

const Canvas = pixel_buffer.Canvas;

const impl = switch (builtin.target.os.tag) {
    .windows => @import("windows/gdi_overlay.zig"),
    .linux => @import("x11/overlay_bitmap.zig"),
    else => @compileError("Unsupported OS"),
};

/// Premultiplied ARGB, top row first.
pub const OverlayBitmap = struct {
    impl: impl.OverlayBitmap,

    /// Remade only when the size changes; leaves `slot.*` null, rather than a stale bitmap, if making it fails.
    pub fn ensureSize(slot: *?OverlayBitmap, width: i32, height: i32) !*OverlayBitmap {
        if (slot.*) |*existing| {
            if (existing.hasSize(width, height)) return existing;
            existing.deinit();
        }
        slot.* = null;
        slot.* = .{ .impl = try .create(width, height) };
        return &slot.*.?;
    }

    pub fn deinit(self: *OverlayBitmap) void {
        self.impl.deinit();
    }

    pub fn hasSize(self: *const OverlayBitmap, width: i32, height: i32) bool {
        return self.impl.hasSize(width, height);
    }

    pub fn canvas(self: *const OverlayBitmap) Canvas {
        return self.impl.canvas();
    }

    pub fn clear(self: *const OverlayBitmap) void {
        self.fill(0);
    }

    pub fn fill(self: *const OverlayBitmap, argb: u32) void {
        const pixels = self.canvas();
        @memset(pixels.pixels[0 .. pixels.width * pixels.height], argb);
    }

    pub fn pen(self: *const OverlayBitmap) text.Pen {
        return .{ .canvas = self.canvas() };
    }
};
