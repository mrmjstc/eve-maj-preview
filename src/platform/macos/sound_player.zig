//! macOS's alert sounds: AVAudioPlayer, which decodes WAV or MP3 and plays it to its end.
const std = @import("std");
const log = @import("../../log.zig");

const slog = log.Scoped("sound_player");

/// Far past any alert sound, so only a stuck player reaches it.
const MAX_PLAY_SECONDS = 60.0;
/// Room for a system error's description.
const ERROR_TEXT_SIZE = 256;

extern fn services_play_sound(path: [*]const u8, path_length: usize, volume: f32, max_seconds: f64, should_stop: *const bool, error_text: [*]u8, error_capacity: usize) bool;

/// Holds nothing: each sound gets a player of its own.
pub const SoundPlayer = struct {
    pub fn init() !SoundPlayer {
        return .{};
    }

    pub fn deinit(self: *SoundPlayer) void {
        _ = self;
    }

    pub fn play(_: *const SoundPlayer, _: std.Io, _: std.mem.Allocator, path: []const u8, volume_percent: u8, should_stop: *const std.atomic.Value(bool)) !void {
        var error_text: [ERROR_TEXT_SIZE]u8 = @splat(0);
        if (services_play_sound(path.ptr, path.len, playerVolume(volume_percent), MAX_PLAY_SECONDS, &should_stop.raw, &error_text, error_text.len)) {
            return if (should_stop.load(.acquire)) error.Canceled;
        }
        slog.warn("Failed to play '{s}': {s}", .{ path, std.mem.sliceTo(&error_text, 0) });
        return error.PlaybackFailed;
    }
};

/// AVAudioPlayer's linear 0 to 1.
fn playerVolume(volume_percent: u8) f32 {
    return @as(f32, @floatFromInt(@min(volume_percent, 100))) / 100.0;
}

const testing = std.testing;

test "the player's volume scales a percentage linearly, capped at full" {
    try testing.expectEqual(0.5, playerVolume(50));
    try testing.expectEqual(1.0, playerVolume(150));
}
