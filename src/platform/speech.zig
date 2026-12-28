//! Speaking one alert aloud: SAPI on Windows, speech-dispatcher's spd-say on Linux, AVSpeechSynthesizer on macOS.
const std = @import("std");
const builtin = @import("builtin");

const impl = switch (builtin.target.os.tag) {
    .windows => @import("windows/speech.zig"),
    .linux => @import("linux/speech.zig"),
    .macos => @import("macos/speech.zig"),
    else => @compileError("Unsupported OS"),
};

/// Every method runs on the thread that speaks.
pub const Voice = struct {
    impl: impl.Voice,

    pub fn init() !Voice {
        return .{ .impl = try .init() };
    }

    pub fn deinit(self: *Voice) void {
        self.impl.deinit();
    }

    /// Applies to phrases spoken after this call.
    pub fn setVolume(self: *Voice, volume_percent: u8) void {
        self.impl.setVolume(volume_percent);
    }

    /// From -10 to 10; applies to phrases spoken after this call.
    pub fn setRate(self: *Voice, rate: i8) void {
        self.impl.setRate(rate);
    }

    /// Blocks until spoken; logs its own failures.
    pub fn speak(self: *const Voice, io: std.Io, allocator: std.mem.Allocator, text: []const u8) void {
        self.impl.speak(io, allocator, text);
    }
};
