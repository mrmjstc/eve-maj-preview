//! The pixels a layered window shows, drawn between presents: a DIB section on Windows, plain memory elsewhere.
const std = @import("std");
const builtin = @import("builtin");
const text = @import("text.zig");
const dirty_rows = @import("../util/dirty_rows.zig");
const pixel_buffer = @import("../util/pixel_buffer.zig");

const Canvas = pixel_buffer.Canvas;
const ShownRows = dirty_rows.ShownRows;

const impl = switch (builtin.target.os.tag) {
    .windows => @import("windows/gdi_overlay.zig"),
    .linux, .macos => @import("plain_bitmap.zig"),
    else => @compileError("Unsupported OS"),
};

/// Premultiplied ARGB, top row first.
pub const OverlayBitmap = struct {
    impl: impl.OverlayBitmap,
    /// What its window shows of it, so a frame sends only the rows that changed; from the page allocator.
    shown_rows: ShownRows,
    /// The canvas's.
    scale: u31 = 1,

    /// `width` and `height` are in pixels. Remade only when they change; leaves `slot.*` null, rather than a stale bitmap, if making it fails.
    pub fn ensureSize(slot: *?OverlayBitmap, width: i32, height: i32) !*OverlayBitmap {
        if (slot.*) |*existing| {
            if (existing.impl.hasSize(width, height)) return existing;
            existing.deinit();
        }
        slot.* = null;
        var created: impl.OverlayBitmap = try .create(width, height);
        errdefer created.deinit();
        const shown_rows: ShownRows = try .init(std.heap.page_allocator, created.canvas().height);
        slot.* = .{ .impl = created, .shown_rows = shown_rows };
        return &slot.*.?;
    }

    pub fn deinit(self: *OverlayBitmap) void {
        self.shown_rows.deinit(std.heap.page_allocator);
        self.impl.deinit();
    }

    pub fn canvas(self: *const OverlayBitmap) Canvas {
        var scaled = self.impl.canvas();
        scaled.scale = self.scale;
        return scaled;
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
