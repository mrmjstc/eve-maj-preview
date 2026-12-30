//! Works out the Spread of the regions the map shows on a background thread, and keeps the latest few.
const std = @import("std");
const layout_mod = @import("layout.zig");
const spreading = @import("spreading.zig");
const background = @import("../util/background.zig");
const log = @import("../log.zig");

const Layout = layout_mod.Layout;
const Spread = spreading.Spread;
const slog = log.Scoped("map_spreads");

/// Enough to go back and forth between a few sets of regions without working any out again.
const KEPT_COUNT = 4;

const SpreadJob = background.Job(Spread, destroySpread);

/// A run's memory, too large for its thread's stack.
const Work = struct {
    network: spreading.Network,
    spreader: spreading.Spreader,
    /// Owned until it's delivered.
    spread: *Spread,
};

/// Main thread only.
pub const Spreads = struct {
    job: SpreadJob = .{},
    /// Owned.
    kept: [KEPT_COUNT]?*Spread = @splat(null),
    /// The place in `kept` the next one takes, which holds the oldest.
    next_index: usize = 0,
    /// Bumped as each arrives, so the map can detect one.
    revision: u32 = 0,

    /// `allocator` is the one pump and want were given; a run still going frees itself.
    pub fn deinit(self: *Spreads, allocator: std.mem.Allocator) void {
        self.job.deinit();
        for (self.kept) |kept| {
            if (kept) |spread| destroySpread(allocator, spread);
        }
    }

    /// Keeps what the last run worked out, which can free the oldest; called before find, once per frame.
    pub fn pump(self: *Spreads, allocator: std.mem.Allocator) void {
        // Only once the run has ended, so the want that follows the new revision can start another.
        if (self.job.isBusy()) return;
        const spread = self.job.take() orelse return;
        const slot = &self.kept[self.next_index];
        if (slot.*) |oldest| destroySpread(allocator, oldest);
        slot.* = spread;
        self.next_index = (self.next_index + 1) % KEPT_COUNT;
        self.revision +%= 1;
    }

    /// Whether pump has a spread to come.
    pub fn isWaiting(self: *const Spreads) bool {
        return self.job.isBusy() or self.job.hasResult();
    }

    /// Borrowed until the next pump.
    pub fn find(self: *const Spreads, key: u64) ?*const Spread {
        for (self.kept) |kept| {
            const spread = kept orelse continue;
            if (spread.key == key) return spread;
        }
        return null;
    }

    /// Starts spreading what `layout` was just built for, unless that's kept or a run is going; call again once the revision changes.
    /// `key`: Layout.spreadKey of what it shows.
    pub fn want(self: *Spreads, allocator: std.mem.Allocator, layout: *Layout, key: u64) void {
        if (self.job.isBusy() or self.find(key) != null) return;
        self.start(allocator, layout, key) catch |err| slog.warn("Failed to start spreading the map's systems: {}", .{err});
    }

    fn start(self: *Spreads, allocator: std.mem.Allocator, layout: *Layout, key: u64) !void {
        const spread = try allocator.create(Spread);
        errdefer allocator.destroy(spread);
        const work = try allocator.create(Work);
        errdefer allocator.destroy(work);
        layout.describe(&work.network);
        spread.* = .{ .key = key, .system_count = work.network.system_count, .places = undefined };
        work.spread = spread;
        try self.job.start(allocator, spreadSystems, .{work});
    }
};

fn destroySpread(allocator: std.mem.Allocator, spread: *Spread) void {
    allocator.destroy(spread);
}

/// Takes ownership of `work`.
fn spreadSystems(run: SpreadJob.Run, work: *Work) void {
    defer run.allocator().destroy(work);
    work.spreader.spread(&work.network, &work.spread.places);
    run.deliver(work.spread);
}
