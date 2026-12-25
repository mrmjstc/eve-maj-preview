//! What every overlay is drawn with: the fonts, and the bitmaps the thumbnails and the hover zoom share.
const std = @import("std");
const overlay_bitmap = @import("../platform/overlay_bitmap.zig");
const font_cache_mod = @import("font_cache.zig");

const FontCache = font_cache_mod.FontCache;
const OverlayBitmap = overlay_bitmap.OverlayBitmap;

/// Enough for a few thumbnail sizes and the hover zoom's; past it a bitmap is remade whenever its size comes round.
const MAX_BITMAPS = 4;

pub const Tools = struct {
    allocator: std.mem.Allocator,
    font_cache: FontCache,
    /// One per size, shared as each overlay is drawn whole and its window keeps what was presented.
    bitmaps: [MAX_BITMAPS]?OverlayBitmap = @splat(null),
    /// The slot the next new size takes.
    next_bitmap_index: usize = 0,

    pub fn init(allocator: std.mem.Allocator) Tools {
        return .{ .allocator = allocator, .font_cache = .init(allocator) };
    }

    pub fn deinit(self: *Tools) void {
        self.font_cache.deinit();
        for (&self.bitmaps) |*slot| {
            if (slot.*) |*bitmap| bitmap.deinit();
        }
    }

    /// Holds whatever was last drawn at this size; borrowed until the next call.
    pub fn bitmapOfSize(self: *Tools, width: i32, height: i32) !*OverlayBitmap {
        for (&self.bitmaps) |*slot| {
            const bitmap = if (slot.*) |*made| made else continue;
            if (bitmap.hasSize(width, height)) return bitmap;
        }
        const slot = &self.bitmaps[self.next_bitmap_index];
        self.next_bitmap_index = (self.next_bitmap_index + 1) % self.bitmaps.len;
        return OverlayBitmap.ensureSize(slot, width, height);
    }
};
