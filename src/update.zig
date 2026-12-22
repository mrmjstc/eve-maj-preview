//! Checking GitHub for a newer release, and the result the tray menu, the config dialog and an install read.
const std = @import("std");
const build_options = @import("build_options");
const http_client = @import("platform/http_client.zig");
const release = @import("update/release.zig");
const detached = @import("util/detached.zig");
const log = @import("log.zig");

const Found = release.Found;
const slog = log.Scoped("update");

/// Written by the check thread, read on the main thread and by an install.
pub const Status = struct {
    mutex: std.Io.Mutex = .init,
    /// Holds found's strings; guarded by mutex.
    arena: ?std.heap.ArenaAllocator = null,
    /// The newest release past this version; guarded by mutex.
    found: ?Found = null,
    /// Counted up by spawnCheck before each check's thread starts.
    checks_started: std.atomic.Value(u32) = .init(0),
    /// Counted up as each check ends, whatever it found.
    checks_finished: std.atomic.Value(u32) = .init(0),

    /// Copies `found`, or forgets the last release when it's null.
    pub fn set(self: *Status, io: std.Io, allocator: std.mem.Allocator, found: ?Found) !void {
        var arena: std.heap.ArenaAllocator = .init(allocator);
        errdefer arena.deinit();
        const copy = if (found) |release_found| try release_found.clone(arena.allocator()) else null;

        try self.mutex.lock(io);
        defer self.mutex.unlock(io);
        self.freeLocked();
        self.arena = arena;
        self.found = copy;
    }

    fn freeLocked(self: *Status) void {
        if (self.arena) |*arena| arena.deinit();
        self.arena = null;
        self.found = null;
    }

    pub fn isChecking(self: *const Status) bool {
        return self.checks_started.load(.acquire) != self.checks_finished.load(.acquire);
    }

    pub fn deinit(self: *Status, io: std.Io) void {
        self.mutex.lock(io) catch return;
        defer self.mutex.unlock(io);
        self.freeLocked();
    }

    /// Null if no update is available or the version doesn't fit in `buffer`.
    pub fn terminatedVersion(self: *Status, io: std.Io, buffer: []u8) ?[:0]const u8 {
        self.mutex.lock(io) catch |err| {
            slog.warn("Failed to lock update status mutex: {}", .{err});
            return null;
        };
        defer self.mutex.unlock(io);
        const found = self.found orelse return null;
        if (found.version.len >= buffer.len) return null;
        return std.mem.printSentinel(buffer, "{s}", .{found.version}, 0) catch unreachable;
    }

    /// A copy whose strings live in `arena`; null if no update is available.
    pub fn cloneFound(self: *Status, io: std.Io, arena: std.mem.Allocator) ?Found {
        self.mutex.lock(io) catch |err| {
            slog.warn("Failed to lock update status mutex: {}", .{err});
            return null;
        };
        defer self.mutex.unlock(io);
        const found = self.found orelse return null;
        return found.clone(arena) catch |err| {
            slog.warn("Failed to copy the found release: {}", .{err});
            return null;
        };
    }
};

pub var g_update_status: Status = .{};

/// Counts the check as started before its thread runs; `function` calls checkForUpdatesBackground, which counts it finished.
pub fn spawnCheck(comptime function: anytype, args: anytype) !void {
    _ = g_update_status.checks_started.fetchAdd(1, .release);
    errdefer _ = g_update_status.checks_finished.fetchAdd(1, .release);
    try detached.spawn(function, args);
}

/// Stores what it finds in g_update_status; spawnCheck's thread runs it. `includes_dev_builds` offers prereleases too.
pub fn checkForUpdatesBackground(allocator: std.mem.Allocator, io: std.Io, includes_dev_builds: bool) void {
    defer _ = g_update_status.checks_finished.fetchAdd(1, .release);
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    const found = checkForUpdates(arena.allocator(), includes_dev_builds) catch |err| {
        slog.warn("Failed to check for updates: {}", .{err});
        return;
    };
    g_update_status.set(io, allocator, found) catch |err| {
        slog.warn("Failed to store update status: {}", .{err});
        return;
    };
    if (found) |release_found| slog.info("Update available stored: {s}", .{release_found.version});
}

/// Borrows from `arena`.
fn checkForUpdates(arena: std.mem.Allocator, includes_dev_builds: bool) !?Found {
    const current_version = build_options.version;
    slog.info("Checking for updates (current: {s}{s})", .{ current_version, if (includes_dev_builds) ", dev builds included" else "" });
    const current = release.parseTagVersion(current_version) catch |err| {
        slog.warn("Failed to parse current version '{s}': {}", .{ current_version, err });
        return err;
    };

    var session: http_client.Session = try .init();
    defer session.deinit();
    const body = try session.fetch(arena, release.API_URL, .{
        .extra_headers = &.{.{ .name = "Accept", .value = "application/vnd.github+json" }},
    });
    slog.debug("GitHub API response ({d} bytes): {s}", .{ body.len, http_client.loggedBody(body) });

    const found = release.pickNewest(arena, body, current, includes_dev_builds) catch |err| {
        slog.warn("Failed to read GitHub's release list: {}", .{err});
        return err;
    } orelse {
        slog.info("Already on latest version: {s}", .{current_version});
        return null;
    };
    slog.info("Update available: {s} -> {s}", .{ current_version, found.version });
    return found;
}
