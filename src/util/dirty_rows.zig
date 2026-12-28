//! Which rows of a frame changed since the one last shown, found by hashing each row, so only those need sending.
const std = @import("std");
const pixel_buffer = @import("pixel_buffer.zig");

const Canvas = pixel_buffer.Canvas;

/// Rows `top` up to, not including, `bottom`.
pub const Band = struct {
    top: usize,
    bottom: usize,

    pub fn height(self: Band) usize {
        return self.bottom - self.top;
    }
};

pub const Change = union(enum) {
    /// Nothing differs from the frame last shown.
    none,
    rows: Band,
    whole,
};

pub const ShownRows = struct {
    /// Each row's hash as last shown, one per row of the last frame compared; owned, freed in deinit.
    hashes: []u64 = &.{},
    width: usize = 0,
    /// False until a frame is shown, so the first goes whole.
    is_known: bool = false,

    /// `allocator` is the one change was given.
    pub fn deinit(self: *ShownRows, allocator: std.mem.Allocator) void {
        allocator.free(self.hashes);
    }

    /// What of `frame` to send, which is then counted as shown; `allocator` makes the hashes, again for each new height.
    pub fn change(self: *ShownRows, allocator: std.mem.Allocator, frame: Canvas) !Change {
        if (frame.height != self.hashes.len) {
            const hashes = try allocator.alloc(u64, frame.height);
            allocator.free(self.hashes);
            self.hashes = hashes;
            self.forget();
        }
        const is_known = self.is_known and self.width == frame.width;
        var first_changed: ?usize = null;
        var last_changed: usize = 0;
        for (0..frame.height) |row| {
            const hash = std.hash.Wyhash.hash(0, std.mem.sliceAsBytes(frame.pixels[row * frame.width ..][0..frame.width]));
            if (!is_known or self.hashes[row] != hash) {
                if (first_changed == null) first_changed = row;
                last_changed = row;
            }
            self.hashes[row] = hash;
        }
        self.width = frame.width;
        self.is_known = true;
        if (!is_known) return .whole;
        const top = first_changed orelse return .none;
        return .{ .rows = .{ .top = top, .bottom = last_changed + 1 } };
    }

    /// For a window that may no longer show the frame last sent, so the next goes whole.
    pub fn forget(self: *ShownRows) void {
        self.is_known = false;
    }
};

const testing = std.testing;

const WIDTH = 4;
const HEIGHT = 6;

fn canvasOf(pixels: *[WIDTH * HEIGHT]u32) Canvas {
    return .{ .pixels = pixels, .width = WIDTH, .height = HEIGHT };
}

test "the first frame goes whole, and an unchanged one sends nothing" {
    var pixels: [WIDTH * HEIGHT]u32 = @splat(0);
    var shown: ShownRows = .{};
    defer shown.deinit(testing.allocator);
    try testing.expectEqual(Change.whole, try shown.change(testing.allocator, canvasOf(&pixels)));
    try testing.expectEqual(Change.none, try shown.change(testing.allocator, canvasOf(&pixels)));
}

test "changed rows go as one band from the first to the last" {
    var pixels: [WIDTH * HEIGHT]u32 = @splat(0);
    var shown: ShownRows = .{};
    defer shown.deinit(testing.allocator);
    _ = try shown.change(testing.allocator, canvasOf(&pixels));
    pixels[1 * WIDTH + 2] = 0xFF00_0000;
    pixels[3 * WIDTH] = 0xFF00_0000;
    try testing.expectEqual(Change{ .rows = .{ .top = 1, .bottom = 4 } }, try shown.change(testing.allocator, canvasOf(&pixels)));
    try testing.expectEqual(Change.none, try shown.change(testing.allocator, canvasOf(&pixels)));
}

test "another size, or a forgotten frame, goes whole" {
    var pixels: [WIDTH * HEIGHT]u32 = @splat(0);
    var shown: ShownRows = .{};
    defer shown.deinit(testing.allocator);
    _ = try shown.change(testing.allocator, canvasOf(&pixels));
    const shorter: Canvas = .{ .pixels = &pixels, .width = WIDTH, .height = HEIGHT - 1 };
    try testing.expectEqual(Change.whole, try shown.change(testing.allocator, shorter));
    try testing.expectEqual(Change.none, try shown.change(testing.allocator, shorter));
    const narrower: Canvas = .{ .pixels = &pixels, .width = WIDTH - 1, .height = HEIGHT };
    try testing.expectEqual(Change.whole, try shown.change(testing.allocator, narrower));
    try testing.expectEqual(Change.none, try shown.change(testing.allocator, narrower));
    shown.forget();
    try testing.expectEqual(Change.whole, try shown.change(testing.allocator, narrower));
}
