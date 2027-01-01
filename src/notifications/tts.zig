//! Spoken alerts: a worker thread that speaks queued alerts one after another through platform/speech.zig, with the voice settings the profile asks for.
const std = @import("std");
const speech_mod = @import("../platform/speech.zig");
const worker = @import("worker.zig");
const log = @import("../log.zig");

const Voice = speech_mod.Voice;
const slog = log.Scoped("tts");

/// The worker's engine: the platform's voice, kept for as long as the worker runs; worker thread only.
const Engine = struct {
    voice: Voice,

    pub fn init() !Engine {
        return .{ .voice = try .init() };
    }

    pub fn run(self: *Engine, command: Command, allocator: std.mem.Allocator) void {
        switch (command) {
            .speak => |speech| self.voice.speak(g_worker.io, allocator, speech.text),
            .set_volume_percent => |volume_percent| self.voice.setVolume(volume_percent),
            .set_rate => |rate| self.voice.setRate(rate),
        }
    }

    pub fn deinit(self: *Engine) void {
        self.voice.deinit();
    }
};

const Speech = struct {
    /// Owned; freed by Command.deinit.
    text: []const u8,
    is_minor: bool,
};

const Command = union(enum) {
    speak: Speech,
    set_volume_percent: u8,
    set_rate: i8,

    pub fn deinit(self: *Command, allocator: std.mem.Allocator) void {
        if (self.* == .speak) allocator.free(self.speak.text);
    }

    /// Voice settings are never dropped, or later alerts would speak with stale ones.
    pub fn isAlert(self: Command) bool {
        return switch (self) {
            .speak => true,
            .set_volume_percent, .set_rate => false,
        };
    }

    pub fn isMinorAlert(self: Command) bool {
        return self == .speak and self.speak.is_minor;
    }
};

/// Shared with the worker thread; each of Worker's fields says which thread may touch it.
var g_worker: worker.Worker(Command, Engine, "tts", "text-to-speech") = .{};

/// Must be called once before any TTS function is used; `allocator` must be thread-safe.
pub fn setup(io: std.Io, allocator: std.mem.Allocator) void {
    g_worker.io = io;
    g_worker.allocator = allocator;
}

/// Safe before TTS has started; does nothing if it can't start.
pub fn setVoiceSettings(volume_percent: u8, rate: i8) void {
    if (!g_worker.start()) return;
    g_worker.push(.{ .set_volume_percent = volume_percent });
    g_worker.push(.{ .set_rate = rate });
}

/// Returns at once; past `max_waiting` the oldest waiting alerts are dropped, `is_minor` ones first.
pub fn speakAlert(text: []const u8, max_waiting: usize, is_minor: bool) void {
    if (!g_worker.start()) return;
    const copy = g_worker.allocator.dupe(u8, text) catch |err| {
        slog.warn("Failed to queue TTS alert: {}", .{err});
        return;
    };
    // Chat text reaches here, and SAPI and speech-dispatcher can take text that opens with a tag for markup.
    std.mem.replaceScalar(u8, copy, '<', ' ');
    g_worker.pushAlert(.{ .speak = .{ .text = copy, .is_minor = is_minor } }, max_waiting);
}

pub fn isRunning() bool {
    return g_worker.isRunning();
}

/// Lets the voice go while nothing is spoken; the next alert starts it again.
pub fn stopIfIdle() void {
    g_worker.stopIfIdle();
}

/// Call once during app shutdown.
pub fn shutdown() void {
    g_worker.shutdown();
}
