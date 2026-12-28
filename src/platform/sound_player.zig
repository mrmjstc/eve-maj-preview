//! Playing one alert sound file to its end: Media Foundation and winmm on Windows, PulseAudio's paplay on Linux, AVAudioPlayer on macOS.
const std = @import("std");
const builtin = @import("builtin");

const impl = switch (builtin.target.os.tag) {
    .windows => @import("windows/sound_player.zig"),
    .linux => @import("linux/sound_player.zig"),
    .macos => @import("macos/sound_player.zig"),
    else => @compileError("Unsupported OS"),
};

/// `init` and `deinit` on the thread that plays.
pub const SoundPlayer = struct {
    impl: impl.SoundPlayer,

    pub fn init() !SoundPlayer {
        return .{ .impl = try .init() };
    }

    pub fn deinit(self: *SoundPlayer) void {
        self.impl.deinit();
    }

    /// Blocks until the sound ends, or cuts it off with error.Canceled once another thread sets `should_stop`.
    pub fn play(self: *const SoundPlayer, io: std.Io, allocator: std.mem.Allocator, path: []const u8, volume_percent: u8, should_stop: *const std.atomic.Value(bool)) !void {
        return self.impl.play(io, allocator, path, volume_percent, should_stop);
    }
};
