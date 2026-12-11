//! Moving clients to their saved window positions, then correcting them if EVE moves its window while it loads.
const std = @import("std");
const win32 = @import("../platform/win32.zig");
const clock = @import("../platform/clock.zig");
const config_mod = @import("../config.zig");
const actions = @import("actions.zig");
const log = @import("../log.zig");

const slog = log.Scoped("auto_move");

const PendingAutoMove = struct {
    hwnd: win32.HWND,
    target: config_mod.Position,
    last_move: clock.Ticks,
    remaining_check_count: u8,
    last_seen_position: ?win32.POINT = null,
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

    /// Callers gate on their own setting; only the per-character exclusion is checked here.
    pub fn moveToSavedPosition(self: *Verifier, config: *const config_mod.Config, hwnd: win32.HWND, character_name: []const u8) void {
        if (config.isExcludedFromAutoMove(character_name)) return;
        const position = config.getCharacterWindowPosition(character_name) orelse return;
        actions.moveClientToPosition(config, hwnd, position);
        self.queue(config, hwnd, position);
        slog.info("Moved {s} client window to saved position: ({}, {})", .{ character_name, position.x, position.y });
    }

    pub fn queue(self: *Verifier, config: *const config_mod.Config, hwnd: win32.HWND, position: config_mod.Position) void {
        if (config.auto_move_position.verify_count == 0) return;
        const entry: PendingAutoMove = .{
            .hwnd = hwnd,
            .target = actions.clampOntoScreen(position),
            .last_move = clock.Ticks.now(),
            .remaining_check_count = config.auto_move_position.verify_count,
        };
        for (self.pending.items) |*existing| {
            if (existing.hwnd == hwnd) {
                existing.* = entry;
                return;
            }
        }
        self.pending.append(self.allocator, entry) catch |err| {
            slog.warn("Failed to queue auto-move verification: {}", .{err});
        };
    }

    /// Corrects a window once it stops moving between two polls; correcting mid-move would re-grab focus each time and make clients jump.
    pub fn verify(self: *Verifier, config: *const config_mod.Config) void {
        const now = clock.Ticks.now();
        var i: usize = 0;
        while (i < self.pending.items.len) {
            const entry = &self.pending.items[i];
            if (!win32.isWindow(entry.hwnd)) {
                _ = self.pending.swapRemove(i);
                continue;
            }
            if (now.elapsedSince(entry.last_move) < config.auto_move_position.verify_interval_ms) {
                i += 1;
                continue;
            }
            entry.last_move = now;

            if (win32.isWindowIconic(entry.hwnd) or win32.isWindowZoomed(entry.hwnd)) {
                _ = self.pending.swapRemove(i);
                continue;
            }

            var rect: win32.RECT = undefined;
            if (!win32.toBool(win32.GetWindowRect(entry.hwnd, &rect))) {
                slog.warn("Failed to read the position of window {*} to verify its auto-move", .{entry.hwnd});
                _ = self.pending.swapRemove(i);
                continue;
            }

            if (rect.left == entry.target.x and rect.top == entry.target.y) {
                _ = self.pending.swapRemove(i);
                continue;
            }

            entry.remaining_check_count -= 1;
            const has_settled = if (entry.last_seen_position) |seen| seen.x == rect.left and seen.y == rect.top else false;
            if (has_settled or entry.remaining_check_count == 0) {
                slog.info("Client drifted to ({}, {}) after auto-move, re-applying ({}, {})", .{ rect.left, rect.top, entry.target.x, entry.target.y });
                actions.moveClientToPosition(config, entry.hwnd, entry.target);
                _ = self.pending.swapRemove(i);
                continue;
            }

            entry.last_seen_position = .{ .x = rect.left, .y = rect.top };
            i += 1;
        }
    }
};
