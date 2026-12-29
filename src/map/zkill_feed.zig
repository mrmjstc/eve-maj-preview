//! Follows zKillboard's live kills on background threads, one run at a time, and hands each run's kills and names to the main thread.
const std = @import("std");
const http_client = @import("../platform/http_client.zig");
const zkill = @import("zkill.zig");
const background = @import("../util/background.zig");
const log = @import("../log.zig");

const Kill = zkill.Kill;
const slog = log.Scoped("map");

const SEQUENCE_URL = "https://r2z2.zkillboard.com/ephemeral/sequence.json";
const FILE_URL_FORMAT = "https://r2z2.zkillboard.com/ephemeral/{d}.json";
const NAMES_URL = "https://esi.evetech.net/latest/universe/names/?datasource=tranquility";
/// At the newest file, where zKillboard asks for at least six seconds between tries.
const LIVE_EDGE_WAIT_MS: u64 = 10 * std.time.ms_per_s;
const RETRY_WAIT_MS: u64 = 30 * std.time.ms_per_s;
/// When zKillboard says it's too busy without saying for how long.
const RATE_LIMIT_WAIT_MS: u64 = 60 * std.time.ms_per_s;
/// zKillboard's block message says to retry in an hour, and asking sooner may extend the block.
const BLOCKED_WAIT_MS: u64 = 60 * std.time.ms_per_min;
/// A run behind the newest file stops here and the next starts at once, so kills reach the map as they're read.
const MAX_FILES_PER_RUN = 50;
/// /universe/names/ takes at most this many ids.
const MAX_NAMES_REQUESTED = 1000;
/// Paused longer than this, the feed starts again at the newest file rather than catching up.
const RESTART_GAP_MS: u64 = 60 * std.time.ms_per_s;

const NameRow = struct { id: u32, name: []const u8 };

/// Where the feed has read to and what it has asked about, which a run holds while it goes and hands back with its batch.
pub const Progress = struct {
    /// The next file to read, 0 to start at the newest.
    sequence: u64 = 0,
    /// Ids whose names were asked for.
    asked_ids: std.AutoHashMapUnmanaged(u32, void) = .empty,
};

/// One run's kills and the names they brought, handed to the main thread whole.
pub const Batch = struct {
    allocator: std.mem.Allocator,
    kills: std.ArrayList(Kill) = .empty,
    /// Each name owned; take them with takeNames.
    names: std.ArrayList(Name) = .empty,
    /// How long the main thread waits before the next run.
    wait_ms: u64 = RETRY_WAIT_MS,
    /// Moved in when the run starts, and back out by ZkillFeed.takeBatch.
    progress: Progress,

    pub const Name = struct {
        id: u32,
        /// Owned.
        name: []const u8,
    };

    pub fn destroy(self: *Batch) void {
        const allocator = self.allocator;
        for (self.names.items) |entry| allocator.free(entry.name);
        self.names.deinit(allocator);
        self.kills.deinit(allocator);
        self.progress.asked_ids.deinit(allocator);
        allocator.destroy(self);
    }

    /// Moves each name into `names`, which then owns it.
    pub fn takeNames(self: *Batch, names: *zkill.Names) void {
        for (self.names.items) |entry| {
            names.put(self.allocator, entry.id, entry.name) catch |err| {
                slog.warn("Failed to keep a name for a kill: {}", .{err});
            };
        }
        self.names.clearRetainingCapacity();
    }
};

const RunJob = background.Job(Batch, destroyBatch);

