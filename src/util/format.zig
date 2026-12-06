//! Number formatting for on-screen stats.
const std = @import("std");

/// Groups only the leading digits ("12405.3 m3/min" -> "12,405.3 m3/min"); `text` unchanged if `buffer` is too small.
pub fn insertThousandsSeparators(buffer: []u8, text: []const u8) []const u8 {
    var digit_end: usize = 0;
    while (digit_end < text.len and std.ascii.isDigit(text[digit_end])) : (digit_end += 1) {}
    if (digit_end <= 3) return text;

    const first_group = if (digit_end % 3 == 0) 3 else digit_end % 3;
    if (first_group > buffer.len) return text;
    @memcpy(buffer[0..first_group], text[0..first_group]);
    var out_length = first_group;

    var i = first_group;
    while (i < digit_end) : (i += 3) {
        if (out_length + 4 > buffer.len) return text;
        buffer[out_length] = ',';
        @memcpy(buffer[out_length + 1 ..][0..3], text[i..][0..3]);
        out_length += 4;
    }

    const rest = text[digit_end..];
    if (out_length + rest.len > buffer.len) return text;
    @memcpy(buffer[out_length..][0..rest.len], rest);
    return buffer[0 .. out_length + rest.len];
}

/// With k/m/b suffixes (3_481_800_000 -> "3.48b", 2_450_000 -> "2.5m", 200_000 -> "200k", 850 -> "850"); "?" if `buffer` is too small.
pub fn formatIskAbbreviated(buffer: []u8, value: f32) []const u8 {
    const abs_value = @abs(value);
    if (abs_value >= 999_950_000.0) {
        return std.mem.print(buffer, "{d:.2}b", .{value / 1_000_000_000.0}) catch "?";
    } else if (abs_value >= 999_500.0) {
        return std.mem.print(buffer, "{d:.1}m", .{value / 1_000_000.0}) catch "?";
    } else if (abs_value >= 999.5) {
        return std.mem.print(buffer, "{d:.0}k", .{value / 1_000.0}) catch "?";
    } else {
        return std.mem.print(buffer, "{d:.0}", .{value}) catch "?";
    }
}

/// One decimal under 10, so low-yield ore doesn't read "0", else whole with thousands separators; "?" if `buffer` is too small.
pub fn formatMinedVolume(buffer: []u8, value: f32) []const u8 {
    var raw_buffer: [32]u8 = undefined;
    const raw = (if (value < 10.0) std.mem.print(&raw_buffer, "{d:.1}", .{value}) else std.mem.print(&raw_buffer, "{d:.0}", .{value})) catch return "?";
    const grouped = insertThousandsSeparators(buffer, raw);
    if (grouped.ptr == buffer.ptr) return grouped;
    // Ungrouped, it still points into raw_buffer.
    if (raw.len > buffer.len) return "?";
    @memcpy(buffer[0..raw.len], raw);
    return buffer[0..raw.len];
}

/// Whole minutes as "42m", or "3h 07m" from an hour on; "?" if `buffer` is too small.
pub fn formatSessionDuration(buffer: []u8, minutes: u64) []const u8 {
    if (minutes < 60) return std.mem.print(buffer, "{d}m", .{minutes}) catch "?";
    return std.mem.print(buffer, "{d}h {d:0>2}m", .{ minutes / 60, minutes % 60 }) catch "?";
}

const testing = std.testing;

test "insertThousandsSeparators groups the leading digits only" {
    var buffer: [32]u8 = undefined;
    try testing.expectEqualStrings("12,405.3 m3/min", insertThousandsSeparators(&buffer, "12405.3 m3/min"));
    try testing.expectEqualStrings("123,456", insertThousandsSeparators(&buffer, "123456"));
    try testing.expectEqualStrings("1,234,567 ISK", insertThousandsSeparators(&buffer, "1234567 ISK"));
    try testing.expectEqualStrings("123", insertThousandsSeparators(&buffer, "123"));
    try testing.expectEqualStrings("-1234", insertThousandsSeparators(&buffer, "-1234"));
}

test "insertThousandsSeparators returns the text unchanged when the buffer is too small" {
    var buffer: [5]u8 = undefined;
    try testing.expectEqualStrings("12345", insertThousandsSeparators(&buffer, "12345"));
}

test "formatIskAbbreviated switches suffix at a thousand and a million" {
    var buffer: [32]u8 = undefined;
    try testing.expectEqualStrings("850", formatIskAbbreviated(&buffer, 850.0));
    try testing.expectEqualStrings("1k", formatIskAbbreviated(&buffer, 1_000.0));
    try testing.expectEqualStrings("200k", formatIskAbbreviated(&buffer, 200_000.0));
    try testing.expectEqualStrings("1.0m", formatIskAbbreviated(&buffer, 1_000_000.0));
    try testing.expectEqualStrings("2.5m", formatIskAbbreviated(&buffer, 2_460_000.0));
    try testing.expectEqualStrings("-1.5m", formatIskAbbreviated(&buffer, -1_500_000.0));
}

test "formatIskAbbreviated never shows 1000 before a suffix" {
    var buffer: [32]u8 = undefined;
    try testing.expectEqualStrings("999", formatIskAbbreviated(&buffer, 999.4));
    try testing.expectEqualStrings("1k", formatIskAbbreviated(&buffer, 999.6));
    try testing.expectEqualStrings("999k", formatIskAbbreviated(&buffer, 999_400.0));
    try testing.expectEqualStrings("1.0m", formatIskAbbreviated(&buffer, 999_720.0));
    try testing.expectEqualStrings("-1.0m", formatIskAbbreviated(&buffer, -999_720.0));
    try testing.expectEqualStrings("999.9m", formatIskAbbreviated(&buffer, 999_900_000.0));
    try testing.expectEqualStrings("1.00b", formatIskAbbreviated(&buffer, 999_960_000.0));
}

test "formatIskAbbreviated switches to billions with two decimals" {
    var buffer: [32]u8 = undefined;
    try testing.expectEqualStrings("3.48b", formatIskAbbreviated(&buffer, 3_481_800_000.0));
    try testing.expectEqualStrings("-2.50b", formatIskAbbreviated(&buffer, -2_500_000_000.0));
}

test "formatMinedVolume keeps a decimal under ten and groups thousands" {
    var buffer: [32]u8 = undefined;
    try testing.expectEqualStrings("4.2", formatMinedVolume(&buffer, 4.24));
    try testing.expectEqualStrings("412", formatMinedVolume(&buffer, 412.4));
    try testing.expectEqualStrings("12,840", formatMinedVolume(&buffer, 12_840.0));
}

test "formatMinedVolume returns a short result in the caller's buffer" {
    var buffer: [32]u8 = undefined;
    const text = formatMinedVolume(&buffer, 21.4);
    try testing.expectEqual(&buffer, text.ptr);
}

test "formatSessionDuration switches to hours at sixty minutes and pads the minutes" {
    var buffer: [32]u8 = undefined;
    try testing.expectEqualStrings("0m", formatSessionDuration(&buffer, 0));
    try testing.expectEqualStrings("59m", formatSessionDuration(&buffer, 59));
    try testing.expectEqualStrings("1h 00m", formatSessionDuration(&buffer, 60));
    try testing.expectEqualStrings("3h 07m", formatSessionDuration(&buffer, 187));
    try testing.expectEqualStrings("25h 59m", formatSessionDuration(&buffer, 1559));
}
