//! macOS's side of process usage: proc_pid_rusage's CPU time and memory footprint; video memory isn't reported per process.
const std = @import("std");
const process_usage_mod = @import("../linux/process_usage.zig");
const process_usage = @import("../process_usage.zig");

pub const logicalProcessorCount = process_usage_mod.logicalProcessorCount;

/// The system's timebase: nanoseconds are mach absolute time * numer / denom.
const Timebase = extern struct { numer: u32, denom: u32 };

extern "c" fn mach_timebase_info(info: *Timebase) c_int;
extern fn services_process_usage(process_id: i32, user_time: *u64, system_time: *u64, footprint_bytes: *u64) bool;

pub const VideoMemory = struct {
    pub fn init() VideoMemory {
        return .{};
    }

    pub fn deinit(_: *VideoMemory, _: std.mem.Allocator) void {}

    pub fn read(_: *VideoMemory, _: std.mem.Allocator, _: []const u32, bytes: []?u64) !void {
        @memset(bytes, null);
    }
};

/// The memory is the physical footprint, which Activity Monitor shows.
pub fn usageOf(process_id: u32) ?process_usage.Usage {
    const id = std.math.cast(i32, process_id) orelse return null;
    var user_time: u64 = 0;
    var system_time: u64 = 0;
    var footprint_bytes: u64 = 0;
    if (!services_process_usage(id, &user_time, &system_time, &footprint_bytes)) return null;
    var timebase: Timebase = .{ .numer = 0, .denom = 0 };
    const has_timebase = mach_timebase_info(&timebase) == 0 and timebase.denom != 0;
    return .{
        .cpu_time_ms = if (has_timebase) millisecondsOf(user_time +| system_time, timebase) else null,
        .resident_bytes = footprint_bytes,
    };
}

/// Widened, as the product passes 64 bits after days of CPU time.
fn millisecondsOf(mach_time: u64, timebase: Timebase) u64 {
    const nanoseconds = @as(u128, mach_time) * timebase.numer / timebase.denom;
    return std.math.cast(u64, nanoseconds / std.time.ns_per_ms) orelse std.math.maxInt(u64);
}

const testing = std.testing;

test "millisecondsOf converts Apple silicon's and Intel's time units" {
    try testing.expectEqual(1000, millisecondsOf(24_000_000, .{ .numer = 125, .denom = 3 }));
    try testing.expectEqual(1000, millisecondsOf(1_000_000_000, .{ .numer = 1, .denom = 1 }));
}

test "millisecondsOf doesn't overflow on a long-running process" {
    try testing.expectEqual(768_614_336_404_564, millisecondsOf(std.math.maxInt(u64), .{ .numer = 125, .denom = 3 }));
}
