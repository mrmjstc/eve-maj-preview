//! Linux's spoken alerts: speech-dispatcher's spd-say, which speaks through whichever synthesizer the desktop set up.
const std = @import("std");
const child_process = @import("child_process.zig");
const log = @import("../../log.zig");

const slog = log.Scoped("speech");

/// SAPI's rate runs -10 to 10, speech-dispatcher's -100 to 100.
const RATE_SCALE = 10;
/// A phrase's time limit before SPEAK_MS_PER_CHARACTER is added for each character.
const BASE_SPEAK_MS = 5000;
/// Far more per character than any voice takes.
const SPEAK_MS_PER_CHARACTER = 150;

pub const Voice = struct {
    /// speech-dispatcher's -100 to 100.
    volume: i32 = 100,
    /// speech-dispatcher's -100 to 100.
    rate: i32 = 0,

    pub fn init() !Voice {
        return .{};
    }

    pub fn deinit(self: *Voice) void {
        _ = self;
    }

    pub fn setVolume(self: *Voice, volume_percent: u8) void {
        self.volume = dispatcherVolume(volume_percent);
    }

    pub fn setRate(self: *Voice, rate: i8) void {
        self.rate = std.math.clamp(@as(i32, rate), -10, 10) * RATE_SCALE;
    }

    /// Blocks until spoken, as spd-say waits with -w, or until the phrase's time limit kills it.
    pub fn speak(self: *const Voice, io: std.Io, allocator: std.mem.Allocator, text: []const u8) void {
        _ = allocator;
        var rate_buffer: [16]u8 = undefined;
        var volume_buffer: [16]u8 = undefined;
        // Both fit, as each is a small whole number.
        const rate = std.mem.print(&rate_buffer, "{d}", .{self.rate}) catch unreachable;
        const volume = std.mem.print(&volume_buffer, "{d}", .{self.volume}) catch unreachable;
        const timeout_ms = BASE_SPEAK_MS + SPEAK_MS_PER_CHARACTER * @as(u64, text.len);
        // After "--", so text opening with a dash isn't read as an option.
        child_process.runWithin(io, &.{ "spd-say", "-w", "-r", rate, "-i", volume, "--", text }, .{ .timeout_ms = timeout_ms }) catch |err| {
            slog.warn("Failed to speak an alert through spd-say: {}", .{err});
        };
    }
};

fn dispatcherVolume(volume_percent: u8) i32 {
    return @as(i32, @min(volume_percent, 100)) * 2 - 100;
}

const testing = std.testing;

test "a volume percentage maps onto speech-dispatcher's -100 to 100" {
    try testing.expectEqual(-100, dispatcherVolume(0));
    try testing.expectEqual(0, dispatcherVolume(50));
    try testing.expectEqual(100, dispatcherVolume(255));
}

test "SAPI's rate scales onto speech-dispatcher's" {
    var voice: Voice = .{};
    voice.setRate(-3);
    try testing.expectEqual(-30, voice.rate);
    voice.setRate(127);
    try testing.expectEqual(100, voice.rate);
}
