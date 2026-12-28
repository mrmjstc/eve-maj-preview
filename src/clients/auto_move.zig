//! Moving clients to their saved window positions, then correcting them if EVE moves or resizes its window while it loads.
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
pub const Occasion = enum { startup, profile_switch, setup_change };

const PendingAutoMove = struct {
    window: WindowId,
    /// Its position already clamped onto a screen.
    target: config_mod.SavedWindow,
    last_move: clock.Ticks,
    remaining_check_count: u8,
    last_seen: ?geometry.Rect = null,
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
            .setup_change => config.auto_move_position.enabled,
        };
        if (!is_wanted or !config.allowsAutoMove()) return;
        for (eve_windows) |eve_window| {
            if (eve_window.is_eve_client) self.moveToSavedPosition(config, eve_window.window, eve_window.character_name);
        }
    }

    /// Callers gate on their own setting; only the per-character exclusion is checked here.
    fn moveToSavedPosition(self: *Verifier, config: *const config_mod.Config, window: WindowId, character_name: []const u8) void {
        if (config.isExcludedFromAutoMove(character_name)) return;
        const saved = config.savedWindow(character_name) orelse return;
        actions.moveClientToPosition(config, window, saved);
        self.queue(config, window, saved);
        slog.info("Moved {s} client window to saved position: ({}, {})", .{ character_name, saved.position.x, saved.position.y });
    }

    fn queue(self: *Verifier, config: *const config_mod.Config, window: WindowId, saved: config_mod.SavedWindow) void {
        if (config.auto_move_position.verify_count == 0) return;
        const entry: PendingAutoMove = .{
            .window = window,
            .target = .{ .position = actions.clampOntoScreen(saved.position), .size = saved.size },
            .last_move = .now(),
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

    /// Corrects a window once it sits still between two polls, or on its last check; doing so mid-move would re-grab focus and make clients jump.
    fn verify(self: *Verifier, config: *const config_mod.Config) void {
        const now: clock.Ticks = .now();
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

            if (isAt(rect, entry.target)) {
                _ = self.pending.swapRemove(i);
                continue;
            }

            entry.remaining_check_count -= 1;
            const has_settled = if (entry.last_seen) |seen| std.meta.eql(seen, rect) else false;
            if (has_settled or entry.remaining_check_count == 0) {
                slog.info("Client drifted to ({}, {}) at {}x{} after auto-move, re-applying ({}, {})", .{ rect.left, rect.top, rect.width(), rect.height(), entry.target.position.x, entry.target.position.y });
                actions.moveClientToPosition(config, entry.window, entry.target);
                _ = self.pending.swapRemove(i);
                continue;
            }

            entry.last_seen = rect;
            i += 1;
        }
    }
};

/// The frame sits at the target's position, and has its size when the target gives one.
fn isAt(rect: geometry.Rect, target: config_mod.SavedWindow) bool {
    if (!std.meta.eql(rect.topLeft(), target.position)) return false;
    const size = target.size orelse return true;
    return std.meta.eql(rect.size(), size);
}
