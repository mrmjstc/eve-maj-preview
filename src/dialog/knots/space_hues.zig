//! The colour each thumbnail space is marked with in the Placement tab's list and on its map; no I/O.
const std = @import("std");
const config = @import("../../config.zig");

const ThumbnailSpace = config.ThumbnailSpace;

/// Neighbours are told apart by lightness or blue against yellow, which red-green colourblindness leaves intact.
const HUES = [_]u32{
    0xFF2CB2BE, // Cyan
    0xFF92AC18, // Lime
    0xFF6783EC, // Blue
    0xFF34946C, // Green
    0xFFD79AFC, // Lilac
    0xFFDCA285, // Peach
    0xFFB460BC, // Magenta
    0xFFA2790D, // Ochre
};

/// Each space's ARGB colour, in the order of `items`; it follows the spaces' ids, and none repeats until every hue is taken.
pub fn colors(arena: std.mem.Allocator, items: []const ThumbnailSpace) ![]const u32 {
    const by_id = try arena.alloc(usize, items.len);
    for (by_id, 0..) |*item_index, position| item_index.* = position;
    std.sort.pdq(usize, by_id, items, hasLowerId);

    const result = try arena.alloc(u32, items.len);
    var is_taken: [HUES.len]bool = @splat(false);
    for (by_id, 0..) |item_index, colored_count| {
        if (colored_count % HUES.len == 0) is_taken = @splat(false);
        // Counted from the lowest id, since a profile's ids start higher each time it's loaded.
        var hue_index = (items[item_index].id - items[by_id[0]].id) % HUES.len;
        while (is_taken[hue_index]) hue_index = (hue_index + 1) % HUES.len;
        is_taken[hue_index] = true;
        result[item_index] = HUES[hue_index];
    }
    return result;
}

fn hasLowerId(items: []const ThumbnailSpace, first_index: usize, second_index: usize) bool {
    return items[first_index].id < items[second_index].id;
}

const testing = std.testing;
const color = @import("../../util/color.zig");
const palette = @import("../../palette.zig");
const style = @import("style.zig");

/// The colours of spaces with these ids, listed in this order.
fn colorsOf(arena: std.mem.Allocator, comptime ids: []const u32) ![]const u32 {
    var items: [ids.len]ThumbnailSpace = undefined;
    for (&items, ids) |*item, id| item.* = .{ .id = id };
    return colors(arena, &items);
}

fn expectAllDifferent(shown: []const u32) !void {
    for (shown, 0..) |shade, index| try testing.expectEqual(null, std.mem.findScalar(u32, shown[index + 1 ..], shade));
}

test "as many spaces as there are hues all differ, whatever their ids" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    try expectAllDifferent(try colorsOf(arena.allocator(), &.{ 1, 2, 3, 4, 5, 6, 7, 8 }));
    try expectAllDifferent(try colorsOf(arena.allocator(), &.{ 80, 8, 16, 24, 32, 40, 48, 56 }));
    try expectAllDifferent(try colorsOf(arena.allocator(), &.{ 7, 15, 9, 1_000_003, 8, 23, 31, std.math.maxInt(u32) }));
}

test "each hue is used again only once every hue is taken" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const shown = try colorsOf(arena.allocator(), &.{ 1, 9, 17, 25, 33, 41, 49, 57, 65, 73, 81 });
    try expectAllDifferent(shown[0..HUES.len]);
    try expectAllDifferent(shown[HUES.len..]);
}

test "a space keeps its colour when the list is reordered or a space is added" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const before = try colorsOf(arena.allocator(), &.{ 5, 6, 13, 21 });
    const moved = try colorsOf(arena.allocator(), &.{ 5, 21, 6, 13 });
    try testing.expectEqualSlices(u32, &.{ before[0], before[3], before[1], before[2] }, moved);
    const added = try colorsOf(arena.allocator(), &.{ 5, 6, 13, 21, 29 });
    try testing.expectEqualSlices(u32, before, added[0..before.len]);
}

test "a profile's spaces are coloured alike each time it's loaded" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const first = try colorsOf(arena.allocator(), &.{ 15, 16, 17 });
    try testing.expectEqualSlices(u32, first, try colorsOf(arena.allocator(), &.{ 44, 45, 46 }));
}

test "no spaces have no colours" {
    try testing.expectEqual(0, (try colors(testing.allocator, &.{})).len);
}

test "no hue is a status colour or an accent preset" {
    const statuses = [_]u32{ palette.SUCCESS, palette.POSITIVE, palette.CAUTION, palette.ERROR, palette.DESTRUCTIVE, palette.DESTRUCTIVE_FILL, palette.DESTRUCTIVE_FILL_HOVER };
    for (HUES) |hue| {
        try testing.expectEqual(null, std.mem.findScalar(u32, &statuses, hue));
        try testing.expectEqual(null, std.mem.findScalar(u32, &style.ACCENT_PRESETS, hue));
    }
}

test "neighbouring hues differ by more than red against green" {
    for (HUES, 0..) |hue, index| {
        const first = color.rgbToOklab(hue);
        var second = color.rgbToOklab(HUES[(index + 1) % HUES.len]);
        // OKLab's a is red against green.
        second.a = first.a;
        try testing.expect(color.oklabDistance(first, second) >= 0.15);
    }
}
