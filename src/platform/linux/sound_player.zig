//! Linux's alert sounds: PulseAudio's paplay, which PipeWire also provides, decodes WAV or MP3 and plays it to its end.
const std = @import("std");

/// paplay's full volume, a linear scale.
const FULL_VOLUME = 65536;

/// Holds nothing: each sound runs paplay of its own.
pub const SoundPlayer = struct {
    pub fn init() !SoundPlayer {
        return .{};
    }

    pub fn deinit(self: *SoundPlayer) void {
        _ = self;
    }

    /// Blocks until paplay exits, which it does once the sound ends or the sound server refuses it.
    pub fn play(self: *const SoundPlayer, io: std.Io, allocator: std.mem.Allocator, path: []const u8, volume_percent: u8) !void {
        _ = self;
        _ = allocator;
        var volume_buffer: [32]u8 = undefined;
        const volume = std.mem.print(&volume_buffer, "--volume={d}", .{paplayVolume(volume_percent)}) catch unreachable;
        var child = try std.process.spawn(io, .{ .argv = &.{ "paplay", volume, path }, .stdin = .ignore, .stdout = .ignore, .stderr = .ignore });
        const term = try child.wait(io);
        if (!term.success()) return error.PlaybackFailed;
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
