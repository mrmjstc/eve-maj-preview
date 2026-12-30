//! Works out the Spread of the regions the map shows on a background thread, keeps the latest few, and saves each in a file to show at once the next time.
const std = @import("std");
const atomic_file = @import("../platform/atomic_file.zig");
const files = @import("../config/files.zig");
const layout_mod = @import("layout.zig");
const saved_spreads = @import("saved_spreads.zig");
const spreading = @import("spreading.zig");
const background = @import("../util/background.zig");
const fixed_text = @import("../util/fixed_text.zig");
const log = @import("../log.zig");

const FixedText = fixed_text.FixedText;
const Layout = layout_mod.Layout;
const Spread = spreading.Spread;
const slog = log.Scoped("map_spreads");

/// Enough to go back and forth between a few sets of regions without reading any again.
const KEPT_COUNT = 4;
/// About 1 MB of files, at 9 to 16 KB each.
const MAX_SAVED_COUNT = 100;

const SpreadJob = background.Job(Spread, destroySpread);

/// A run's memory, too large for its thread's stack.
const Work = struct {
    network: spreading.Network,
    spreader: spreading.Spreader,
    /// Owned until it's delivered.
    spread: *Spread,
    /// CCP's, in the order of `network`.
    system_ids: [layout_mod.MAX_NODES]u32,
    /// Where to save it; null to not.
    path: ?FixedText,
};

/// A file in files.MAPS_DIR.
const SavedFile = struct {
    /// Borrows from the listing's arena.
    name: []const u8,
    saved_ns: i96,

    fn isOlder(_: void, first: SavedFile, second: SavedFile) bool {
        return first.saved_ns < second.saved_ns;
    }
};

/// Main thread only.
pub const Spreads = struct {
    /// Off for a map that isn't the player's, whose spreads are only kept in memory.
    uses_files: bool = true,
    job: SpreadJob = .{},
    /// Owned.
    kept: [KEPT_COUNT]?*Spread = @splat(null),
    /// The place in `kept` the next one takes, which holds the oldest.
    next_index: usize = 0,
    /// The last key whose file was looked for, so a map waiting for its spread doesn't look every frame.
    sought_key: ?u64 = null,
    /// Whether want found a run in its way.
    is_refused: bool = false,
    /// Bumped as each arrives, and once a refused want can be tried again, so the map can detect both.
    revision: u32 = 0,

    /// `allocator` is the one pump and want were given; a run still going frees itself.
    pub fn deinit(self: *Spreads, allocator: std.mem.Allocator) void {
        self.job.deinit();
        for (self.kept) |kept| {
            if (kept) |spread| destroySpread(allocator, spread);
        }
    }

    /// Keeps what the last run worked out, even while it's still saving it; called before find, once per frame.
    pub fn pump(self: *Spreads, allocator: std.mem.Allocator) void {
        if (self.job.take()) |spread| {
            self.keep(allocator, spread);
            self.revision +%= 1;
        }
        if (self.is_refused and !self.job.isBusy()) {
            self.is_refused = false;
            self.revision +%= 1;
        }
    }

    /// Whether a run is going, saving included, or pump has yet to keep what it worked out.
    pub fn isWaiting(self: *const Spreads) bool {
        return self.job.isBusy() or self.job.hasResult();
    }

    /// Borrowed until the next pump or want.
    pub fn find(self: *const Spreads, key: u64) ?*const Spread {
        for (self.kept) |kept| {
            const spread = kept orelse continue;
            if (spread.key == key) return spread;
        }
        return null;
    }

    /// The saved spread of what `layout` was just built for, borrowed as find's; without one, starts working it out for pump to keep.
    /// `key`: Layout.spreadKey of what it shows, for which find has none.
    pub fn want(self: *Spreads, allocator: std.mem.Allocator, io: std.Io, layout: *Layout, key: u64) ?*const Spread {
        const saved_path: ?FixedText = if (self.uses_files) savedPath(layout, key) else null;
        if (saved_path) |*path| {
            if (self.sought_key != key) {
                self.sought_key = key;
                if (readSaved(allocator, io, path.slice(), layout, key)) |spread| {
                    self.keep(allocator, spread);
                    return spread;
                }
            }
        }
        if (self.job.isBusy()) {
            self.is_refused = true;
            return null;
        }
        self.start(allocator, io, saved_path, layout, key) catch |err| slog.warn("Failed to start spreading the map's systems: {}", .{err});
        return null;
    }

    /// Takes ownership of `spread`, and frees the oldest to make room.
    fn keep(self: *Spreads, allocator: std.mem.Allocator, spread: *Spread) void {
        const slot = &self.kept[self.next_index];
        if (slot.*) |oldest| destroySpread(allocator, oldest);
        slot.* = spread;
        self.next_index = (self.next_index + 1) % KEPT_COUNT;
    }

    fn start(self: *Spreads, allocator: std.mem.Allocator, io: std.Io, path: ?FixedText, layout: *Layout, key: u64) !void {
        const spread = try allocator.create(Spread);
        errdefer allocator.destroy(spread);
        const work = try allocator.create(Work);
        errdefer allocator.destroy(work);
        layout.describe(&work.network);
        _ = layout.systemIds(&work.system_ids);
        spread.* = .{ .key = key, .system_count = work.network.system_count, .places = undefined };
        work.spread = spread;
        work.path = path;
        try self.job.start(allocator, spreadSystems, .{ io, work });
    }
};

