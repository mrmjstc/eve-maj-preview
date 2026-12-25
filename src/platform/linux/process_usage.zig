//! Linux's side of process usage: /proc/<pid>/stat and statm, and video memory from the fdinfo of each DRM device the process holds open.
const std = @import("std");
const proc = @import("proc.zig");
const process_usage = @import("../process_usage.zig");
const log = @import("../../log.zig");

const slog = log.Scoped("process_usage");

/// /proc/<pid>/stat's user and kernel time, in clock ticks.
const USER_TIME_FIELD = 14;
const SYSTEM_TIME_FIELD = 15;
const DRM_DEVICE_PREFIX = "/dev/dri/";
/// The key amdgpu, among others, gives VRAM use under; drivers without it, such as NVIDIA's, leave VRAM unknown.
const VRAM_KEY = "drm-memory-vram";
const CLIENT_ID_KEY = "drm-client-id";
/// DRM clients remembered per process, so a duplicate isn't counted twice; a game opens one or two.
const MAX_CLIENTS = 16;

const DrmClient = struct {
    /// Null if the driver doesn't say, so it can't be told from a duplicate fd.
    id: ?u64,
    vram_bytes: u64,
};

pub const VideoMemory = struct {
    pub fn init() VideoMemory {
        return .{};
    }

    pub fn deinit(self: *VideoMemory, allocator: std.mem.Allocator) void {
        _ = self;
        _ = allocator;
    }

    pub fn read(self: *VideoMemory, allocator: std.mem.Allocator, process_ids: []const u32, bytes: []?u64) !void {
        _ = self;
        _ = allocator;
        for (process_ids, bytes) |process_id, *process_bytes| process_bytes.* = videoMemoryOf(process_id);
    }
};

pub fn usageOf(process_id: u32) ?process_usage.Usage {
    var path_buffer: [64]u8 = undefined;
    const stat_path = std.mem.printSentinel(&path_buffer, "/proc/{d}/stat", .{process_id}, 0) catch unreachable;
    var stat_buffer: [1024]u8 = undefined;
    const stat = proc.readAll(stat_path, &stat_buffer) orelse return null;
    const statm_path = std.mem.printSentinel(&path_buffer, "/proc/{d}/statm", .{process_id}, 0) catch unreachable;
    var statm_buffer: [256]u8 = undefined;
    const resident_pages = if (proc.readAll(statm_path, &statm_buffer)) |statm| residentPages(statm) else null;
    return .{
        .cpu_time_ms = cpuTimeMs(stat),
        .resident_bytes = if (resident_pages) |pages| pages * std.heap.pageSize() else null,
    };
}

pub fn logicalProcessorCount() u32 {
    const count = std.Thread.getCpuCount() catch |err| blk: {
        slog.warn("Failed to count the processors, so CPU use reads as if there were one: {}", .{err});
        break :blk 1;
    };
    return @intCast(@max(count, 1));
}

/// Counts each DRM client once, however many of the process's fds share it.
fn videoMemoryOf(process_id: u32) ?u64 {
    var dir_path_buffer: [64]u8 = undefined;
    const dir_path = std.mem.printSentinel(&dir_path_buffer, "/proc/{d}/fd", .{process_id}, 0) catch unreachable;
    const dir = std.c.opendir(dir_path.ptr) orelse return null;
    defer _ = std.c.closedir(dir);

    var client_ids: [MAX_CLIENTS]u64 = undefined;
    var client_count: usize = 0;
    var total_bytes: ?u64 = null;
    while (std.c.readdir(dir)) |entry| {
        const name = std.mem.sliceTo(&entry.name, 0);
        if (name[0] == '.') continue;
        // Holds the longest name `entry` can.
        var path_buffer: [@sizeOf(@TypeOf(entry.name)) + 32]u8 = undefined;
        const link_path = std.mem.printSentinel(&path_buffer, "/proc/{d}/fd/{s}", .{ process_id, name }, 0) catch unreachable;
        // readlink cuts a longer target short, which leaves its start to test.
        var link_buffer: [64]u8 = undefined;
        const link_length = std.c.readlink(link_path.ptr, &link_buffer, link_buffer.len);
        if (link_length <= 0 or !std.mem.startsWith(u8, link_buffer[0..@intCast(link_length)], DRM_DEVICE_PREFIX)) continue;

        const info_path = std.mem.printSentinel(&path_buffer, "/proc/{d}/fdinfo/{s}", .{ process_id, name }, 0) catch unreachable;
        var info_buffer: [4096]u8 = undefined;
        const client = parseDrmClient(proc.readAll(info_path, &info_buffer) orelse continue) orelse continue;
        if (client.id) |id| {
            if (std.mem.findScalar(u64, client_ids[0..client_count], id) != null) continue;
            if (client_count < client_ids.len) {
                client_ids[client_count] = id;
                client_count += 1;
            }
        }
        total_bytes = (total_bytes orelse 0) + client.vram_bytes;
    }
    return total_bytes;
}

