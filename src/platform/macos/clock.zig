//! The clocks clock.zig offers on macOS, read through libc.
const std = @import("std");
const clock = @import("../linux/clock.zig");

pub const microsecondsNow = clock.microsecondsNow;
pub const unixSecondsNow = clock.unixSecondsNow;
pub const localNow = clock.localNow;

/// macOS's monotonic clock counts while asleep too, as Windows' tick count does.
pub fn millisecondsSinceBoot() u64 {
    var since_boot: std.c.timespec = undefined;
    if (std.c.clock_gettime(.MONOTONIC, &since_boot) != 0) return 0;
    return @as(u64, @intCast(since_boot.sec)) * std.time.ms_per_s + @as(u64, @intCast(@divTrunc(since_boot.nsec, std.time.ns_per_ms)));
}
