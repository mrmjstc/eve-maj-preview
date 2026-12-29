//! Checking GitHub for a newer release, and the one last found, which the tray menu, the config dialog and startup's install read.
const std = @import("std");
const build_options = @import("build_options");
const http_client = @import("platform/http_client.zig");
const mailbox_mod = @import("platform/mailbox.zig");
const release = @import("update/release.zig");
const background = @import("util/background.zig");
const events = @import("events.zig");
const log = @import("log.zig");

const Found = release.Found;
const Mailbox = mailbox_mod.Mailbox;
const slog = log.Scoped("update");

/// What one check found.
const Checked = struct {
    /// Holds found's strings.
    arena: std.heap.ArenaAllocator,
    /// Null when no release is newer than this version.
    found: ?Found,
};

const CheckJob = background.Job(Checked, destroyChecked);

/// App's, lent to the configuration window; main thread only.
pub const Checker = struct {
    /// Thread-safe, as the checks allocate their results from it.
    allocator: std.mem.Allocator,
    checks: CheckJob = .{},
    /// From the last check that didn't fail, or null before one; owned, freed in deinit.
    latest: ?*Checked = null,

    pub fn init(allocator: std.mem.Allocator) Checker {
        return .{ .allocator = allocator };
    }

    /// A check still going frees its result.
    pub fn deinit(self: *Checker) void {
        if (self.latest) |latest| destroyChecked(self.allocator, latest);
        self.checks.deinit();
    }

    /// `includes_dev_builds`: offers prereleases too.
    /// `mailbox`: gets update_checked once the check ends, even if it failed; a check already going stands in for a new one.
    pub fn start(self: *Checker, includes_dev_builds: bool, mailbox: Mailbox) void {
        if (self.isChecking()) return;
        self.checks.start(self.allocator, checkThread, .{ includes_dev_builds, mailbox }) catch |err| {
            slog.warn("Failed to start an update check: {}", .{err});
        };
    }

    pub fn isChecking(self: *const Checker) bool {
        return self.checks.isBusy();
    }

    /// The newest release past this version, if a check has found one; borrows from the checker until the next takeResult.
    pub fn found(self: *const Checker) ?Found {
        const latest = self.latest orelse return null;
        return latest.found;
    }

    /// Replaces the last check's result with a newer one, if any has come in; between frames only, as the window draws from `found`.
    pub fn takeResult(self: *Checker) void {
        const checked = self.checks.take() orelse return;
        if (self.latest) |replaced| destroyChecked(self.allocator, replaced);
        self.latest = checked;
    }
};

/// Copies `found`; free with destroyChecked.
fn createChecked(allocator: std.mem.Allocator, found: ?Found) !*Checked {
    const checked = try allocator.create(Checked);
    errdefer allocator.destroy(checked);
    checked.* = .{ .arena = .init(allocator), .found = null };
    errdefer checked.arena.deinit();
    if (found) |newest| checked.found = try newest.clone(checked.arena.allocator());
    return checked;
}

fn destroyChecked(allocator: std.mem.Allocator, checked: *Checked) void {
    checked.arena.deinit();
    allocator.destroy(checked);
}

fn checkThread(run: CheckJob.Run, includes_dev_builds: bool, mailbox: Mailbox) void {
    if (checkForUpdates(run.allocator(), includes_dev_builds)) |checked| {
        run.deliver(checked);
    } else |err| {
        slog.warn("Failed to check for updates: {}", .{err});
    }
    events.AppEvent.post(.update_checked, mailbox) catch |err| {
        slog.warn("Failed to pass on the update check's result, so it waits for the next check: {}", .{err});
    };
}

/// Free with destroyChecked.
fn checkForUpdates(allocator: std.mem.Allocator, includes_dev_builds: bool) !*Checked {
    // GitHub's reply is far larger than the one release kept from it.
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    return createChecked(allocator, try newestRelease(arena.allocator(), includes_dev_builds));
}

/// Null when this version is the newest; borrows from `arena`.
fn newestRelease(arena: std.mem.Allocator, includes_dev_builds: bool) !?Found {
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

const testing = std.testing;

fn foundRelease(version: []const u8) Found {
    return .{ .version = version, .page_url = release.RELEASES_URL, .notes = null, .assets = .{} };
}

/// Ends a check on the test's own thread, as if it had found `found`.
fn deliverCheck(checker: *Checker, found: ?Found) !void {
    const run = try checker.checks.beginHere(testing.allocator);
    defer run.end();
    run.deliver(try createChecked(testing.allocator, found));
}

test "a check's release shows once its result is taken" {
    var checker: Checker = .init(testing.allocator);
    defer checker.deinit();
    try testing.expectEqual(null, checker.found());
    try deliverCheck(&checker, foundRelease("v1.1.0"));
    try testing.expectEqual(null, checker.found());
    checker.takeResult();
    try testing.expectEqualStrings("v1.1.0", checker.found().?.version);
}

test "taking a result when no check has finished since keeps the last one" {
    var checker: Checker = .init(testing.allocator);
    defer checker.deinit();
    try deliverCheck(&checker, foundRelease("v1.1.0"));
    checker.takeResult();
    checker.takeResult();
    try testing.expectEqualStrings("v1.1.0", checker.found().?.version);
}

test "a check that finds nothing newer forgets the last release" {
    var checker: Checker = .init(testing.allocator);
    defer checker.deinit();
    try deliverCheck(&checker, foundRelease("v1.1.0"));
    checker.takeResult();
    try deliverCheck(&checker, null);
    checker.takeResult();
    try testing.expectEqual(null, checker.found());
}

test "a result never taken is freed with the checker" {
    var checker: Checker = .init(testing.allocator);
    defer checker.deinit();
    try deliverCheck(&checker, foundRelease("v1.1.0"));
}
