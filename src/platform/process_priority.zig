//! Another process's CPU priority and efficiency mode: Windows' priority classes and power throttling; the Linux and macOS builds have neither.
const builtin = @import("builtin");

const impl = switch (builtin.target.os.tag) {
    .windows => @import("windows/process_priority.zig"),
    .linux => @import("linux/process_priority.zig"),
    .macos => @import("macos/process_priority.zig"),
    else => @compileError("Unsupported OS"),
};

/// Whether Process.open can succeed; CPU Priority's settings are hidden where it can't.
pub const IS_SUPPORTED: bool = impl.IS_SUPPORTED;

pub const Priority = enum { below_normal, normal, above_normal };

pub const Throttle = enum {
    /// The OS decides, as for any process.
    default,
    /// Efficiency mode: lower clocks, or efficiency cores where the CPU has them.
    efficient,
    /// Never efficiency mode, even while minimized or covered.
    never,
};

/// A process opened to change its speed, which stays open until close, so its ID can't be reused meanwhile.
pub const Process = struct {
    impl: impl.Process,

    /// Doesn't log; read lastErrorCode for the OS's reason.
    pub fn open(process_id: u32) !Process {
        return .{ .impl = try .open(process_id) };
    }

    pub fn close(self: *const Process) void {
        self.impl.close();
    }

    /// Doesn't log; read lastErrorCode for the OS's reason.
    pub fn apply(self: *const Process, priority: Priority, throttle: Throttle) !void {
        try self.impl.apply(priority, throttle);
    }

    /// False, too, if it can't be read.
    pub fn hasPriority(self: *const Process, priority: Priority) bool {
        return self.impl.hasPriority(priority);
    }
};

/// The OS's code for this thread's last failure, for a log line.
pub fn lastErrorCode() u32 {
    return impl.lastErrorCode();
}