fn destroySpread(allocator: std.mem.Allocator, spread: *Spread) void {
    allocator.destroy(spread);
}

/// `key`: Layout.spreadKey of what `layout` shows.
fn savedPath(layout: *const Layout, key: u64) FixedText {
    // The regions are in the name already, so only border systems need the key.
    const border_key = if (layout.node_count > layout.border_start) key else null;
    return .print(files.MAPS_DIR ++ "/{s}", .{saved_spreads.fileName(&layout.regions, border_key).slice()});
}

/// Null without a file, or with one that's out of date or can't be read; the caller owns the result.
fn readSaved(allocator: std.mem.Allocator, io: std.Io, path: []const u8, layout: *const Layout, key: u64) ?*Spread {
    const json_text = std.Io.Dir.cwd().readFileAlloc(io, path, allocator, .limited(saved_spreads.MAX_FILE_SIZE)) catch |err| {
        if (err != error.FileNotFound) slog.warn("Failed to read '{s}', spreading its systems again: {}", .{ path, err });
        return null;
    };
    defer allocator.free(json_text);
    const spread = parseSaved(allocator, json_text, layout, key) catch |err| {
        slog.warn("Failed to parse '{s}', spreading its systems again: {}", .{ path, err });
        return null;
    };
    if (spread == null) slog.info("Spreading the systems of '{s}' again, as it's out of date", .{path});
    return spread;
}

/// Null when it's out of date; the caller owns the result.
fn parseSaved(allocator: std.mem.Allocator, json_text: []const u8, layout: *const Layout, key: u64) !?*Spread {
    var buffer: [layout_mod.MAX_NODES]u32 = undefined;
    const system_ids = layout.systemIds(&buffer);
    const spread = try allocator.create(Spread);
    errdefer allocator.destroy(spread);
    spread.* = .{ .key = key, .system_count = system_ids.len, .places = undefined };
    if (try saved_spreads.readJson(allocator, json_text, system_ids, spread.places[0..system_ids.len])) return spread;
    allocator.destroy(spread);
    return null;
}

/// Takes ownership of `work`.
fn spreadSystems(run: SpreadJob.Run, io: std.Io, work: *Work) void {
    const allocator = run.allocator();
    defer allocator.destroy(work);
    const spread = work.spread;
    work.spreader.spread(&work.network, &spread.places);
    const path = work.path orelse return run.deliver(spread);
    // Before it's delivered, as the map can free it from then on.
    const saved = saved_spreads.toJson(allocator, work.system_ids[0..spread.system_count], spread.places[0..spread.system_count]);
    run.deliver(spread);

    const json_text = saved catch |err| {
        slog.warn("Failed to save '{s}': {}", .{ path.slice(), err });
        return;
    };
    defer allocator.free(json_text);
    save(allocator, io, path.slice(), json_text);
}

/// Logs its own failures; a map that isn't saved is only worked out again the next time.
fn save(allocator: std.mem.Allocator, io: std.Io, path: []const u8, json_text: []const u8) void {
    files.createDirIfMissing(io, files.MAPS_DIR) catch |err| {
        slog.warn("Failed to create folder '{s}': {}", .{ files.MAPS_DIR, err });
        return;
    };
    // Logs its own failure.
    atomic_file.write(allocator, io, path, json_text) catch return;
    dropOldest(allocator, io) catch |err| slog.warn("Failed to delete the oldest maps in '{s}': {}", .{ files.MAPS_DIR, err });
}

/// Deletes the saved maps past MAX_SAVED_COUNT, and no file the app didn't name.
fn dropOldest(allocator: std.mem.Allocator, io: std.Io) !void {
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    var dir = try std.Io.Dir.cwd().openDir(io, files.MAPS_DIR, .{ .iterate = true });
    defer dir.close(io);

    var saved: std.ArrayList(SavedFile) = .empty;
    var it = dir.iterate();
    while (try it.next(io)) |entry| {
        if (entry.kind != .file or !saved_spreads.isFileName(entry.name)) continue;
        const stat = try dir.statFile(io, entry.name, .{});
        try saved.append(arena.allocator(), .{ .name = try arena.allocator().dupe(u8, entry.name), .saved_ns = stat.mtime.nanoseconds });
    }
    std.mem.sort(SavedFile, saved.items, {}, SavedFile.isOlder);
    for (saved.items[0..saved.items.len -| MAX_SAVED_COUNT]) |file| try dir.deleteFile(io, file.name);
}

const testing = std.testing;

test "a spread is kept while its run is still saving it, and a want refused meanwhile can be tried again once that ends" {
    var spreads: Spreads = .{};
    defer spreads.deinit(testing.allocator);
    const run = try spreads.job.beginHere(testing.allocator);
    const spread = try testing.allocator.create(Spread);
    spread.* = .{ .key = 1, .system_count = 0, .places = undefined };
    run.deliver(spread);
    spreads.pump(testing.allocator);
    try testing.expect(spreads.find(1) == spread);
    try testing.expect(spreads.isWaiting());

    const kept_revision = spreads.revision;
    spreads.is_refused = true;
    spreads.pump(testing.allocator);
    try testing.expectEqual(kept_revision, spreads.revision);
    run.end();
    for (0..2) |_| spreads.pump(testing.allocator);
    try testing.expectEqual(kept_revision + 1, spreads.revision);
    try testing.expect(!spreads.isWaiting());
}
