//! The clocks clock.zig offers, read through Win32.
const std = @import("std");
const win32 = @import("../win32.zig");
const clock = @import("../clock.zig");

const LocalTime = clock.LocalTime;

pub fn millisecondsSinceBoot() u64 {
    return win32.GetTickCount64();
}

pub fn microsecondsNow() u64 {
    var count: i64 = 0;
    var frequency: i64 = 0;
    if (!win32.toBool(win32.QueryPerformanceCounter(&count)) or !win32.toBool(win32.QueryPerformanceFrequency(&frequency)) or frequency <= 0 or count < 0) return 0;
    return @intCast(@divTrunc(@as(i128, count) * std.time.us_per_s, frequency));
}

pub fn unixSecondsNow() i64 {
    return win32.unixSecondsNow();
}

/// Never null; optional to match Linux's.
pub fn localNow() ?LocalTime {
    var system_time: win32.SYSTEMTIME = undefined;
    win32.GetLocalTime(&system_time);
    return .{
        .year = system_time.wYear,
        .month = @intCast(system_time.wMonth),
        .day = @intCast(system_time.wDay),
        .hour = @intCast(system_time.wHour),
        .minute = @intCast(system_time.wMinute),
        .second = @intCast(system_time.wSecond),
        .millisecond = system_time.wMilliseconds,
    };
}