pub const ZkillFeed = struct {
    /// In ms since boot.
    next_run_ms: u64 = 0,
    /// When the last batch was taken, in ms since boot.
    last_taken_ms: u64 = 0,
    job: RunJob = .{},
    /// Null while a run holds it, from its start until its batch is taken.
    progress: ?Progress = .{},

    /// `allocator` is the one poll was given; a run still going frees what it holds.
    pub fn deinit(self: *ZkillFeed, allocator: std.mem.Allocator) void {
        self.job.deinit();
        if (self.progress) |*progress| progress.asked_ids.deinit(allocator);
        self.progress = null;
    }

    /// Per tick while kills show: starts a run once one is due and the last batch was taken.
    pub fn poll(self: *ZkillFeed, allocator: std.mem.Allocator, now_ms: u64) void {
        if (now_ms < self.next_run_ms) return;
        var progress = self.progress orelse return;
        if (now_ms -| self.last_taken_ms > RESTART_GAP_MS) progress.sequence = 0;
        const batch = allocator.create(Batch) catch |err| {
            slog.err("Failed to follow zKillboard's kills: {}", .{err});
            self.next_run_ms = now_ms + RETRY_WAIT_MS;
            return;
        };
        batch.* = .{ .allocator = allocator, .progress = progress };
        self.job.start(allocator, run, .{batch}) catch |err| {
            slog.err("Failed to follow zKillboard's kills: {}", .{err});
            allocator.destroy(batch);
            self.next_run_ms = now_ms + RETRY_WAIT_MS;
            return;
        };
        self.progress = null;
    }

    /// False while a run holds the progress, until its batch is taken.
    pub fn hasProgress(self: *const ZkillFeed) bool {
        return self.progress != null;
    }

    /// Forgets every asked id that `names` doesn't hold, so those are asked again; a failure may forget them all.
    pub fn resetAsked(self: *ZkillFeed, allocator: std.mem.Allocator, names: *const zkill.Names) !void {
        const progress = if (self.progress) |*held| held else return;
        progress.asked_ids.clearAndFree(allocator);
        try progress.asked_ids.ensureTotalCapacity(allocator, @intCast(names.count()));
        var ids = names.map.keyIterator();
        while (ids.next()) |id| progress.asked_ids.putAssumeCapacity(id.*, {});
    }

    /// The caller owns the result, and frees it with destroy; the next run is due its wait from `now_ms`.
    pub fn takeBatch(self: *ZkillFeed, now_ms: u64) ?*Batch {
        const batch = self.job.take() orelse return null;
        self.progress = batch.progress;
        batch.progress = .{};
        self.next_run_ms = now_ms + batch.wait_ms;
        self.last_taken_ms = now_ms;
        return batch;
    }
};

fn destroyBatch(_: std.mem.Allocator, batch: *Batch) void {
    batch.destroy();
}

/// Delivers `batch`, empty if the session can't start, so the main thread waits before trying again.
fn run(job_run: RunJob.Run, batch: *Batch) void {
    defer job_run.deliver(batch);
    // Logs its own failure.
    var session = http_client.Session.init() catch return;
    defer session.deinit();
    batch.wait_ms = readFiles(&session, batch);
    nameKills(&session, batch);
}

/// Reads the files from the batch's sequence on into it, and returns how long to wait before the next run.
fn readFiles(session: *const http_client.Session, batch: *Batch) u64 {
    const allocator = batch.allocator;
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    if (batch.progress.sequence == 0) {
        // Logs its own failures.
        const response = session.send(arena.allocator(), SEQUENCE_URL, .{}) catch return RETRY_WAIT_MS;
        switch (response.status) {
            200 => {},
            429 => return rateLimitWaitMs(arena.allocator(), response),
            else => {
                slog.warn("Failed to read zKillboard's newest kill: status {d}", .{response.status});
                return RETRY_WAIT_MS;
            },
        }
        batch.progress.sequence = zkill.parseSequence(arena.allocator(), response.body) catch |err| {
            slog.warn("Failed to read zKillboard's newest kill: {}", .{err});
            return RETRY_WAIT_MS;
        };
    }
    for (0..MAX_FILES_PER_RUN) |_| {
        _ = arena.reset(.retain_capacity);
        var url_buffer: [96]u8 = undefined;
        const url = std.mem.print(&url_buffer, FILE_URL_FORMAT, .{batch.progress.sequence}) catch unreachable;
        // Logs its own failures.
        const response = session.send(arena.allocator(), url, .{}) catch return RETRY_WAIT_MS;
        switch (response.status) {
            200 => {},
            404 => return LIVE_EDGE_WAIT_MS,
            429 => return rateLimitWaitMs(arena.allocator(), response),
            else => {
                slog.warn("Failed to read zKillboard's kill {d}: status {d}", .{ batch.progress.sequence, response.status });
                return RETRY_WAIT_MS;
            },
        }
        batch.progress.sequence += 1;
        const kill = zkill.parseKill(arena.allocator(), response.body) catch |err| {
            slog.warn("Failed to read zKillboard's kill {d}: {}", .{ batch.progress.sequence - 1, err });
            continue;
        } orelse continue;
        batch.kills.append(allocator, kill) catch |err| {
            slog.warn("Failed to keep a kill from zKillboard: {}", .{err});
            return RETRY_WAIT_MS;
        };
    }
    return 0;
}

