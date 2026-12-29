//! Cutting UTF-8 text without splitting a character, and changing its case; no I/O.
const std = @import("std");

/// The longest prefix of at most `limit` bytes that doesn't split a character.
pub fn prefixLength(text: []const u8, limit: usize) usize {
    if (text.len <= limit) return text.len;
    var length = limit;
    while (length > 0 and isContinuation(text[length])) length -= 1;
    return length;
}

/// How much of `text` a line at most `max_width` wide holds, broken at a space where it has one; `measurer` as for fittedLength.
pub fn lineLength(text: []const u8, measurer: anytype, max_width: i32) usize {
    const fitted = fittedLength(text, measurer, max_width);
    if (fitted == text.len or text[fitted] == ' ') return fitted;
    return std.mem.findScalarLast(u8, text[0..fitted], ' ') orelse fitted;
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

/// Lowers ASCII, accented Latin and Russian letters; the result points into `out` and is cut to its length.
pub fn foldCase(text: []const u8, out: []u8) []const u8 {
    return recased(text, out, std.ascii.toLower, lowered);
}

/// Raises the letters foldCase lowers; the result points into `out` and is cut to its length.
pub fn upperCase(text: []const u8, out: []u8) []const u8 {
    return recased(text, out, std.ascii.toUpper, raised);
}

/// The first place at or after `index` that doesn't split a character.
fn characterEnd(text: []const u8, index: usize) usize {
    var end = index;
    while (end < text.len and isContinuation(text[end])) end += 1;
    return end;
}

/// `recase_pair`: takes a character of two bytes and returns one of two.
fn recased(text: []const u8, out: []u8, comptime recase_byte: fn (u8) u8, comptime recase_pair: fn (u16) u16) []const u8 {
    const result = out[0..@min(text.len, out.len)];
    @memcpy(result, text[0..result.len]);
    var index: usize = 0;
    while (index < result.len) {
        const is_pair = result[index] & 0xE0 == 0xC0 and index + 1 < result.len and isContinuation(result[index + 1]);
        if (is_pair) {
            const character = recase_pair(@as(u16, result[index] & 0x1F) << 6 | (result[index + 1] & 0x3F));
            result[index] = 0xC0 | @as(u8, @intCast(character >> 6));
            result[index + 1] = 0x80 | @as(u8, @intCast(character & 0x3F));
            index += 2;
        } else {
            result[index] = recase_byte(result[index]);
            index += 1;
        }
    }
    return result;
}

/// Both `character` and its lowercase take two bytes in UTF-8.
fn lowered(character: u16) u16 {
    return switch (character) {
        // À to Þ, without the × among them.
        0xC0...0xD6, 0xD8...0xDE => character + 0x20,
        // Each lowercase letter follows its capital, which is even in the first ranges and odd in the second.
        0x100...0x12F, 0x132...0x137, 0x14A...0x177 => character | 1,
        0x139...0x148, 0x179...0x17E => character + character % 2,
        // Ÿ, whose lowercase sits with À to Þ's.
        0x178 => 0xFF,
        // Ѐ to Џ, then А to Я.
        0x400...0x40F => character + 0x50,
        0x410...0x42F => character + 0x20,
        else => character,
    };
}

/// Undoes `lowered`.
fn raised(character: u16) u16 {
    return switch (character) {
        0xE0...0xF6, 0xF8...0xFE => character - 0x20,
        0x100...0x12F, 0x132...0x137, 0x14A...0x177 => character & ~@as(u16, 1),
        0x139...0x148, 0x179...0x17E => character - (1 - character % 2),
        0xFF => 0x178,
        0x450...0x45F => character - 0x50,
        0x430...0x44F => character - 0x20,
        else => character,
    };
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

test "lineLength breaks at the last space that fits, and inside a word too long for a line" {
    try testing.expectEqual(3, lineLength("one two", TestMeasurer{}, 60));
    try testing.expectEqual(3, lineLength("one two", TestMeasurer{}, 30));
    try testing.expectEqual(7, lineLength("one two", TestMeasurer{}, 70));
    try testing.expectEqual(4, lineLength("longest", TestMeasurer{}, 40));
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

test "foldCase lowers ASCII, accented Latin and Russian letters" {
    var buffer: [64]u8 = undefined;
    try testing.expectEqualStrings("abc-1", foldCase("AbC-1", &buffer));
    try testing.expectEqualStrings("привет ёж", foldCase("ПРИВЕТ ЁЖ", &buffer));
    try testing.expectEqualStrings("äöüß éçñãÿ", foldCase("ÄÖÜß ÉÇÑÃŸ", &buffer));
    try testing.expectEqualStrings("ąćęłńśźż", foldCase("ĄĆĘŁŃŚŹŻ", &buffer));
}

test "upperCase raises the letters foldCase lowers" {
    var buffer: [64]u8 = undefined;
    try testing.expectEqualStrings("ABC-1", upperCase("aBc-1", &buffer));
    try testing.expectEqualStrings("ПРИВЕТ ЁЖ", upperCase("Привет ёж", &buffer));
    try testing.expectEqualStrings("ÄÖÜß ÉÇÑÃŸ", upperCase("äöüß éçñãÿ", &buffer));
    try testing.expectEqualStrings("ĄĆĘŁŃŚŹŻ", upperCase("ąćęłńśźż", &buffer));
    try testing.expectEqualStrings("÷ ← 井", upperCase("÷ ← 井", &buffer));
}

test "every capital foldCase lowers comes back from upperCase" {
    for (0x80..0x800) |character| {
        const capital: u16 = @intCast(character);
        if (lowered(capital) != capital) try testing.expectEqual(capital, raised(lowered(capital)));
    }
}

test "foldCase leaves lowercase, other scripts and broken text alone" {
    var buffer: [64]u8 = undefined;
    for ([_][]const u8{ "ñ ńź я", "3 × 4 → 井", "\xC3", "\xC3(", "\xD0\xD0" }) |text| {
        try testing.expectEqualStrings(text, foldCase(text, &buffer));
    }
}
