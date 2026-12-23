//! macOS's folder watch: a kqueue on the folder itself, read as it's checked, so a change made during a rescan is still there for the next check.
const std = @import("std");
const log = @import("../../log.zig");

const EV = std.c.EV;
const NOTE = std.c.NOTE;
const slog = log.Scoped("folder_watch");

/// An entry created, renamed or removed in the folder, and the folder itself going away.
const FOLDER_EVENTS = NOTE.WRITE | NOTE.DELETE | NOTE.RENAME | NOTE.REVOKE;
/// After any of these the watch reports nothing more about the path.
const LOST_EVENTS = NOTE.DELETE | NOTE.RENAME | NOTE.REVOKE;

pub const FolderWatch = struct {
    queue: std.c.fd_t,
    folder: std.c.fd_t,
    /// Set by a check that read an event, until rearm.
    has_change: bool = false,
    /// The folder was deleted, moved or unmounted.
    is_lost: bool = false,

    /// Logs a failure to watch the folder at debug only, as the caller retries it every worker loop.
    pub fn open(allocator: std.mem.Allocator, dir: []const u8) ?FolderWatch {
        const terminated_dir = allocator.dupeSentinel(u8, dir, 0) catch |err| {
            slog.debug("Failed to copy '{s}' to watch it: {}", .{ dir, err });
            return null;
        };
        defer allocator.free(terminated_dir);
        // Event-only, so the watch doesn't keep a volume from being ejected.
        const folder = std.c.open(terminated_dir.ptr, .{ .EVTONLY = true, .DIRECTORY = true, .CLOEXEC = true });
        if (folder < 0) {
            // A missing folder is retried every loop until it exists, so it isn't worth a line each time.
            const err = std.c.errno(folder);
            if (err != .NOENT) slog.debug("Failed to watch '{s}': {}", .{ dir, err });
            return null;
        }
        const queue = std.c.kqueue();
        if (queue < 0) {
            slog.debug("Failed to make a kqueue to watch '{s}': {}", .{ dir, std.c.errno(queue) });
            _ = std.c.close(folder);
            return null;
        }
        const change = [_]std.c.Kevent{.{ .ident = @intCast(folder), .filter = std.c.EVFILT.VNODE, .flags = EV.ADD | EV.CLEAR, .fflags = FOLDER_EVENTS, .data = 0, .udata = 0 }};
        var none: [0]std.c.Kevent = .{};
        const added = std.c.kevent(queue, &change, change.len, &none, 0, null);
        if (added < 0) {
            slog.debug("Failed to watch '{s}': {}", .{ dir, std.c.errno(added) });
            _ = std.c.close(queue);
            _ = std.c.close(folder);
            return null;
        }
        return .{ .queue = queue, .folder = folder };
    }

    pub fn close(self: *FolderWatch) void {
        _ = std.c.close(self.queue);
        _ = std.c.close(self.folder);
    }

    pub fn hasChanged(self: *FolderWatch) bool {
        self.readEvents();
        return self.has_change;
    }

    pub fn rearm(self: *FolderWatch) bool {
        self.has_change = false;
        return !self.is_lost;
    }

    /// Without waiting; a lost folder counts as a change too, so the caller rearms and notices.
    fn readEvents(self: *FolderWatch) void {
        var events: [1]std.c.Kevent = undefined;
        const no_wait: std.c.timespec = .{ .sec = 0, .nsec = 0 };
        const none: [0]std.c.Kevent = .{};
        const count = std.c.kevent(self.queue, &none, 0, &events, events.len, &no_wait);
        if (count < 0) {
            slog.debug("Failed to read a folder's changes: {}", .{std.c.errno(count)});
            return;
        }
        if (count == 0) return;
        self.has_change = true;
        if (events[0].fflags & LOST_EVENTS != 0) self.is_lost = true;
    }
};
