//! The part of a window left showing around a rectangle that covers it; no I/O.
const std = @import("std");
const geometry = @import("../../util/geometry.zig");

const Rect = geometry.Rect;

/// Strips of `window` outside `cover`, relative to `window`'s top-left corner; null when `cover` misses it, empty when it hides it all.
pub fn uncovered(window: Rect, cover: Rect, buffer: *[4]Rect) ?[]Rect {
    const left = @max(window.left, cover.left);
    const top = @max(window.top, cover.top);
    const right = @min(window.right, cover.right);
    const bottom = @min(window.bottom, cover.bottom);
    if (left >= right or top >= bottom) return null;

    const strips = [4]Rect{
        .{ .left = window.left, .top = window.top, .right = window.right, .bottom = top },
        .{ .left = window.left, .top = bottom, .right = window.right, .bottom = window.bottom },
        .{ .left = window.left, .top = top, .right = left, .bottom = bottom },
        .{ .left = right, .top = top, .right = window.right, .bottom = bottom },
    };
    var count: usize = 0;
    for (strips) |strip| {
        if (strip.left >= strip.right or strip.top >= strip.bottom) continue;
        buffer[count] = .{ .left = strip.left - window.left, .top = strip.top - window.top, .right = strip.right - window.left, .bottom = strip.bottom - window.top };
        count += 1;
    }
    return buffer[0..count];
}

const testing = std.testing;

test "a cover that misses the window leaves it whole" {
    var buffer: [4]Rect = undefined;
    try testing.expectEqual(null, uncovered(.{ .left = 0, .top = 0, .right = 100, .bottom = 50 }, .{ .left = 100, .top = 0, .right = 200, .bottom = 50 }, &buffer));
}

test "a cover over the whole window leaves nothing showing" {
    var buffer: [4]Rect = undefined;
    const strips = uncovered(.{ .left = 10, .top = 10, .right = 20, .bottom = 20 }, .{ .left = 0, .top = 0, .right = 100, .bottom = 100 }, &buffer) orelse return error.TestUnexpectedResult;
    try testing.expectEqual(0, strips.len);
}

test "a cover over the window's right side leaves its left, in the window's own coordinates" {
    var buffer: [4]Rect = undefined;
    const strips = uncovered(.{ .left = 100, .top = 50, .right = 300, .bottom = 150 }, .{ .left = 250, .top = 0, .right = 900, .bottom = 900 }, &buffer) orelse return error.TestUnexpectedResult;
    try testing.expectEqualSlices(Rect, &.{.{ .left = 0, .top = 0, .right = 150, .bottom = 100 }}, strips);
}

test "a cover inside the window leaves a frame of four strips around it" {
    var buffer: [4]Rect = undefined;
    const strips = uncovered(.{ .left = 0, .top = 0, .right = 100, .bottom = 100 }, .{ .left = 40, .top = 30, .right = 60, .bottom = 70 }, &buffer) orelse return error.TestUnexpectedResult;
    try testing.expectEqualSlices(Rect, &.{
        .{ .left = 0, .top = 0, .right = 100, .bottom = 30 },
        .{ .left = 0, .top = 70, .right = 100, .bottom = 100 },
        .{ .left = 0, .top = 30, .right = 40, .bottom = 70 },
        .{ .left = 60, .top = 30, .right = 100, .bottom = 70 },
    }, strips);
}