/// After a 429: Retry-After if given, else an hour for a block and a minute otherwise.
fn rateLimitWaitMs(arena: std.mem.Allocator, response: http_client.Response) u64 {
    const is_blocked = zkill.isBlocked(arena, response.body) catch |err| blk: {
        slog.warn("Failed to read zKillboard's rate limit reply '{s}': {}", .{ http_client.loggedBody(response.body), err });
        break :blk false;
    };
    const wait_ms = if (response.retry_after_seconds) |seconds|
        @as(u64, seconds) * std.time.ms_per_s
    else if (is_blocked) BLOCKED_WAIT_MS else RATE_LIMIT_WAIT_MS;
    slog.warn("Failed to follow zKillboard's kills: {s}, trying again in {d} s", .{ if (is_blocked) "blocked" else "rate limited", wait_ms / std.time.ms_per_s });
    return wait_ms;
}

/// Asks ESI for the ship and victim names not yet asked for; an id is asked once, so a failed answer leaves those kills unnamed.
fn nameKills(session: *const http_client.Session, batch: *Batch) void {
    const allocator = batch.allocator;
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    var ids: std.ArrayList(u32) = .empty;
    for (batch.kills.items) |kill| {
        for ([_]u32{ kill.ship_type_id, kill.victim_id }) |id| {
            if (id == 0 or ids.items.len == MAX_NAMES_REQUESTED) continue;
            const entry = batch.progress.asked_ids.getOrPut(allocator, id) catch |err| {
                slog.warn("Failed to name a kill's ship or victim: {}", .{err});
                return;
            };
            if (entry.found_existing) continue;
            ids.append(arena.allocator(), id) catch |err| {
                slog.warn("Failed to name a kill's ship or victim: {}", .{err});
                return;
            };
        }
    }
    if (ids.items.len == 0) return;
    const request = std.json.Stringify.valueAlloc(arena.allocator(), ids.items, .{}) catch |err| {
        slog.warn("Failed to name kills' ships and victims: {}", .{err});
        return;
    };
    // Logs its own failures.
    const body = session.fetch(arena.allocator(), NAMES_URL, .{ .content_type = "application/json", .payload = request }) catch return;
    const rows = std.json.parseFromSliceLeaky([]const NameRow, arena.allocator(), body, .{ .ignore_unknown_fields = true }) catch |err| {
        slog.warn("Failed to read the names of kills' ships and victims: {}", .{err});
        return;
    };
    for (rows) |row| {
        const name = allocator.dupe(u8, row.name) catch |err| {
            slog.warn("Failed to keep a name for a kill: {}", .{err});
            return;
        };
        batch.names.append(allocator, .{ .id = row.id, .name = name }) catch |err| {
            allocator.free(name);
            slog.warn("Failed to keep a name for a kill: {}", .{err});
            return;
        };
    }
}
