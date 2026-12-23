//! The local wall-clock time and the monotonic clocks, on Windows, Linux and macOS.
const builtin = @import("builtin");

const impl = switch (builtin.target.os.tag) {
    .windows => @import("windows/clock.zig"),
    .linux => @import("linux/clock.zig"),
    .macos => @import("macos/clock.zig"),
    else => @compileError("Unsupported OS"),
};

pub const LocalTime = struct {
    year: u16,
    /// 1 to 12.
    month: u8,
    day: u8,
    hour: u8,
    minute: u8,
    second: u8,
    millisecond: u16,
};

/// Monotonic milliseconds since boot, a type of its own so a wall-clock time can't be compared against it by mistake.
pub const Ticks = struct {
    ms: u64 = 0,

    /// Zero on Linux and macOS if the clock can't be read.
    pub fn now() Ticks {
        return .{ .ms = impl.millisecondsSinceBoot() };
    }

    /// In ms; 0 if `earlier` is somehow later.
    pub fn elapsedSince(self: Ticks, earlier: Ticks) u64 {
        return self.ms -| earlier.ms;
    }

    pub fn isZero(self: Ticks) bool {
        return self.ms == 0;
    }
};

/// Monotonic microseconds, for timing work too short for Ticks; 0 if the counter can't be read.
pub fn microsecondsNow() u64 {
    return impl.microsecondsNow();
}

/// UTC; 0 if the clock can't be read, which no caller's date ever is.
pub fn unixSecondsNow() i64 {
    return impl.unixSecondsNow();
}

/// Null only on Linux and macOS, when the clock or the time zone can't be read.
pub fn localNow() ?LocalTime {
    return impl.localNow();
}
