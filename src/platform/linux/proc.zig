//! What Linux's /proc says about a process: the program it runs and when it started.
const std = @import("std");

/// The rate of /proc's clock ticks, which the kernel fixes at 100 for user space on x86 and ARM.
const USER_HZ = 100;
/// /proc/<pid>/stat's field holding the start time, counted from 1 as proc(5) does.
const START_TIME_FIELD = 22;
/// The first field after the command name, which may itself hold spaces and parentheses.
const FIRST_FIELD_AFTER_NAME = 3;

/// The process's first argument, Wine's Windows path to the .exe for a Wine program, copied into `buffer`; null if unreadable.
pub fn program(process_id: u32, buffer: []u8) ?[]const u8 {
    var path_buffer: [64]u8 = undefined;
    const path = std.mem.printSentinel(&path_buffer, "/proc/{d}/cmdline", .{process_id}, 0) catch unreachable;
    const cmdline = readAll(path, buffer) orelse return null;
    const end = std.mem.findScalar(u8, cmdline, 0) orelse cmdline.len;
    if (end == 0) return null;
    return cmdline[0..end];
}

/// UTC Unix seconds; null if /proc can't say.
pub fn startSeconds(process_id: u32) ?i64 {
    var path_buffer: [64]u8 = undefined;
    const path = std.mem.printSentinel(&path_buffer, "/proc/{d}/stat", .{process_id}, 0) catch unreachable;
    var stat_buffer: [1024]u8 = undefined;
    const start_ticks = startTicks(readAll(path, &stat_buffer) orelse return null) orelse return null;
    var system_buffer: [16 * 1024]u8 = undefined;
    const boot_seconds = bootSeconds(readAll("/proc/stat", &system_buffer) orelse return null) orelse return null;
    return boot_seconds + @as(i64, @intCast(start_ticks / USER_HZ));
}

/// Until the end rather than by size, since /proc files report a size of 0; null if it can't be opened.
fn readAll(path: [*:0]const u8, buffer: []u8) ?[]const u8 {
    const fd = std.c.open(path, .{ .ACCMODE = .RDONLY, .CLOEXEC = true });
    if (fd < 0) return null;
    defer _ = std.c.close(fd);
    var length: usize = 0;
    while (length < buffer.len) {
        const read_count = std.c.read(fd, buffer[length..].ptr, buffer.len - length);
        if (read_count <= 0) break;
        length += @intCast(read_count);
    }
    return buffer[0..length];
}

/// From /proc/<pid>/stat's text: clock ticks after boot.
fn startTicks(stat: []const u8) ?u64 {
    const name_end = std.mem.findScalarLast(u8, stat, ')') orelse return null;
    var fields = std.mem.tokenizeScalar(u8, stat[name_end + 1 ..], ' ');
    var field_number: usize = FIRST_FIELD_AFTER_NAME;
    while (fields.next()) |field| : (field_number += 1) {
        if (field_number == START_TIME_FIELD) return std.fmt.parseInt(u64, field, 10) catch null;
    }
    return null;
}

/// From /proc/stat's text: the boot time in UTC Unix seconds.
fn bootSeconds(system_stat: []const u8) ?i64 {
    var lines = std.mem.tokenizeScalar(u8, system_stat, '\n');
    while (lines.next()) |line| {
        const value = std.mem.cutPrefix(u8, line, "btime ") orelse continue;
        return std.fmt.parseInt(i64, std.mem.trim(u8, value, " "), 10) catch null;
    }
    return null;
}

const testing = std.testing;

test "startTicks reads field 22, past a command name holding spaces and parentheses" {
    const stat = "4242 (exe (file) x) S 1 4242 4242 0 -1 4194560 100 0 0 0 5 3 0 0 20 0 8 0 987654 123456 789 18446744073709551615";
    try testing.expectEqual(987654, startTicks(stat));
    try testing.expectEqual(null, startTicks("4242 (short) S 1"));
}

test "bootSeconds finds the btime line" {
    try testing.expectEqual(1700000000, bootSeconds("cpu  1 2 3\nintr 5\nbtime 1700000000\nprocesses 9\n"));
    try testing.expectEqual(null, bootSeconds("cpu  1 2 3\n"));
}
