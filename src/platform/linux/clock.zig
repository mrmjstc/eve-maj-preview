//! The clocks clock.zig offers, read through libc.
const std = @import("std");
const clock = @import("../clock.zig");

const LocalTime = clock.LocalTime;

/// libc's broken-down time, the same layout in glibc and musl.
const BrokenDownTime = extern struct {
    tm_sec: c_int,
    tm_min: c_int,
    tm_hour: c_int,
    tm_mday: c_int,
    tm_mon: c_int,
    tm_year: c_int,
    tm_wday: c_int,
    tm_yday: c_int,
    tm_isdst: c_int,
    tm_gmtoff: c_long,
    tm_zone: ?[*:0]const u8,
};

extern "c" fn localtime_r(timer: *const std.c.time_t, result: *BrokenDownTime) ?*BrokenDownTime;

/// Counts while suspended too, as Windows' tick count does.
pub fn millisecondsSinceBoot() u64 {
    var since_boot: std.c.timespec = undefined;
    if (std.c.clock_gettime(.BOOTTIME, &since_boot) != 0) return 0;
    return @as(u64, @intCast(since_boot.sec)) * std.time.ms_per_s + @as(u64, @intCast(@divTrunc(since_boot.nsec, std.time.ns_per_ms)));
}

pub fn microsecondsNow() u64 {
    var now: std.c.timespec = undefined;
    if (std.c.clock_gettime(.MONOTONIC, &now) != 0) return 0;
    return @as(u64, @intCast(now.sec)) * std.time.us_per_s + @as(u64, @intCast(@divTrunc(now.nsec, std.time.ns_per_us)));
}

pub fn unixSecondsNow() i64 {
    var now: std.c.timespec = undefined;
    if (std.c.clock_gettime(.REALTIME, &now) != 0) return 0;
    return now.sec;
}

pub fn localNow() ?LocalTime {
    var now: std.c.timespec = undefined;
    if (std.c.clock_gettime(.REALTIME, &now) != 0) return null;
    var local: BrokenDownTime = undefined;
    _ = localtime_r(&now.sec, &local) orelse return null;
    return .{
        .year = std.math.cast(u16, local.tm_year + 1900) orelse return null,
        .month = @intCast(local.tm_mon + 1),
        .day = @intCast(local.tm_mday),
        .hour = @intCast(local.tm_hour),
        .minute = @intCast(local.tm_min),
        .second = @intCast(local.tm_sec),
        .millisecond = @intCast(@divTrunc(now.nsec, std.time.ns_per_ms)),
    };
}
