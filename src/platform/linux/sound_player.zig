//! Linux's alert sounds: PulseAudio's paplay, which PipeWire also provides, decodes WAV or MP3 and plays it to its end.
const std = @import("std");
const child_process = @import("child_process.zig");

/// paplay's full volume, a linear scale.
const FULL_VOLUME = 65536;
/// Far past any alert sound, so only a stuck paplay reaches it.
const MAX_PLAY_MS = 60_000;

/// Holds nothing: each sound runs paplay of its own.
pub const SoundPlayer = struct {
    pub fn init() !SoundPlayer {
        return .{};
    }

    pub fn deinit(self: *SoundPlayer) void {
        _ = self;
    }

    /// Blocks until paplay exits, which it does once the sound ends or the sound server refuses it, or is killed by `should_stop` or MAX_PLAY_MS.
    pub fn play(self: *const SoundPlayer, io: std.Io, allocator: std.mem.Allocator, path: []const u8, volume_percent: u8, should_stop: *const std.atomic.Value(bool)) !void {
        _ = self;
        _ = allocator;
        var volume_buffer: [32]u8 = undefined;
        const volume = std.mem.print(&volume_buffer, "--volume={d}", .{paplayVolume(volume_percent)}) catch unreachable;
        try child_process.runWithin(io, &.{ "paplay", volume, path }, .{ .timeout_ms = MAX_PLAY_MS, .should_stop = should_stop });
    }
};

fn paplayVolume(volume_percent: u8) u32 {
    return @as(u32, @min(volume_percent, 100)) * FULL_VOLUME / 100;
}

const testing = std.testing;

test "paplay's volume scales a percentage linearly, capped at full" {
    try testing.expectEqual(32768, paplayVolume(50));
    try testing.expectEqual(FULL_VOLUME, paplayVolume(150));
}
