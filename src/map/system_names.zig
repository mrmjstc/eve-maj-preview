//! Systems' names in EVE's other client languages, mapped to their English ones; built from CCP's static data by tools/build_universe.py, no I/O.
const std = @import("std");

/// Layout in the script's docstring; embedded, so it needs no parsing or allocation.
const DATA = @embedFile("system_names.bin");
const HEADER_SIZE = 8;
const ENTRY_COUNT: usize = std.mem.readInt(u32, DATA[4..8], .little);
const ENTRIES_OFFSET = HEADER_SIZE + (ENTRY_COUNT + 1) * 4;

comptime {
    std.debug.assert(std.mem.eql(u8, DATA[0..4], "EVEN"));
}

const Entry = struct { translated: []const u8, english: []const u8 };

/// Null for a name that's already English, unknown, or shared by two systems in its language.
pub fn englishName(translated: []const u8) ?[]const u8 {
    var low: usize = 0;
    var high: usize = ENTRY_COUNT;
    while (low < high) {
        const middle = low + (high - low) / 2;
        const entry = entryAt(middle) orelse return null;
        switch (std.mem.order(u8, translated, entry.translated)) {
            .eq => return entry.english,
            .lt => high = middle,
            .gt => low = middle + 1,
        }
    }
    return null;
}

/// `index` must be below ENTRY_COUNT; null for an entry missing its separator, which a test rules out.
fn entryAt(index: usize) ?Entry {
    const start = ENTRIES_OFFSET + offsetAt(index);
    const end = ENTRIES_OFFSET + offsetAt(index + 1);
    const bytes = DATA[start..end];
    const separator = std.mem.findScalar(u8, bytes, 0) orelse return null;
    return .{ .translated = bytes[0..separator], .english = bytes[separator + 1 ..] };
}

fn offsetAt(index: usize) usize {
    const position = HEADER_SIZE + index * 4;
    return std.mem.readInt(u32, DATA[position..][0..4], .little);
}

const testing = std.testing;

test "englishName reads Chinese, Japanese and Korean names" {
    try testing.expectEqualStrings("Jita", englishName("吉他").?);
    try testing.expectEqualStrings("Jita", englishName("ジタ").?);
    try testing.expectEqualStrings("Jita", englishName("지타").?);
    try testing.expectEqualStrings("Thera", englishName("Théra").?);
}

test "englishName leaves English, unknown and shared names alone" {
    try testing.expectEqual(null, englishName("Jita"));
    try testing.expectEqual(null, englishName("C-J6MT"));
    try testing.expectEqual(null, englishName("ラー"));
    try testing.expectEqual(null, englishName(""));
}

test "every entry has a separator and is sorted after the one before it" {
    try testing.expect(entryAt(0) != null);
    for (1..ENTRY_COUNT) |index| {
        const previous = entryAt(index - 1).?;
        const entry = entryAt(index).?;
        try testing.expectEqual(std.math.Order.lt, std.mem.order(u8, previous.translated, entry.translated));
    }
}
