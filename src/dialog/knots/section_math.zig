//! Which of the open tab's sections the sidebar marks, from where they were measured; no I/O.
const std = @import("std");

/// How far below the pane's top, in window pixels, a section counts as the one being read.
const READING_DEPTH = 48;

/// The section being read, by its index in `tops`, how far down the content each starts: the last to reach the pane's top, or the last of all once the pane is at its end. Null without sections.
pub fn sectionAt(tops: []const f32, offset: f32, max_offset: f32) ?usize {
    if (tops.len == 0) return null;
    if (max_offset > 0 and offset >= max_offset - 1) return tops.len - 1;
    var current: usize = 0;
    for (tops, 0..) |top, index| {
        if (top <= offset + READING_DEPTH) current = index;
    }
    return current;
}

const testing = std.testing;

test "the section being read is the last to reach the pane's top" {
    const tops = [_]f32{ 0, 300, 700 };
    try testing.expectEqual(0, sectionAt(&tops, 0, 500));
    try testing.expectEqual(0, sectionAt(&tops, 200, 500));
    try testing.expectEqual(1, sectionAt(&tops, 300, 500));
}

test "at the pane's end the last section is the one being read, even too short to reach the top" {
    try testing.expectEqual(2, sectionAt(&.{ 0, 300, 700 }, 500, 500));
}

test "a tab that doesn't scroll starts on its first section, and one without sections has none" {
    try testing.expectEqual(0, sectionAt(&.{ 0, 300 }, 0, 0));
    try testing.expectEqual(null, sectionAt(&.{}, 0, 0));
}
