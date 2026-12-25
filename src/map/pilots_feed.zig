//! Asks ESI which names linked in intel reports are pilots, on a background thread, and keeps the answers.
const std = @import("std");
const http_client = @import("../platform/http_client.zig");
const history = @import("../notifications/history.zig");
const pilots = @import("pilots.zig");
const background = @import("../util/background.zig");
const log = @import("../log.zig");

const slog = log.Scoped("pilots_feed");

const IDS_URL = "https://esi.evetech.net/latest/universe/ids/?datasource=tranquility";
const RETRY_INTERVAL_MS: u64 = 30 * std.time.ms_per_s;

const LookupJob = background.Job(Lookup, destroyLookup);

/// One request's names, and ESI's answers once it's delivered.
const Lookup = struct {
    /// Holds the lists below; freed by destroyLookup.
    arena: std.heap.ArenaAllocator,
    names: []const []const u8 = &.{},
    /// One for each name; empty until the reply is read.
    answers: []const pilots.Answer = &.{},
};

/// Main thread only.
pub const PilotsFeed = struct {
    book: pilots.PilotBook = .{},
    /// The last request failed, so a menu says so rather than waiting on it.
    has_failed: bool = false,
    /// Bumped on each reply or failure, so a panel showing the answers can detect one.
    revision: u32 = 0,
    job: LookupJob = .{},
    /// No request starts before it.
    next_lookup_ms: u64 = 0,
    /// The reports' revision whose names have all been asked about; null while some may not have been.
    asked_revision: ?u32 = null,

    /// `allocator` is the one pump and ask were given; a lookup still going frees itself.
    pub fn deinit(self: *PilotsFeed, allocator: std.mem.Allocator) void {
        self.job.deinit();
        self.book.deinit(allocator);
    }

    /// Takes ESI's answers; called per tick, and more often while a menu shows them.
    pub fn pump(self: *PilotsFeed, allocator: std.mem.Allocator, now_ms: u64) void {
        if (self.job.take()) |lookup| self.takeAnswers(allocator, lookup);
        if (!self.job.takeFailure()) return;
        self.has_failed = true;
        self.revision +%= 1;
        self.next_lookup_ms = now_ms + RETRY_INTERVAL_MS;
        self.asked_revision = null;
    }

    /// Per tick while the reports show, after pump: asks ESI about the names it hasn't answered.
    pub fn ask(self: *PilotsFeed, allocator: std.mem.Allocator, reports: *const history.History, now_ms: u64) void {
        if (self.asked_revision == reports.revision or now_ms < self.next_lookup_ms or self.job.isBusy()) return;
        self.startLookup(allocator, reports) catch |err| {
            slog.warn("Failed to look up the pilots in intel: {}", .{err});
            self.next_lookup_ms = now_ms + RETRY_INTERVAL_MS;
        };
    }

    fn takeAnswers(self: *PilotsFeed, allocator: std.mem.Allocator, lookup: *Lookup) void {
        defer destroyLookup(allocator, lookup);
        self.has_failed = false;
        self.revision +%= 1;
        for (lookup.names, lookup.answers) |name, answer| {
            self.book.record(allocator, name, answer) catch |err| {
                slog.warn("Failed to keep ESI's answers about names in intel: {}", .{err});
                return;
            };
        }
    }

    fn startLookup(self: *PilotsFeed, allocator: std.mem.Allocator, reports: *const history.History) !void {
        if (self.book.isFull()) self.book.clear(allocator);
        const lookup = try allocator.create(Lookup);
        lookup.* = .{ .arena = .init(allocator) };
        errdefer destroyLookup(allocator, lookup);
        lookup.names = try self.book.unansweredNames(lookup.arena.allocator(), reports);
        // Read first, as the thread frees the lookup.
        const name_count = lookup.names.len;
        if (name_count > 0) try self.job.start(allocator, lookUpNames, .{lookup}) else destroyLookup(allocator, lookup);
        self.asked_revision = if (name_count < pilots.MAX_REQUEST_NAMES) reports.revision else null;
    }
};

fn destroyLookup(allocator: std.mem.Allocator, lookup: *Lookup) void {
    lookup.arena.deinit();
    allocator.destroy(lookup);
}

/// Takes ownership of `lookup`.
fn lookUpNames(run: LookupJob.Run, lookup: *Lookup) void {
    fetchAnswers(lookup) catch |err| {
        slog.warn("Failed to ask ESI about {d} names from intel: {}", .{ lookup.names.len, err });
        destroyLookup(run.allocator(), lookup);
        run.fail();
        return;
    };
    run.deliver(lookup);
}

fn fetchAnswers(lookup: *Lookup) !void {
    const arena = lookup.arena.allocator();
    var session: http_client.Session = try .init();
    defer session.deinit();
    const body = try session.fetch(arena, IDS_URL, .{
        .content_type = "application/json",
        .payload = try std.json.Stringify.valueAlloc(arena, lookup.names, .{}),
    });
    lookup.answers = try pilots.readReply(arena, body, lookup.names);
}
