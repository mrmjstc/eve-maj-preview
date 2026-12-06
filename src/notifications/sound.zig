//! Alert sounds: a worker thread that plays queued alerts one after another, each in full, through platform/sound_player.zig.
const std = @import("std");
const sound_player_mod = @import("../platform/sound_player.zig");
const worker = @import("worker.zig");
const log = @import("../log.zig");

const SoundPlayer = sound_player_mod.SoundPlayer;
const slog = log.Scoped("sound");

/// Sounds waiting behind the one playing; past it the oldest is dropped.
const MAX_WAITING_ALERTS = 3;

/// Queued, so overlapping alerts play in full instead of cutting each other off.
const Command = struct {
    /// Owned; freed by deinit.
    path: []const u8,
    volume_percent: u8,
    is_minor: bool,

    pub fn deinit(self: Command, allocator: std.mem.Allocator) void {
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
        self.sound_player.play(g_worker.io, allocator, command.path, command.volume_percent) catch |err| {
            slog.warn("Failed to play sound alert '{s}': {}", .{ command.path, err });
        };
    }

    pub fn deinit(self: *Player) void {
        self.sound_player.deinit();
    }
};

var g_worker: worker.Worker(Command, Player, "sound", "sound alerts") = .{};

/// Must be called once before any sound function is used; `allocator` must be thread-safe.
pub fn setup(io: std.Io, allocator: std.mem.Allocator) void {
    g_worker.io = io;
    g_worker.allocator = allocator;
}

/// Returns at once; alerts play in order, each in full, and a waiting `is_minor` one is the first dropped.
pub fn playAlert(path: []const u8, volume_percent: u8, is_minor: bool) void {
    if (!g_worker.start()) return;
    const copy = g_worker.allocator.dupe(u8, path) catch |err| {
        slog.warn("Failed to queue sound alert '{s}': {}", .{ path, err });
        return;
    };
    g_worker.pushAlert(.{ .path = copy, .volume_percent = volume_percent, .is_minor = is_minor }, MAX_WAITING_ALERTS);
}

/// Lets the player go while nothing plays; the next alert starts it again.
pub fn stopIfIdle() void {
    g_worker.stopIfIdle();
}

/// Call once during app shutdown.
pub fn shutdown() void {
    g_worker.shutdown();
}
