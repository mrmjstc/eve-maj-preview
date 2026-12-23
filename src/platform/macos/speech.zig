//! macOS's spoken alerts: AVSpeechSynthesizer, in the system's default voice.
const std = @import("std");
const log = @import("../../log.zig");

const slog = log.Scoped("speech");

/// AVSpeechUtterance's rate for normal speech, on its 0 to 1 scale.
const NORMAL_RATE = 0.5;
/// Per step of SAPI's -10 to 0, so -10 is half the normal rate.
const SLOWER_STEP = 0.025;
/// Per step of SAPI's 0 to 10; smaller, as AVSpeech speeds up sharply above normal.
const FASTER_STEP = 0.015;
/// A phrase's time limit before SPEAK_MS_PER_CHARACTER is added for each character.
const BASE_SPEAK_MS = 5000;
/// Far more per character than any voice takes.
const SPEAK_MS_PER_CHARACTER = 150;

extern fn services_voice_create() ?*anyopaque;
extern fn services_voice_destroy(voice: *anyopaque) void;
extern fn services_silence() void;
extern fn services_voice_speak(voice: *anyopaque, text: [*]const u8, text_length: usize, volume: f32, rate: f32, timeout_ms: u64) bool;

pub const Voice = struct {
    handle: *anyopaque,
    /// 0 to 1.
    volume: f32 = 1,
    /// AVSpeechUtterance's.
    rate: f32 = NORMAL_RATE,

    pub fn init() !Voice {
        return .{ .handle = services_voice_create() orelse return error.CreateVoiceFailed };
    }

    pub fn deinit(self: *Voice) void {
        services_voice_destroy(self.handle);
    }

    pub fn setVolume(self: *Voice, volume_percent: u8) void {
        self.volume = utteranceVolume(volume_percent);
    }

    pub fn setRate(self: *Voice, rate: i8) void {
        self.rate = utteranceRate(rate);
    }

    /// Never on the main thread, which the synthesizer reports back through.
    pub fn speak(self: *const Voice, _: std.Io, _: std.mem.Allocator, text: []const u8) void {
        const timeout_ms = BASE_SPEAK_MS + SPEAK_MS_PER_CHARACTER * @as(u64, text.len);
        if (!services_voice_speak(self.handle, text.ptr, text.len, self.volume, self.rate, timeout_ms)) {
            slog.warn("Failed to speak an alert within {d} ms", .{timeout_ms});
        }
    }
};

/// Ends every alert being spoken or played, and any later one at once; for when the app quits.
pub fn silence() void {
    services_silence();
}

fn utteranceVolume(volume_percent: u8) f32 {
    return @as(f32, @floatFromInt(@min(volume_percent, 100))) / 100.0;
}

fn utteranceRate(rate: i8) f32 {
    const steps: f32 = @floatFromInt(std.math.clamp(rate, -10, 10));
    return NORMAL_RATE + steps * @as(f32, if (steps < 0) SLOWER_STEP else FASTER_STEP);
}

const testing = std.testing;

test "a volume percentage maps onto an utterance's 0 to 1" {
    try testing.expectEqual(0.0, utteranceVolume(0));
    try testing.expectEqual(1.0, utteranceVolume(255));
}

test "SAPI's rate maps around an utterance's normal one, clamped at its ends" {
    try testing.expectApproxEqAbs(0.5, utteranceRate(0), 0.0001);
    try testing.expectApproxEqAbs(0.25, utteranceRate(-10), 0.0001);
    try testing.expectApproxEqAbs(0.65, utteranceRate(127), 0.0001);
}
