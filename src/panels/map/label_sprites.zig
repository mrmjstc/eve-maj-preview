//! The Map Panel's names with their halos, each drawn once and kept as coverage to blend into later frames.
const std = @import("std");
const panel_window = @import("../../platform/panel_window.zig");
const text = @import("../../platform/text.zig");
const overlay_bitmap = @import("../../platform/overlay_bitmap.zig");
const look = @import("look.zig");
const panel_chrome = @import("../panel_chrome.zig");
const layout = @import("../../map/layout.zig");
const pixel_buffer = @import("../../util/pixel_buffer.zig");
const log = @import("../../log.zig");

const Font = text.Font;
const OverlayBitmap = overlay_bitmap.OverlayBitmap;
const slog = log.Scoped("map_panel");

/// Room round the text for its halo, and for a glyph reaching a pixel past its advance.
const MARGIN = 2;
/// Pixels to a unit in the sprites, as in the frames they're blended into.
const SCALE = panel_window.CONTENT_SCALE;
/// Past this many names all are dropped and drawn again as needed; twice what the most regions shown can label.
const MAX_SPRITES = 2 * (layout.MAX_NODES + layout.MAX_EXITS + layout.MAX_PORTALS);
/// The scratch bitmap's least size, in pixels; it grows to fit the widest name.
const SCRATCH_WIDTH = 256;
const SCRATCH_HEIGHT = 32;

/// A sprite's coverage of the text, then of its halo.
const Plane = enum { text, halo };

/// One name's coverage in pixels, a MARGIN wider than the text all round.
const Sprite = struct {
    width: usize,
    /// Owned; one plane of the sprite's size per Plane, in its order.
    coverage: []u8,

    fn plane(self: Sprite, which: Plane) []const u8 {
        return planeOf(self.coverage, which);
    }
};

pub const LabelSprites = struct {
    allocator: std.mem.Allocator,
    /// Keyed by the drawn text, which each entry owns; all drawn in `font`.
    sprites: std.StringHashMapUnmanaged(Sprite) = .empty,
    /// Borrowed from the window's label font; null until useFont.
    font: ?Font = null,
    /// What `font` was made from, which identifies it, as a remade font can reuse a freed one's face.
    font_signature: ?u64 = null,
    /// Where each new name is drawn.
    scratch: ?OverlayBitmap = null,
    /// Only the first failure since the font changed is logged, as every frame retries it.
    has_logged_failure: bool = false,

    pub fn init(allocator: std.mem.Allocator) LabelSprites {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *LabelSprites) void {
        self.clear();
        self.sprites.deinit(self.allocator);
        if (self.scratch) |*scratch| scratch.deinit();
        self.scratch = null;
    }

    /// Drops every name once the font or `signature`, what it was made from, changes.
    pub fn useFont(self: *LabelSprites, font: Font, signature: u64) void {
        // Only the signature is compared, as a font is a struct and can't be.
        self.font = font;
        if (self.font_signature == signature) return;
        self.clear();
        self.font_signature = signature;
        self.has_logged_failure = false;
    }

    /// Blends `name` and its halo in as drawHaloText would, at its top left `x`,`y`; logs its own failures.
    pub fn draw(self: *LabelSprites, canvas: pixel_buffer.Canvas, name: []const u8, x: i32, y: i32, color: u32) !void {
        const shown = name[0..@min(name.len, panel_chrome.MAX_TEXT_LENGTH - 1)];
        const sprite = self.sprites.get(shown) orelse try self.add(shown);
        const left = x - MARGIN;
        const top = y - MARGIN;
        const width: i32 = @intCast(sprite.width);
        pixel_buffer.fillCoverage(canvas, left, top, sprite.plane(.halo), width, look.BACKGROUND | 0xFF00_0000);
        pixel_buffer.fillCoverage(canvas, left, top, sprite.plane(.text), width, color | 0xFF00_0000);
    }

    fn add(self: *LabelSprites, name: []const u8) !Sprite {
        return self.cache(name) catch |err| {
            if (!self.has_logged_failure) slog.warn("Failed to prepare the map name '{s}', so names are drawn directly, which is slower: {}", .{ name, err });
            self.has_logged_failure = true;
            return err;
        };
    }

    fn cache(self: *LabelSprites, name: []const u8) !Sprite {
        if (self.sprites.count() >= MAX_SPRITES) self.clear();
        const sprite = try self.rasterize(name);
        errdefer self.allocator.free(sprite.coverage);
        const key = try self.allocator.dupe(u8, name);
        errdefer self.allocator.free(key);
        try self.sprites.put(self.allocator, key, sprite);
        return sprite;
    }

    fn rasterize(self: *LabelSprites, name: []const u8) !Sprite {
        const font = self.font orelse return error.MissingFont;
        const extent = font.measure(name);
        const width: usize = @intCast((extent.width + 2 * MARGIN) * SCALE);
        const height: usize = @intCast((extent.height + 2 * MARGIN) * SCALE);
        const scratch = try self.scratchOfAtLeast(width, height);

        const coverage = try self.allocator.alloc(u8, std.enums.values(Plane).len * width * height);
        errdefer self.allocator.free(coverage);
        drawCoverage(scratch, font, name, width, height, planeOf(coverage, .text));
        pixel_buffer.haloCoverage(planeOf(coverage, .text), width, SCALE, planeOf(coverage, .halo));
        return .{ .width = width, .coverage = coverage };
    }

    /// Grown only, so names of every size share one.
    fn scratchOfAtLeast(self: *LabelSprites, width: usize, height: usize) !*OverlayBitmap {
        var current_width: usize = SCRATCH_WIDTH;
        var current_height: usize = SCRATCH_HEIGHT;
        if (self.scratch) |*scratch| {
            const pixels = scratch.canvas();
            if (pixels.width >= width and pixels.height >= height) return scratch;
            current_width = pixels.width;
            current_height = pixels.height;
        }
        const scratch = try OverlayBitmap.ensureSize(&self.scratch, @intCast(@max(width, current_width)), @intCast(@max(height, current_height)));
        scratch.scale = SCALE;
        return scratch;
    }

    fn clear(self: *LabelSprites) void {
        var entries = self.sprites.iterator();
        while (entries.next()) |entry| {
            self.allocator.free(entry.key_ptr.*);
            self.allocator.free(entry.value_ptr.coverage);
        }
        self.sprites.clearRetainingCapacity();
    }
};

fn planeOf(coverage: []u8, which: Plane) []u8 {
    const size = coverage.len / std.enums.values(Plane).len;
    return coverage[@as(usize, @backingInt(which)) * size ..][0..size];
}

/// Renders `name` at MARGIN into `coverage`, as white over transparent black, whose green is then the coverage.
fn drawCoverage(scratch: *const OverlayBitmap, font: Font, name: []const u8, width: usize, height: usize, coverage: []u8) void {
    const pixels = scratch.canvas();
    for (0..height) |row| @memset(pixels.pixels[row * pixels.width ..][0..width], 0);
    scratch.pen().draw(font, name, MARGIN, MARGIN, 0xFFFF_FFFF);
    for (0..height) |row| {
        for (0..width) |column| {
            coverage[row * width + column] = @truncate(pixels.pixels[row * pixels.width + column] >> 8);
        }
    }
}