/// The user and kernel time in /proc/<pid>/stat's text.
fn cpuTimeMs(stat: []const u8) ?u64 {
    const user_ticks = proc.statField(stat, USER_TIME_FIELD) orelse return null;
    const system_ticks = proc.statField(stat, SYSTEM_TIME_FIELD) orelse return null;
    return (user_ticks + system_ticks) * std.time.ms_per_s / proc.USER_HZ;
}

/// statm's second field.
fn residentPages(statm: []const u8) ?u64 {
    var fields = std.mem.tokenizeAny(u8, statm, " \n");
    _ = fields.next() orelse return null;
    return std.fmt.parseInt(u64, fields.next() orelse return null, 10) catch null;
}

/// Null for an fdinfo without VRAM use.
fn parseDrmClient(fdinfo: []const u8) ?DrmClient {
    var id: ?u64 = null;
    var vram_bytes: ?u64 = null;
    var lines = std.mem.tokenizeScalar(u8, fdinfo, '\n');
    while (lines.next()) |line| {
        const key, const value = std.mem.cutScalar(u8, line, ':') orelse continue;
        const trimmed = std.mem.trim(u8, value, " \t");
        if (std.mem.eql(u8, key, CLIENT_ID_KEY)) id = std.fmt.parseInt(u64, trimmed, 10) catch return null;
        if (std.mem.eql(u8, key, VRAM_KEY)) vram_bytes = parseMemorySize(trimmed);
    }
    return .{ .id = id, .vram_bytes = vram_bytes orelse return null };
}

/// A number of bytes with an optional KiB or MiB, as drm-usage-stats words it.
fn parseMemorySize(text: []const u8) ?u64 {
    const number, const unit = std.mem.cutScalar(u8, text, ' ') orelse .{ text, "" };
    const amount = std.fmt.parseInt(u64, number, 10) catch return null;
    const multiplier: u64 = if (unit.len == 0) 1 else if (std.mem.eql(u8, unit, "KiB")) 1024 else if (std.mem.eql(u8, unit, "MiB")) 1024 * 1024 else return null;
    return std.math.mul(u64, amount, multiplier) catch null;
}

const testing = std.testing;

test "cpuTimeMs adds user and kernel ticks, past a command name holding spaces" {
    const stat = "4242 (exe (file) x) S 1 4242 4242 0 -1 4194560 100 0 0 0 250 50 0 0 20 0 8 0 987654 123456 789 18446744073709551615\n";
    try testing.expectEqual(3000, cpuTimeMs(stat));
    try testing.expectEqual(null, cpuTimeMs("4242 (short) S 1"));
}

test "residentPages reads statm's second field" {
    try testing.expectEqual(5120, residentPages("40960 5120 1024 12 0 2048 0\n"));
    try testing.expectEqual(null, residentPages("40960"));
}

test "parseDrmClient reads amdgpu's client and VRAM use" {
    const fdinfo = "pos:\t0\nflags:\t02100002\ndrm-driver:\tamdgpu\ndrm-client-id:\t52\ndrm-pdev:\t0000:03:00.0\ndrm-memory-vram:\t123456 KiB\ndrm-memory-gtt: \t2048 KiB\n";
    const client = parseDrmClient(fdinfo).?;
    try testing.expectEqual(52, client.id);
    try testing.expectEqual(123456 * 1024, client.vram_bytes);
}

test "parseDrmClient leaves VRAM unknown where the driver doesn't report it" {
    try testing.expectEqual(null, parseDrmClient("pos:\t0\ndrm-driver:\ti915\ndrm-client-id:\t7\ndrm-total-system0:\t1024 KiB\n"));
}

test "parseMemorySize reads bytes, KiB and MiB, and rejects other units" {
    try testing.expectEqual(512, parseMemorySize("512"));
    try testing.expectEqual(2048, parseMemorySize("2 KiB"));
    try testing.expectEqual(3 * 1024 * 1024, parseMemorySize("3 MiB"));
    try testing.expectEqual(null, parseMemorySize("3 GB"));
}
