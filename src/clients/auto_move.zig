//! Moving clients to their saved window positions, then correcting them if EVE moves its window while it loads.
const std = @import("std");
const clock = @import("../platform/clock.zig");
const window_id = @import("../platform/window_id.zig");
const geometry = @import("../util/geometry.zig");
const config_mod = @import("../config.zig");
const actions = @import("actions.zig");
const roster = @import("roster.zig");
const scout = @import("scout.zig");
const log = @import("../log.zig");

const WindowId = window_id.WindowId;
const slog = log.Scoped("auto_move");

/// When every client moves to its saved position at once, each with its own setting.
pub const Occasion = enum { startup, profile_switch };

const PendingAutoMove = struct {
    window: WindowId,
    target: config_mod.Position,
    last_move: clock.Ticks,
    remaining_check_count: u8,
    last_seen_position: ?geometry.Point = null,
};

pub const Verifier = struct {
    allocator: std.mem.Allocator,
    pending: std.ArrayList(PendingAutoMove) = .empty,

    pub fn init(allocator: std.mem.Allocator) Verifier {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *Verifier) void {
        self.pending.deinit(self.allocator);
    }

    /// A moved client is still being watched for EVE moving it back.
    pub fn isVerifying(self: *const Verifier) bool {
        return self.pending.items.len > 0;
    }

    /// After the roster's sync: clients that joined or logged in go to their saved positions, then moved ones are checked.
    pub fn followSync(self: *Verifier, config: *const config_mod.Config, clients: []const roster.Client) void {
        if (config.auto_move_position.enabled and config.allowsAutoMove()) {
            for (clients) |*client| {
                if (!client.is_eve_client) continue;
                switch (client.last_sync) {
                    .none => {},
                    .joined, .logged_in => self.moveToSavedPosition(config, client.window, client.character_name),
                }
            }
        }
        self.verify(config);
    }

    /// Every EVE client, if the setting for `occasion` asks.
    pub fn moveAllFor(self: *Verifier, occasion: Occasion, config: *const config_mod.Config, global: *const config_mod.Global, eve_windows: []const scout.EveWindow) void {
        const is_wanted = switch (occasion) {
            .startup => config.auto_move_position.move_on_startup,
            .profile_switch => global.move_on_profile_switch,
        };
        if (!is_wanted or !config.allowsAutoMove()) return;
        for (eve_windows) |eve_window| {
            if (eve_window.is_eve_client) self.moveToSavedPosition(config, eve_window.window, eve_window.character_name);
        }
    }

    /// Callers gate on their own setting; only the per-character exclusion is checked here.
    fn moveToSavedPosition(self: *Verifier, config: *const config_mod.Config, window: WindowId, character_name: []const u8) void {
        if (config.isExcludedFromAutoMove(character_name)) return;
        const position = config.characterWindowPosition(character_name) orelse return;
        actions.moveClientToPosition(config, window, position);
        self.queue(config, window, position);
        slog.info("Moved {s} client window to saved position: ({}, {})", .{ character_name, position.x, position.y });
    }

    fn queue(self: *Verifier, config: *const config_mod.Config, window: WindowId, position: config_mod.Position) void {
        if (config.auto_move_position.verify_count == 0) return;
        const entry: PendingAutoMove = .{
            .window = window,
            .target = actions.clampOntoScreen(position),
            .last_move = clock.Ticks.now(),
            .remaining_check_count = config.auto_move_position.verify_count,
        };
        for (self.pending.items) |*existing| {
            if (existing.window == window) {
                existing.* = entry;
                return;
            }
        }
        self.pending.append(self.allocator, entry) catch |err| {
            slog.warn("Failed to queue auto-move verification: {}", .{err});
        };
    }

    /// Corrects a window once it stops moving between two polls; correcting mid-move would re-grab focus each time and make clients jump.
    fn verify(self: *Verifier, config: *const config_mod.Config) void {
        const now = clock.Ticks.now();
        var i: usize = 0;
        while (i < self.pending.items.len) {
            const entry = &self.pending.items[i];
            if (!entry.window.exists()) {
                _ = self.pending.swapRemove(i);
                continue;
            }
            if (now.elapsedSince(entry.last_move) < config.auto_move_position.verify_interval_ms) {
                i += 1;
                continue;
            }
            entry.last_move = now;

            if (entry.window.isMinimized() or entry.window.isMaximized()) {
                _ = self.pending.swapRemove(i);
                continue;
            }

            const rect = entry.window.frameRect() orelse {
                slog.warn("Failed to read the position of window {x} to verify its auto-move", .{entry.window.toInt()});
                _ = self.pending.swapRemove(i);
                continue;
            };

            if (rect.left == entry.target.x and rect.top == entry.target.y) {
                _ = self.pending.swapRemove(i);
                continue;
            }

            entry.remaining_check_count -= 1;
            const has_settled = if (entry.last_seen_position) |seen| seen.x == rect.left and seen.y == rect.top else false;
            if (has_settled or entry.remaining_check_count == 0) {
                slog.info("Client drifted to ({}, {}) after auto-move, re-applying ({}, {})", .{ rect.left, rect.top, entry.target.x, entry.target.y });
                actions.moveClientToPosition(config, entry.window, entry.target);
                _ = self.pending.swapRemove(i);
                continue;
            }

            entry.last_seen_position = rect.topLeft();
            i += 1;
        }
    }
};
