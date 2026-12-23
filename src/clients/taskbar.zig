//! How the Windows taskbar treats EVE clients: going behind an active one that doesn't cover its monitor, and not peeking at one from its preview.
const std = @import("std");
const taskbar_list = @import("../platform/taskbar_list.zig");
const config_mod = @import("../config.zig");
const roster = @import("roster.zig");
const log = @import("../log.zig");

const Client = roster.Client;
const Config = config_mod.Config;
const slog = log.Scoped("taskbar");

/// Which of the roster's clients a marking reaches.
const Scope = enum {
    all,
    /// Only those the last sync added.
    joined,

    fn covers(self: Scope, client: *const Client) bool {
        if (!client.is_eve_client) return false;
        return switch (self) {
            .all => true,
            .joined => client.last_sync == .joined,
        };
    }
};

/// What a sync marks.
const Marking = struct {
    scope: Scope,
    is_marked: bool,
};

/// Whether every client carries one mark, so a sync marks only what changed.
const Mark = struct {
    /// Null until the first sync and after Explorer restarts.
    is_set: ?bool = null,

    fn update(self: *Mark, should_set: bool) ?Marking {
        defer self.is_set = should_set;
        if (self.is_set == should_set) return if (should_set) .{ .scope = .joined, .is_marked = true } else null;
        // With nothing marked yet, unmarking would have nothing to undo.
        if (self.is_set == null and !should_set) return null;
        return .{ .scope = .all, .is_marked = should_set };
    }
};

/// The marks every client should carry.
const Wanted = struct { is_fullscreen: bool, is_peek_blocked: bool };

pub const Marks = struct {
    fullscreen: Mark = .{},
    peek_blocked: Mark = .{},

    /// After the roster's sync: marks every client when a setting changed or Explorer restarted, else only those that joined.
    pub fn sync(self: *Marks, config: *const Config, clients: []const Client) void {
        self.apply(clients, .{ .is_fullscreen = config.interaction.hide_taskbar_over_clients, .is_peek_blocked = config.interaction.block_taskbar_peek });
    }

    /// After Explorer restarts, which forgets the fullscreen marks.
    pub fn forget(self: *Marks) void {
        self.* = .{};
    }

    /// At exit, since the marks would otherwise outlast the app.
    pub fn clear(self: *Marks, clients: []const Client) void {
        self.apply(clients, .{ .is_fullscreen = false, .is_peek_blocked = false });
    }

    fn apply(self: *Marks, clients: []const Client, wanted: Wanted) void {
        if (!taskbar_list.IS_SUPPORTED) return;
        if (self.fullscreen.update(wanted.is_fullscreen)) |marking| markFullscreen(clients, marking);
        if (self.peek_blocked.update(wanted.is_peek_blocked)) |marking| markPeekBlocked(clients, marking);
    }
};

/// Reaches the taskbar only if `marking` covers a client.
fn markFullscreen(clients: []const Client, marking: Marking) void {
    var list: ?taskbar_list.TaskbarList = null;
    defer if (list) |*opened| opened.deinit();
    for (clients) |*client| {
        if (!marking.scope.covers(client)) continue;
        if (list == null) {
            list = taskbar_list.TaskbarList.init() catch |err| {
                slog.err("Failed to reach the taskbar to mark clients fullscreen: {}", .{err});
                return;
            };
        }
        list.?.markFullscreen(client.window, marking.is_marked) catch |err| {
            slog.err("Failed to mark '{s}' fullscreen for the taskbar: {}", .{ client.character_name, err });
        };
    }
}

fn markPeekBlocked(clients: []const Client, marking: Marking) void {
    for (clients) |*client| {
        if (!marking.scope.covers(client)) continue;
        taskbar_list.setPeekBlocked(client.window, marking.is_marked) catch |err| {
            slog.err("Failed to change whether the taskbar peeks at '{s}': {}", .{ client.character_name, err });
        };
    }
}

const testing = std.testing;

test "with the setting unchanged, only clients that joined are marked" {
    var set: Mark = .{ .is_set = true };
    try testing.expectEqual(Marking{ .scope = .joined, .is_marked = true }, set.update(true));
    var unset: Mark = .{ .is_set = false };
    try testing.expectEqual(null, unset.update(false));
}

test "turning the setting off before anything was marked does nothing" {
    var mark: Mark = .{};
    try testing.expectEqual(null, mark.update(false));
}

test "turning the setting off after marking unmarks every client" {
    var mark: Mark = .{ .is_set = true };
    try testing.expectEqual(Marking{ .scope = .all, .is_marked = false }, mark.update(false));
    try testing.expectEqual(null, mark.update(false));
}

test "turning the setting on, or Explorer restarting, marks every client" {
    var unset: Mark = .{ .is_set = false };
    try testing.expectEqual(Marking{ .scope = .all, .is_marked = true }, unset.update(true));
    var forgotten: Mark = .{};
    try testing.expectEqual(Marking{ .scope = .all, .is_marked = true }, forgotten.update(true));
}
