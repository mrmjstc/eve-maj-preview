//! How much CPU, memory and video memory a process uses: Windows' process counters and PDH, Linux's /proc and DRM fdinfo, or macOS's libproc.
const std = @import("std");
const builtin = @import("builtin");

const impl = switch (builtin.target.os.tag) {
    .windows => @import("windows/process_usage.zig"),
    .linux => @import("linux/process_usage.zig"),
    .macos => @import("macos/process_usage.zig"),
    else => @compileError("Unsupported OS"),
};

pub const Usage = struct {
    /// User and kernel time together; null if unreadable.
    cpu_time_ms: ?u64,
    /// The working set on Windows, the resident set on Linux, the physical footprint on macOS; null if unreadable.
    resident_bytes: ?u64,
};

pub const VideoMemory = struct {
    impl: impl.VideoMemory,

    /// Logs why, if it will never read anything.
    pub fn init() VideoMemory {
        return .{ .impl = .init() };
    }

    pub fn deinit(self: *VideoMemory, allocator: std.mem.Allocator) void {
        self.impl.deinit(allocator);
    }

    /// Fills each `bytes[i]` with `process_ids[i]`'s use, null where the OS or driver doesn't say.
    pub fn read(self: *VideoMemory, allocator: std.mem.Allocator, process_ids: []const u32, bytes: []?u64) !void {
        return self.impl.read(allocator, process_ids, bytes);
    }
};

/// Null if the process can't be opened, e.g. once it has exited.
pub fn usageOf(process_id: u32) ?Usage {
    return impl.usageOf(process_id);
}

/// At least 1.
pub fn logicalProcessorCount() u32 {
    return impl.logicalProcessorCount();
}
