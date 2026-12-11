//! The local wall-clock time and the monotonic clocks, on Windows and on Linux.
const std = @import("std");
const builtin = @import("builtin");
const win32 = @import("win32.zig");

pub const LocalTime = struct {
    year: u16,
    /// 1 to 12.
    month: u8,
    day: u8,
    hour: u8,
    minute: u8,
    second: u8,
    millisecond: u16,
};

/// Monotonic milliseconds since boot, a type of its own so a wall-clock time can't be compared against it by mistake.
pub const Ticks = struct {
    ms: u64 = 0,

    /// Zero on Linux if the clock can't be read.
    pub fn now() Ticks {
        if (builtin.os.tag == .windows) return .{ .ms = win32.GetTickCount64() };
        var since_boot: std.c.timespec = undefined;
        if (std.c.clock_gettime(.BOOTTIME, &since_boot) != 0) return .{};
        return .{ .ms = @as(u64, @intCast(since_boot.sec)) * std.time.ms_per_s + @as(u64, @intCast(@divTrunc(since_boot.nsec, std.time.ns_per_ms))) };
    }

    /// In ms; 0 if `earlier` is somehow later.
    pub fn elapsedSince(self: Ticks, earlier: Ticks) u64 {
        return self.ms -| earlier.ms;
    }

    pub fn isZero(self: Ticks) bool {
        return self.ms == 0;
    }
};

/// libc's broken-down time, the same layout in glibc and musl.
const tm = extern struct {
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

extern "c" fn localtime_r(timer: *const std.c.time_t, result: *tm) ?*tm;

/// Monotonic microseconds, for timing work too short for Ticks; 0 if the counter can't be read.
pub fn microsecondsNow() u64 {
    if (builtin.os.tag == .windows) {
        var count: i64 = 0;
        var frequency: i64 = 0;
        if (!win32.toBool(win32.QueryPerformanceCounter(&count)) or !win32.toBool(win32.QueryPerformanceFrequency(&frequency)) or frequency <= 0 or count < 0) return 0;
        return @intCast(@divTrunc(@as(i128, count) * std.time.us_per_s, frequency));
    }
    var now: std.c.timespec = undefined;
    if (std.c.clock_gettime(.MONOTONIC, &now) != 0) return 0;
    return @as(u64, @intCast(now.sec)) * std.time.us_per_s + @as(u64, @intCast(@divTrunc(now.nsec, std.time.ns_per_us)));
}

/// UTC; 0 if the clock can't be read, which no caller's date ever is.
pub fn unixSecondsNow() i64 {
    if (builtin.os.tag == .windows) return win32.unixSecondsNow();
    var now: std.c.timespec = undefined;
    if (std.c.clock_gettime(.REALTIME, &now) != 0) return 0;
    return now.sec;
}

/// Null only on Linux, when the clock or the time zone can't be read.
pub fn localNow() ?LocalTime {
    if (builtin.os.tag == .windows) return windowsLocalNow();
    return libcLocalNow();
}

fn windowsLocalNow() LocalTime {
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

fn libcLocalNow() ?LocalTime {
    var now: std.c.timespec = undefined;
    if (std.c.clock_gettime(.REALTIME, &now) != 0) return null;
    var local: tm = undefined;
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
