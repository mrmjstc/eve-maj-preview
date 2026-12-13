//! How much CPU, memory and video memory a process uses: Windows' process counters and PDH, or Linux's /proc and DRM fdinfo.
const builtin = @import("builtin");

const impl = switch (builtin.os.tag) {
    .windows => @import("windows/process_usage.zig"),
    .linux => @import("linux/process_usage.zig"),
    else => @compileError("Unsupported OS"),
};

pub const Usage = struct {
    /// User and kernel time together; null if unreadable.
    cpu_time_ms: ?u64,
    /// The working set on Windows, the resident set on Linux; null if unreadable.
    resident_bytes: ?u64,
};

/// `init()` logs why, if it will never read anything; `deinit(allocator)`.
/// `read(allocator, process_ids, bytes)`: fills each `bytes[i]` with `process_ids[i]`'s use, null where the OS or driver doesn't say.
pub const VideoMemory = impl.VideoMemory;

/// Null if the process can't be opened, e.g. once it has exited.
pub fn usageOf(process_id: u32) ?Usage {
    return impl.usageOf(process_id);
}

/// At least 1.
pub fn logicalProcessorCount() u32 {
    return impl.logicalProcessorCount();
}
