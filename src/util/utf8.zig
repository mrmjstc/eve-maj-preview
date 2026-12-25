//! Cutting UTF-8 text without splitting a character; no I/O.
const std = @import("std");

/// The longest prefix of at most `limit` bytes that doesn't split a character.
pub fn prefixLength(text: []const u8, limit: usize) usize {
    if (text.len <= limit) return text.len;
    var length = limit;
    while (length > 0 and isContinuation(text[length])) length -= 1;
    return length;
}

/// The longest prefix at most `max_width` wide that doesn't split a character.
/// `measurer` method: `width`, how wide a text is; a longer text must never be narrower.
pub fn fittedLength(text: []const u8, measurer: anytype, max_width: i32) usize {
    var low: usize = 0;
    var high: usize = text.len;
    while (low < high) {
        const middle = low + (high - low + 1) / 2;
        // Includes the character `middle` falls in, since a cut before it can be where the search already is.
        const candidate = characterEnd(text, middle);
        if (measurer.width(text[0..candidate]) <= max_width) {
            low = candidate;
        } else {
            high = prefixLength(text, middle - 1);
        }
    }
    return low;
}

/// The first place at or after `index` that doesn't split a character.
fn characterEnd(text: []const u8, index: usize) usize {
    var end = index;
    while (end < text.len and isContinuation(text[end])) end += 1;
    return end;
}

fn isContinuation(byte: u8) bool {
    return byte & 0xC0 == 0x80;
}

const testing = std.testing;

/// Gives every character a width of 10.
const TestMeasurer = struct {
    fn width(_: TestMeasurer, text: []const u8) i32 {
        var character_count: i32 = 0;
        for (text) |byte| character_count += @intFromBool(!isContinuation(byte));
        return character_count * 10;
    }
};

test "prefixLength cuts a long text without splitting a character" {
    try testing.expectEqual(1, prefixLength("a\u{0416}b", 2));
    try testing.expectEqual(3, prefixLength("a\u{0416}b", 3));
    try testing.expectEqual(2, prefixLength("ab", 5));
}

test "fittedLength keeps every character that fits, however many bytes each takes" {
    for ([_][]const u8{ "abcde", "\u{0416}\u{0418}\u{0422}\u{0410}\u{0427}", "\u{4E95}\u{4E94}\u{4E95}\u{4E94}\u{4E95}", "a\u{4E95}\u{0416}\u{1F600}b" }) |text| {
        var view = (try std.unicode.Utf8View.init(text)).iterator();
        var fitting: i32 = 0;
        while (true) : (fitting += 1) {
            try testing.expectEqual(view.i, fittedLength(text, TestMeasurer{}, fitting * 10));
            try testing.expectEqual(view.i, fittedLength(text, TestMeasurer{}, fitting * 10 + 9));
            if (view.nextCodepoint() == null) break;
        }
    }
}
