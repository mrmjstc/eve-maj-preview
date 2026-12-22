//! Marking EVE clients fullscreen for Explorer, so the taskbar goes behind an active one that doesn't cover its monitor.
const std = @import("std");
const taskbar_list = @import("../platform/taskbar_list.zig");
const roster = @import("roster.zig");
const log = @import("../log.zig");

const Client = roster.Client;
const slog = log.Scoped("taskbar");

/// Which of the roster's clients markClients reaches.
const Scope = enum {
    all,
    /// Only those the last sync added.
    joined,
};

/// What a sync marks.
const Marking = struct {
    scope: Scope,
    is_fullscreen: bool,
};

/// What every client was last marked for, so a sync marks only what changed.
pub const Marks = struct {
    /// Null until the first sync and after Explorer restarts, which forgets the marks.
    is_hiding: ?bool = null,

    /// After the roster's sync: marks every client when the setting changed or Explorer restarted, else only those that joined.
    pub fn sync(self: *Marks, clients: []const Client, should_hide: bool) void {
        if (self.markingFor(should_hide)) |marking| markClients(clients, marking.scope, marking.is_fullscreen);
        self.is_hiding = should_hide;
    }

    /// After Explorer restarts, which forgets every mark.
    pub fn forget(self: *Marks) void {
        self.is_hiding = null;
    }

    /// At exit, since Explorer would otherwise keep hiding the taskbar behind clients after the app has gone.
    pub fn clear(self: *const Marks, clients: []const Client) void {
        if (self.is_hiding == true) markClients(clients, .all, false);
    }

    fn markingFor(self: *const Marks, should_hide: bool) ?Marking {
        if (self.is_hiding == should_hide) return if (should_hide) .{ .scope = .joined, .is_fullscreen = true } else null;
        // With nothing marked yet, unmarking would have nothing to undo.
        if (self.is_hiding == null and !should_hide) return null;
        return .{ .scope = .all, .is_fullscreen = should_hide };
    }
};

/// Marks or unmarks the EVE clients in `clients` that `scope` covers; reaches the taskbar only if there's one.
fn markClients(clients: []const Client, scope: Scope, is_fullscreen: bool) void {
    if (!taskbar_list.IS_SUPPORTED) return;
    var list: ?taskbar_list.TaskbarList = null;
    defer if (list) |*opened| opened.deinit();
    for (clients) |client| {
        if (!client.is_eve_client) continue;
        switch (scope) {
            .all => {},
            .joined => if (client.last_sync != .joined) continue,
        }
        if (list == null) {
            list = taskbar_list.TaskbarList.init() catch |err| {
                slog.err("Failed to reach the taskbar to mark clients fullscreen: {}", .{err});
                return;
            };
        }
        list.?.markFullscreen(client.window, is_fullscreen) catch |err| {
            slog.err("Failed to mark '{s}' fullscreen for the taskbar: {}", .{ client.character_name, err });
        };
    }
}

const testing = std.testing;

test "with the setting unchanged, only clients that joined are marked" {
    try testing.expectEqual(Marking{ .scope = .joined, .is_fullscreen = true }, (Marks{ .is_hiding = true }).markingFor(true));
    try testing.expectEqual(null, (Marks{ .is_hiding = false }).markingFor(false));
}

test "turning the setting off before anything was marked does nothing" {
    try testing.expectEqual(null, (Marks{ .is_hiding = null }).markingFor(false));
}

test "turning the setting off after marking unmarks every client" {
    try testing.expectEqual(Marking{ .scope = .all, .is_fullscreen = false }, (Marks{ .is_hiding = true }).markingFor(false));
}

test "turning the setting on, or Explorer restarting, marks every client" {
    try testing.expectEqual(Marking{ .scope = .all, .is_fullscreen = true }, (Marks{ .is_hiding = false }).markingFor(true));
    try testing.expectEqual(Marking{ .scope = .all, .is_fullscreen = true }, (Marks{ .is_hiding = null }).markingFor(true));
}
