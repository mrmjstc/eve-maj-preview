//! Windows' side of process usage: GetProcessTimes and GetProcessMemoryInfo, and video memory from PDH's GPU Process Memory counters.
const std = @import("std");
const win32 = @import("win32.zig");
const process_usage = @import("../process_usage.zig");
const log = @import("../../log.zig");

const slog = log.Scoped("process_usage");

/// Instance names look like "pid_1234_luid_0x0_0xABCD_phys_0", one per process per physical adapter.
const VRAM_COUNTER_PATH = "\\GPU Process Memory(*)\\Dedicated Usage";
const PID_TOKEN = "pid_";
/// FILETIME counts 100 ns intervals.
const FILETIME_TICKS_PER_MS = 10_000;

const VramQuery = struct {
    query: win32.PDH_HQUERY,
    counter: win32.PDH_HCOUNTER,
};

pub const VideoMemory = struct {
    /// Null when the PDH counter couldn't be set up, so no process's use is known.
    query: ?VramQuery,
    /// Aligned for the counter items PDH writes at its start; reused between reads.
    buffer: std.array_list.Aligned(u8, .of(win32.PDH_FMT_COUNTERVALUE_ITEM_A)) = .empty,

    pub fn init() VideoMemory {
        var opened_query: ?win32.PDH_HQUERY = null;
        const open_status = win32.PdhOpenQueryA(null, 0, &opened_query);
        const query = if (open_status == 0) opened_query else null;
        if (query == null) {
            slog.warn("Failed to open a PDH query, so VRAM use won't show: PDH status 0x{x}", .{@as(u32, @bitCast(open_status))});
            return .{ .query = null };
        }
        var added_counter: ?win32.PDH_HCOUNTER = null;
        const add_status = win32.PdhAddEnglishCounterA(query.?, VRAM_COUNTER_PATH, 0, &added_counter);
        const counter = if (add_status == 0) added_counter else null;
        if (counter == null) {
            slog.warn("Failed to add PDH counter '{s}', so VRAM use won't show: PDH status 0x{x}", .{ VRAM_COUNTER_PATH, @as(u32, @bitCast(add_status)) });
            _ = win32.PdhCloseQuery(query.?);
            return .{ .query = null };
        }
        return .{ .query = .{ .query = query.?, .counter = counter.? } };
    }

    pub fn deinit(self: *VideoMemory, allocator: std.mem.Allocator) void {
        if (self.query) |vram_query| _ = win32.PdhCloseQuery(vram_query.query);
        self.buffer.deinit(allocator);
    }

    /// One wildcard query covers every process; each instance is matched to a process by its pid.
    pub fn read(self: *VideoMemory, allocator: std.mem.Allocator, process_ids: []const u32, bytes: []?u64) !void {
        @memset(bytes, null);
        const vram_query = self.query orelse return;
        if (win32.PdhCollectQueryData(vram_query.query) != 0) return error.CollectQueryDataFailed;

        var buffer_size: win32.DWORD = 0;
        var item_count: win32.DWORD = 0;
        const size_status = win32.PdhGetFormattedCounterArrayA(vram_query.counter, win32.PDH_FMT_LARGE, &buffer_size, &item_count, null);
        // No process is using video memory, or the display driver doesn't count it.
        if (size_status == win32.PDH_NO_DATA) return;
        if (size_status != win32.PDH_MORE_DATA) return error.SizeCounterArrayFailed;

        try self.buffer.resize(allocator, buffer_size);
        var out_size = buffer_size;
        var out_count: win32.DWORD = 0;
        if (win32.PdhGetFormattedCounterArrayA(vram_query.counter, win32.PDH_FMT_LARGE, &out_size, &out_count, self.buffer.items.ptr) != 0) return error.GetCounterArrayFailed;

        const items: [*]win32.PDH_FMT_COUNTERVALUE_ITEM_A = @ptrCast(self.buffer.items.ptr);
        for (items[0..out_count]) |item| {
            if (item.FmtValue.CStatus != 0) continue;
            const process_id = parsePidFromInstanceName(std.mem.sliceTo(item.szName, 0)) orelse continue;
            const index = std.mem.findScalar(u32, process_ids, process_id) orelse continue;
            bytes[index] = (bytes[index] orelse 0) + @as(u64, @intCast(@max(item.FmtValue.value.largeValue, 0)));
        }
    }
};

pub fn usageOf(process_id: u32) ?process_usage.Usage {
    const handle = win32.OpenProcess(win32.PROCESS_QUERY_LIMITED_INFORMATION, win32.FALSE, process_id) orelse return null;
    defer _ = win32.CloseHandle(handle);
    var usage: process_usage.Usage = .{ .cpu_time_ms = null, .resident_bytes = null };

    var creation_time: win32.FILETIME = undefined;
    var exit_time: win32.FILETIME = undefined;
    var kernel_time: win32.FILETIME = undefined;
    var user_time: win32.FILETIME = undefined;
    if (win32.toBool(win32.GetProcessTimes(handle, &creation_time, &exit_time, &kernel_time, &user_time))) {
        usage.cpu_time_ms = (kernel_time.toU64() + user_time.toU64()) / FILETIME_TICKS_PER_MS;
    }

    var memory_counters: win32.PROCESS_MEMORY_COUNTERS = undefined;
    memory_counters.cb = @sizeOf(win32.PROCESS_MEMORY_COUNTERS);
    if (win32.toBool(win32.GetProcessMemoryInfo(handle, &memory_counters, memory_counters.cb))) {
        usage.resident_bytes = memory_counters.WorkingSetSize;
    }
    return usage;
}

pub fn logicalProcessorCount() u32 {
    return @max(win32.GetActiveProcessorCount(win32.ALL_PROCESSOR_GROUPS), 1);
}

/// Null when there's no "pid_<N>", or N overflows a DWORD.
fn parsePidFromInstanceName(name: []const u8) ?win32.DWORD {
    const pid_index = std.mem.find(u8, name, PID_TOKEN) orelse return null;
    var process_id: win32.DWORD = 0;
    var digit_count: usize = 0;
    for (name[pid_index + PID_TOKEN.len ..]) |character| {
        if (!std.ascii.isDigit(character)) break;
        const shifted = @mulWithOverflow(process_id, 10);
        const added = @addWithOverflow(shifted[0], @as(win32.DWORD, character - '0'));
        if (shifted[1] != 0 or added[1] != 0) return null;
        process_id = added[0];
        digit_count += 1;
    }
    return if (digit_count == 0) null else process_id;
}

const testing = std.testing;

test "parsePidFromInstanceName reads the pid and rejects names without one" {
    try testing.expectEqual(1234, parsePidFromInstanceName("pid_1234_luid_0x0_0xABCD_phys_0"));
    try testing.expectEqual(null, parsePidFromInstanceName("luid_0x0_0xABCD_phys_0"));
    try testing.expectEqual(null, parsePidFromInstanceName("pid__luid_0x0"));
    try testing.expectEqual(null, parsePidFromInstanceName("pid_99999999999_luid_0x0"));
}
