//! UTC calendar times as Unix seconds.
const std = @import("std");

/// Proleptic Gregorian; the caller has checked each field's range.
pub const UtcTime = struct {
    year: i64,
    month: i64,
    day: i64,
    hour: i64 = 0,
    minute: i64 = 0,
    second: i64 = 0,
};

pub fn unixSeconds(time: UtcTime) i64 {
    return daysFromCivil(time.year, time.month, time.day) * std.time.s_per_day + time.hour * std.time.s_per_hour + time.minute * std.time.s_per_min + time.second;
}

/// "2026-11-09T22:54:09Z", as ESI writes times, to seconds since 1970.
pub fn parseUtcSeconds(text: []const u8) !i64 {
    if (text.len < 19 or text[4] != '-' or text[7] != '-' or text[10] != 'T' or text[13] != ':' or text[16] != ':') return error.InvalidTimestamp;
    const year = try std.fmt.parseInt(i64, text[0..4], 10);
    const month = try std.fmt.parseInt(i64, text[5..7], 10);
    const day = try std.fmt.parseInt(i64, text[8..10], 10);
    const hour = try std.fmt.parseInt(i64, text[11..13], 10);
    const minute = try std.fmt.parseInt(i64, text[14..16], 10);
    const second = try std.fmt.parseInt(i64, text[17..19], 10);
    if (month < 1 or month > 12 or day < 1 or day > 31 or hour > 23 or minute > 59 or second > 60) return error.InvalidTimestamp;
    return unixSeconds(.{ .year = year, .month = month, .day = day, .hour = hour, .minute = minute, .second = second });
}

/// Days since 1970-01-01, by Howard Hinnant's published days_from_civil.
fn daysFromCivil(year: i64, month: i64, day: i64) i64 {
    const march_year = if (month <= 2) year - 1 else year;
    const era = @divFloor(march_year, 400);
    const year_of_era = march_year - era * 400;
    const day_of_year = @divFloor(153 * (if (month > 2) month - 3 else month + 9) + 2, 5) + day - 1;
    const day_of_era = year_of_era * 365 + @divFloor(year_of_era, 4) - @divFloor(year_of_era, 100) + day_of_year;
    return era * 146097 + day_of_era - 719468;
}

const testing = std.testing;

test "unixSeconds counts from the 1970 epoch" {
    try testing.expectEqual(0, unixSeconds(.{ .year = 1970, .month = 1, .day = 1 }));
    try testing.expectEqual(-1, unixSeconds(.{ .year = 1969, .month = 12, .day = 31, .hour = 23, .minute = 59, .second = 59 }));
}

test "unixSeconds counts leap days, including 2000's" {
    try testing.expectEqual(951825600, unixSeconds(.{ .year = 2000, .month = 2, .day = 29, .hour = 12 }));
    try testing.expectEqual(1735689599, unixSeconds(.{ .year = 2024, .month = 12, .day = 31, .hour = 23, .minute = 59, .second = 59 }));
}

test "parseUtcSeconds reads ESI's times" {
    try testing.expectEqual(0, try parseUtcSeconds("1970-01-01T00:00:00Z"));
    try testing.expectEqual(951782400, try parseUtcSeconds("2000-02-29T00:00:00Z"));
    try testing.expectEqual(1794264849, try parseUtcSeconds("2026-11-09T22:54:09Z"));
    try testing.expectError(error.InvalidTimestamp, parseUtcSeconds("2026-11-09 22:54"));
}
