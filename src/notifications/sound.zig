//! Alert sounds: a worker thread that plays queued alerts one after another, each in full, through platform/sound_player.zig.
const std = @import("std");
const clock = @import("../platform/clock.zig");
const sound_player_mod = @import("../platform/sound_player.zig");
const worker = @import("worker.zig");
const log = @import("../log.zig");

const SoundPlayer = sound_player_mod.SoundPlayer;
const slog = log.Scoped("sound");

/// Sounds waiting behind the one playing; past it the oldest is dropped.
const MAX_WAITING_ALERTS = 3;
/// The same file queued again this soon is skipped, as one event, such as a fleet warp, reaches every client at once.
const REPEAT_WINDOW_MS = 2000;

/// Queued, so overlapping alerts play in full instead of cutting each other off.
const Command = struct {
    /// Owned; freed by deinit.
    path: []const u8,
    volume_percent: u8,
    is_minor: bool,

    pub fn deinit(self: *Command, allocator: std.mem.Allocator) void {
        allocator.free(self.path);
    }

    pub fn isAlert(_: Command) bool {
        return true;
    }

    pub fn isMinorAlert(self: Command) bool {
        return self.is_minor;
    }
};

/// The worker's engine: the platform's player, kept for as long as the worker runs.
const Player = struct {
    sound_player: SoundPlayer,

    pub fn init() !Player {
        return .{ .sound_player = try .init() };
    }

    pub fn run(self: *Player, command: Command, allocator: std.mem.Allocator) void {
        self.sound_player.play(g_worker.io, allocator, command.path, command.volume_percent, &g_worker.should_exit) catch |err| switch (err) {
            error.Canceled => slog.debug("Cut off sound alert '{s}', as the app is quitting", .{command.path}),
            else => slog.warn("Failed to play sound alert '{s}': {}", .{ command.path, err }),
        };
    }

    pub fn deinit(self: *Player) void {
        self.sound_player.deinit();
    }
};

/// The file last queued and when; main thread only, as playAlert is.
const RepeatGate = struct {
    last_path_hash: u64 = 0,
    last_queued_ms: ?u64 = null,

    /// Whether `path` may be queued at `now_ms`, which then counts as its last time.
    fn admits(self: *RepeatGate, path: []const u8, now_ms: u64) bool {
        const path_hash = std.hash.Wyhash.hash(0, path);
        if (self.last_queued_ms) |last_ms| {
            if (path_hash == self.last_path_hash and now_ms -| last_ms < REPEAT_WINDOW_MS) return false;
        }
        self.last_path_hash = path_hash;
        self.last_queued_ms = now_ms;
        return true;
    }
};

/// Shared with the worker thread; each of Worker's fields says which thread may touch it.
var g_worker: worker.Worker(Command, Player, "sound", "sound alerts") = .{};
var g_repeat_gate: RepeatGate = .{};

/// Must be called once before any sound function is used; `allocator` must be thread-safe.
pub fn setup(io: std.Io, allocator: std.mem.Allocator) void {
    g_worker.io = io;
    g_worker.allocator = allocator;
}

/// Returns at once; alerts play in order, each in full, unless MAX_WAITING_ALERTS or REPEAT_WINDOW_MS drops them, `is_minor` ones first.
pub fn playAlert(path: []const u8, volume_percent: u8, is_minor: bool) void {
    if (!g_repeat_gate.admits(path, clock.Ticks.now().ms)) {
        slog.debug("Skipped sound alert '{s}', queued moments ago", .{path});
        return;
    }
    if (!g_worker.start()) return;
    const copy = g_worker.allocator.dupe(u8, path) catch |err| {
        slog.warn("Failed to queue sound alert '{s}': {}", .{ path, err });
        return;
    };
    g_worker.pushAlert(.{ .path = copy, .volume_percent = volume_percent, .is_minor = is_minor }, MAX_WAITING_ALERTS);
}

pub fn isRunning() bool {
    return g_worker.isRunning();
}

/// Lets the player go while nothing plays; the next alert starts it again.
pub fn stopIfIdle() void {
    g_worker.stopIfIdle();
}

/// Call once during app shutdown; cuts off a sound still playing.
pub fn shutdown() void {
    g_worker.shutdown();
}

const testing = std.testing;

test "the same file queued again within the window is skipped, and plays again after it" {
    var gate: RepeatGate = .{};
    try testing.expect(gate.admits("warp.wav", 1000));
    try testing.expect(!gate.admits("warp.wav", 1000 + REPEAT_WINDOW_MS - 1));
    try testing.expect(gate.admits("warp.wav", 1000 + REPEAT_WINDOW_MS));
}

test "another file isn't held back by the one before it" {
    var gate: RepeatGate = .{};
    try testing.expect(gate.admits("warp.wav", 1000));
    try testing.expect(gate.admits("invite.wav", 1001));
    try testing.expect(gate.admits("warp.wav", 1002));
}
