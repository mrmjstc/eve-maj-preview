//! CPU, RAM and VRAM use of each EVE client's process.
const std = @import("std");
const clock = @import("../platform/clock.zig");
const process_usage = @import("../platform/process_usage.zig");
const scout = @import("../clients/scout.zig");
const log = @import("../log.zig");

const slog = log.Scoped("activity_resources");

const BYTES_PER_MB = 1024.0 * 1024.0;

pub const ProcessResourceStats = struct {
    cpu_percent: f32 = 0,
    ram_mb: f32 = 0,
    vram_mb: f32 = 0,
    has_vram: bool = false,
};

const CpuSample = struct {
    cpu_time_ms: u64,
    wall_time: clock.Ticks,
};

/// Main thread only, so unlocked.
pub const ResourceTracker = struct {
    allocator: std.mem.Allocator,
    cpu_samples: std.AutoHashMapUnmanaged(u32, CpuSample) = .empty,
    stats: std.AutoHashMapUnmanaged(u32, ProcessResourceStats) = .empty,
    logical_processor_count: u32,
    video_memory: process_usage.VideoMemory,
    /// Reused between VRAM reads, matched by index.
    vram_process_ids: std.ArrayList(u32) = .empty,
    /// Reused between VRAM reads, matched by index.
    vram_bytes: std.ArrayList(?u64) = .empty,

    pub fn init(allocator: std.mem.Allocator) ResourceTracker {
        return .{
            .allocator = allocator,
            .logical_processor_count = process_usage.logicalProcessorCount(),
            .video_memory = .init(),
        };
    }

    pub fn deinit(self: *ResourceTracker) void {
        self.video_memory.deinit(self.allocator);
        self.vram_process_ids.deinit(self.allocator);
        self.vram_bytes.deinit(self.allocator);
        self.cpu_samples.deinit(self.allocator);
        self.stats.deinit(self.allocator);
    }

    pub fn getStats(self: *const ResourceTracker, process_id: u32) ProcessResourceStats {
        return self.stats.get(process_id) orelse .{};
    }

    /// Too costly for every timer tick; call it on a throttled interval.
    pub fn sampleAll(self: *ResourceTracker, windows: []const scout.EveWindow, now: clock.Ticks) void {
        for (windows) |eve_window| {
            if (eve_window.process_id == 0) continue;
            self.sampleCpuAndRam(eve_window.process_id, now);
        }
        self.sampleVram() catch |err| {
            slog.warn("Failed to poll VRAM use: {}", .{err});
        };
        self.pruneStale(windows);
    }

    fn sampleCpuAndRam(self: *ResourceTracker, process_id: u32, now: clock.Ticks) void {
        // Not logged: this runs every sample, and fails only for a client that has just closed.
        const usage = process_usage.usageOf(process_id) orelse return;

        const entry = self.stats.getOrPut(self.allocator, process_id) catch |err| {
            slog.warn("Failed to track stats for pid {}: {}", .{ process_id, err });
            return;
        };
        if (!entry.found_existing) entry.value_ptr.* = .{};

        if (usage.cpu_time_ms) |cpu_time_ms| {
            if (self.cpu_samples.get(process_id)) |previous| {
                const wall_delta_ms = now.elapsedSince(previous.wall_time);
                if (wall_delta_ms > 0 and cpu_time_ms >= previous.cpu_time_ms) {
                    entry.value_ptr.cpu_percent = cpuPercent(cpu_time_ms - previous.cpu_time_ms, wall_delta_ms, self.logical_processor_count);
                }
            }
            self.cpu_samples.put(self.allocator, process_id, .{ .cpu_time_ms = cpu_time_ms, .wall_time = now }) catch |err| {
                slog.warn("Failed to record CPU sample for pid {}: {}", .{ process_id, err });
            };
        }

        if (usage.resident_bytes) |resident_bytes| {
            entry.value_ptr.ram_mb = @as(f32, @floatFromInt(resident_bytes)) / BYTES_PER_MB;
        }
    }

    /// Leaves every client's VRAM unknown if the read fails.
    fn sampleVram(self: *ResourceTracker) !void {
        self.vram_process_ids.clearRetainingCapacity();
        var it = self.stats.iterator();
        while (it.next()) |entry| {
            entry.value_ptr.vram_mb = 0;
            entry.value_ptr.has_vram = false;
            try self.vram_process_ids.append(self.allocator, entry.key_ptr.*);
        }
        try self.vram_bytes.resize(self.allocator, self.vram_process_ids.items.len);
        try self.video_memory.read(self.allocator, self.vram_process_ids.items, self.vram_bytes.items);

        for (self.vram_process_ids.items, self.vram_bytes.items) |process_id, bytes| {
            const vram_bytes = bytes orelse continue;
            const process_stats = self.stats.getPtr(process_id) orelse continue;
            process_stats.vram_mb = @as(f32, @floatFromInt(vram_bytes)) / BYTES_PER_MB;
            process_stats.has_vram = true;
        }
    }

    fn pruneStale(self: *ResourceTracker, windows: []const scout.EveWindow) void {
        var stale: std.ArrayList(u32) = .empty;
        defer stale.deinit(self.allocator);

        var it = self.stats.keyIterator();
        outer: while (it.next()) |process_id_ptr| {
            for (windows) |eve_window| {
                if (eve_window.process_id == process_id_ptr.*) continue :outer;
            }
            stale.append(self.allocator, process_id_ptr.*) catch |err| {
                slog.warn("Failed to queue pid {} for pruning: {}", .{ process_id_ptr.*, err });
                continue;
            };
        }
        for (stale.items) |process_id| {
            _ = self.stats.remove(process_id);
            _ = self.cpu_samples.remove(process_id);
        }
    }
};

/// Of every logical processor together, so a process busy on one of eight reads 12.5.
fn cpuPercent(cpu_delta_ms: u64, wall_delta_ms: u64, logical_processor_count: u32) f32 {
    const raw_percent = @as(f64, @floatFromInt(cpu_delta_ms)) / @as(f64, @floatFromInt(wall_delta_ms)) / @as(f64, @floatFromInt(logical_processor_count)) * 100.0;
    return @floatCast(std.math.clamp(raw_percent, 0.0, 100.0));
}

const testing = std.testing;

test "cpuPercent spreads CPU time over every processor and caps at 100" {
    try testing.expectEqual(12.5, cpuPercent(1000, 1000, 8));
    try testing.expectEqual(50.0, cpuPercent(500, 1000, 1));
    try testing.expectEqual(100.0, cpuPercent(3000, 1000, 2));
}
