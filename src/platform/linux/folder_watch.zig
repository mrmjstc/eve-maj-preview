//! Linux's folder watch: inotify, read as it's checked, so a change made during a rescan is still there for the next check.
const std = @import("std");
const log = @import("../../log.zig");

const IN = std.os.linux.IN;
const InotifyEvent = std.os.linux.inotify_event;
const slog = log.Scoped("folder_watch");

const CREATED_EVENTS = IN.CREATE | IN.MOVED_TO;
/// Files created in the folder or moved into it, and the folder itself going away.
const FOLDER_EVENTS = CREATED_EVENTS | IN.DELETE_SELF | IN.MOVE_SELF | IN.ONLYDIR;
/// After any of these on the folder's own watch, it reports nothing more.
const LOST_EVENTS = IN.DELETE_SELF | IN.MOVE_SELF | IN.UNMOUNT | IN.IGNORED;
/// The folder being deleted or moved away, seen from its parent: the folder's own watch stays silent while a file in it is open, as a followed log is.
const PARENT_EVENTS = IN.DELETE | IN.MOVED_FROM | IN.ONLYDIR;
/// The longest folder name Linux allows.
const MAX_NAME_LENGTH = 255;
/// Holds dozens of events; a fuller queue is read over several reads.
const READ_BUFFER_SIZE = 4096;
/// Room for over a hundred log names.
const CREATED_BUFFER_SIZE = 8192;

pub const FolderWatch = struct {
    fd: std.c.fd_t,
    /// The folder's own watch; any other event comes from its parent's, if that one could be made.
    folder_watch: c_int,
    name_buffer: [MAX_NAME_LENGTH]u8 = undefined,
    name_length: usize = 0,
    /// Set by a check that read an event, until rearm.
    has_change: bool = false,
    /// The names of the files created since rearm, each ended by a 0.
    created_buffer: [CREATED_BUFFER_SIZE]u8 = undefined,
    created_length: usize = 0,
    /// Set when created_buffer or the kernel's own queue was too full to hold a name, until rearm.
    is_missing_names: bool = false,
    /// The folder was deleted, moved or unmounted.
    is_lost: bool = false,

    /// Logs a failure to watch the folder at debug only, as the caller retries it every worker loop.
    pub fn open(allocator: std.mem.Allocator, dir: []const u8) ?FolderWatch {
        const terminated_dir = allocator.dupeSentinel(u8, dir, 0) catch |err| {
            slog.debug("Failed to copy '{s}' to watch it: {}", .{ dir, err });
            return null;
        };
        defer allocator.free(terminated_dir);
        const fd = std.c.inotify_init1(IN.NONBLOCK | IN.CLOEXEC);
        if (fd < 0) {
            slog.debug("Failed to start inotify to watch '{s}': error {d}", .{ dir, std.c.errno(fd) });
            return null;
        }
        const folder_watch = std.c.inotify_add_watch(fd, terminated_dir.ptr, FOLDER_EVENTS);
        if (folder_watch < 0) {
            // A missing folder is retried every loop until it exists, so it isn't worth a line each time.
            const err = std.c.errno(folder_watch);
            if (err != .NOENT) slog.debug("Failed to watch '{s}': error {d}", .{ dir, err });
            _ = std.c.close(fd);
            return null;
        }
        watchParent(allocator, fd, dir);
        var watch: FolderWatch = .{ .fd = fd, .folder_watch = folder_watch };
        const name = std.Io.Dir.path.basename(dir);
        watch.name_length = @min(name.len, MAX_NAME_LENGTH);
        @memcpy(watch.name_buffer[0..watch.name_length], name[0..watch.name_length]);
        return watch;
    }

    pub fn close(self: *FolderWatch) void {
        _ = std.c.close(self.fd);
    }

    pub fn hasChanged(self: *FolderWatch) bool {
        self.readEvents();
        return self.has_change;
    }

    pub fn addCreated(self: *const FolderWatch, allocator: std.mem.Allocator, names: *std.ArrayList([]const u8)) !bool {
        var created = std.mem.tokenizeScalar(u8, self.created_buffer[0..self.created_length], 0);
        while (created.next()) |name| {
            const copy = try allocator.dupe(u8, name);
            errdefer allocator.free(copy);
            try names.append(allocator, copy);
        }
        return !self.is_missing_names and !self.is_lost;
    }

    pub fn rearm(self: *FolderWatch) bool {
        self.has_change = false;
        self.created_length = 0;
        self.is_missing_names = false;
        return !self.is_lost;
    }

    fn keepName(self: *FolderWatch, name: []const u8) void {
        if (self.created_length + name.len + 1 > self.created_buffer.len) {
            self.is_missing_names = true;
            return;
        }
        @memcpy(self.created_buffer[self.created_length..][0..name.len], name);
        self.created_buffer[self.created_length + name.len] = 0;
        self.created_length += name.len + 1;
    }

    /// Until the queue is empty; a lost folder counts as a change too, so the caller rearms and notices.
    fn readEvents(self: *FolderWatch) void {
        var buffer: [READ_BUFFER_SIZE]u8 align(@alignOf(InotifyEvent)) = undefined;
        while (true) {
            const read_count = std.c.read(self.fd, &buffer, buffer.len);
            if (read_count < 0) {
                const err = std.c.errno(read_count);
                if (err != .AGAIN) slog.debug("Failed to read a folder's changes: error {d}", .{err});
                return;
            }
            if (read_count == 0) return;
            const end: usize = @intCast(read_count);
            var offset: usize = 0;
            while (offset + @sizeOf(InotifyEvent) <= end) {
                const event: *const InotifyEvent = @ptrCast(@alignCast(&buffer[offset]));
                offset += @sizeOf(InotifyEvent) + event.len;
                if (event.mask & IN.Q_OVERFLOW != 0) {
                    self.has_change = true;
                    self.is_missing_names = true;
                } else if (event.wd == self.folder_watch) {
                    self.has_change = true;
                    if (event.mask & LOST_EVENTS != 0) self.is_lost = true;
                    if (event.mask & CREATED_EVENTS != 0) {
                        if (event.getName()) |name| self.keepName(name);
                    }
                } else if (self.isOwnName(event.getName())) {
                    self.has_change = true;
                    self.is_lost = true;
                }
            }
        }
    }

    fn isOwnName(self: *const FolderWatch, name: ?[:0]const u8) bool {
        const changed = name orelse return false;
        return std.mem.eql(u8, changed, self.name_buffer[0..self.name_length]);
    }
};

/// Without it only the folder's own events come, which miss its deletion while a file in it is open.
fn watchParent(allocator: std.mem.Allocator, fd: std.c.fd_t, dir: []const u8) void {
    const parent = std.Io.Dir.path.dirname(dir) orelse return;
    const terminated_parent = allocator.dupeSentinel(u8, parent, 0) catch |err| {
        slog.warn("Failed to copy '{s}' to watch it: {}", .{ parent, err });
        return;
    };
    defer allocator.free(terminated_parent);
    const watch = std.c.inotify_add_watch(fd, terminated_parent.ptr, PARENT_EVENTS);
    if (watch < 0) slog.warn("Failed to watch '{s}' for its log folder going away: error {d}", .{ parent, std.c.errno(watch) });
}
