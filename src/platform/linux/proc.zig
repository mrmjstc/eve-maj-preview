//! What Linux's /proc says about a process: the program it runs, its environment, when it started, and reading its files.
const std = @import("std");

/// The rate of /proc's clock ticks, which the kernel fixes at 100 for user space on x86 and ARM.
pub const USER_HZ = 100;
/// /proc/<pid>/stat's field holding the start time, counted from 1 as proc(5) does.
const START_TIME_FIELD = 22;
/// The first field after the command name, which may itself hold spaces and parentheses.
const FIRST_FIELD_AFTER_NAME = 3;
/// Far past a Proton game's environment, which runs to tens of KB.
const MAX_ENVIRONMENT_SIZE = 512 * 1024;
const READ_CHUNK_SIZE = 16 * 1024;

/// The process's first argument, Wine's Windows path to the .exe for a Wine program, copied into `buffer`; null if unreadable.
pub fn program(process_id: u32, buffer: []u8) ?[]const u8 {
    var path_buffer: [64]u8 = undefined;
    const path = std.mem.printSentinel(&path_buffer, "/proc/{d}/cmdline", .{process_id}, 0) catch unreachable;
    const cmdline = readAll(path, buffer) orelse return null;
    const end = std.mem.findScalar(u8, cmdline, 0) orelse cmdline.len;
    if (end == 0) return null;
    return cmdline[0..end];
}

/// Its `NAME=value` entries, each ended by a NUL, in `arena`; null if unreadable, e.g. another user's process.
pub fn environment(arena: std.mem.Allocator, process_id: u32) !?[]const u8 {
    var path_buffer: [64]u8 = undefined;
    const path = std.mem.printSentinel(&path_buffer, "/proc/{d}/environ", .{process_id}, 0) catch unreachable;
    return readAll(path, try arena.alloc(u8, MAX_ENVIRONMENT_SIZE));
}

/// `name`'s value in an environment as `environment` returns it; null if it isn't set.
pub fn environmentValue(entries: []const u8, name: []const u8) ?[]const u8 {
    var it = std.mem.tokenizeScalar(u8, entries, 0);
    while (it.next()) |entry| {
        const value = std.mem.cutPrefix(u8, entry, name) orelse continue;
        if (value.len > 0 and value[0] == '=') return value[1..];
    }
    return null;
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

/// Any file, however long, into `text`, read until the end since /proc files report a size of 0.
pub fn readGrowing(allocator: std.mem.Allocator, path: [*:0]const u8, text: *std.ArrayList(u8)) !void {
    text.clearRetainingCapacity();
    const fd = std.c.open(path, .{ .ACCMODE = .RDONLY, .CLOEXEC = true });
    if (fd < 0) return error.OpenFailed;
    defer _ = std.c.close(fd);
    while (true) {
        try text.ensureUnusedCapacity(allocator, READ_CHUNK_SIZE);
        const spare = text.unusedCapacitySlice();
        const read_count = std.c.read(fd, spare.ptr, spare.len);
        if (read_count < 0) return error.ReadFailed;
        if (read_count == 0) return;
        text.items.len += @intCast(read_count);
    }
}

/// Any small file, read until the end rather than by size, since /proc files report a size of 0; null if it can't be read.
pub fn readAll(path: [*:0]const u8, buffer: []u8) ?[]const u8 {
    const fd = std.c.open(path, .{ .ACCMODE = .RDONLY, .CLOEXEC = true });
    if (fd < 0) return null;
    defer _ = std.c.close(fd);
    var length: usize = 0;
    while (length < buffer.len) {
        const read_count = std.c.read(fd, buffer[length..].ptr, buffer.len - length);
        if (read_count < 0) return null;
        if (read_count == 0) break;
        length += @intCast(read_count);
    }
    return buffer[0..length];
}

/// From /proc/<pid>/stat's text: field `number`, counted from 1 as proc(5) does, from past the command name.
pub fn statField(stat: []const u8, number: usize) ?u64 {
    const name_end = std.mem.findScalarLast(u8, stat, ')') orelse return null;
    var fields = std.mem.tokenizeAny(u8, stat[name_end + 1 ..], " \n");
    var field_number: usize = FIRST_FIELD_AFTER_NAME;
    while (fields.next()) |field| : (field_number += 1) {
        if (field_number == number) return std.fmt.parseInt(u64, field, 10) catch null;
    }
    return null;
}

/// From /proc/<pid>/stat's text: clock ticks after boot.
fn startTicks(stat: []const u8) ?u64 {
    return statField(stat, START_TIME_FIELD);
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

test "environmentValue finds a variable by its whole name" {
    const entries = "HOME=/home/pilot\x00WINEPREFIX_OLD=/old\x00WINEPREFIX=/games/eve\x00EMPTY=\x00";
    try testing.expectEqualStrings("/games/eve", environmentValue(entries, "WINEPREFIX").?);
    try testing.expectEqualStrings("", environmentValue(entries, "EMPTY").?);
    try testing.expectEqual(null, environmentValue(entries, "WINE"));
    try testing.expectEqual(null, environmentValue(entries, "USER"));
}

test "bootSeconds finds the btime line" {
    try testing.expectEqual(1700000000, bootSeconds("cpu  1 2 3\nintr 5\nbtime 1700000000\nprocesses 9\n"));
    try testing.expectEqual(null, bootSeconds("cpu  1 2 3\n"));
}
