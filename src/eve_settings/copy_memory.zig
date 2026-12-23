//! What each EVE settings file was last given by a copy, and what each source last held and for which monitors, kept in copied_settings.json; one copy job at a time.
const std = @import("std");
const atomic_file = @import("../platform/atomic_file.zig");
const files = @import("../config/files.zig");
const monitor_setups = @import("../config/monitor_setups.zig");
const layout = @import("layout.zig");
const log = @import("../log.zig");

const Fingerprint = layout.Fingerprint;
const SetupId = monitor_setups.SetupId;
const slog = log.Scoped("layout_copy");

/// Written only by this module.
const FILE_NAME = files.COPIED_SETTINGS_FILE;
/// Room for thousands of files; each takes a few hundred bytes.
const MAX_FILE_SIZE = 4 * 1024 * 1024;

/// How a file's last copy went.
pub const State = enum {
    copied,
    /// Not tried again until the source changes, or the user asks.
    failed,
    /// Asked for while the file was in use, so it's still to come, even from a rule that isn't automatic.
    asked_for,
};

pub const Copied = struct {
    state: State,
    /// The source's when it was copied; null before the first copy.
    fingerprint: ?Fingerprint = null,
    /// As dated_backup.Stamp.order gives it; 0 before the first copy.
    copied_at: u64 = 0,

    /// Whether a rule whose source now holds `current` still owes the file a copy.
    pub fn isDue(self: Copied, current: Fingerprint, is_automatic: bool) bool {
        if (self.state == .asked_for) return true;
        if (!is_automatic) return false;
        return if (self.fingerprint) |copied| !std.mem.eql(u8, &copied, &current) else true;
    }

    /// isDue for a file that may never have had a copy.
    pub fn isDueFor(self: ?Copied, current: Fingerprint, is_automatic: bool) bool {
        return if (self) |copied| copied.isDue(current, is_automatic) else is_automatic;
    }
};

/// A file as it was, so an unchanged one needn't be read again.
pub const FileStamp = struct {
    /// In nanoseconds since 1970.
    modified_at: i64,
    size: u64,
};

/// What a source held when it was last safely read.
pub const Seen = struct {
    stamp: FileStamp,
    fingerprint: Fingerprint,
};

/// The window layout a source's file held when it was last looked at.
pub const HeldLayout = struct {
    /// The monitor setup it was made on.
    setup: SetupId,
    fingerprint: Fingerprint,
};

/// The maps as saved.
const Saved = struct {
    copied: std.json.ArrayHashMap(SavedCopy) = .{},
    sources: std.json.ArrayHashMap(SavedSource) = .{},
    layouts: std.json.ArrayHashMap(SavedLayout) = .{},
};

const SavedCopy = struct {
    state: State,
    /// In hex; empty before the first copy.
    fingerprint: []const u8 = "",
    copied_at: u64 = 0,
};

const SavedSource = struct {
    modified_at: i64,
    size: u64,
    fingerprint: []const u8,
};

const SavedLayout = struct {
    setup: SetupId,
    fingerprint: []const u8,
};

pub const Memory = struct {
    /// Holds the maps and their keys.
    arena: std.mem.Allocator,
    /// By the files' paths.
    copied: std.array_hash_map.String(Copied) = .empty,
    /// By the files' paths.
    sources: std.array_hash_map.String(Seen) = .empty,
    /// By setup_layouts.sourceKey; only of sources whose layouts are kept per monitor setup.
    layouts: std.array_hash_map.String(HeldLayout) = .empty,
    has_changed: bool = false,

    /// Empty if the file is missing or unreadable, so automatic rules copy again.
    pub fn load(arena: std.mem.Allocator, io: std.Io) Memory {
        const content = std.Io.Dir.cwd().readFileAlloc(io, FILE_NAME, arena, .limited(MAX_FILE_SIZE)) catch |err| {
            if (err != error.FileNotFound) slog.warn("Failed to read '{s}': {}", .{ FILE_NAME, err });
            return .{ .arena = arena };
        };
        return parse(arena, content) catch |err| {
            slog.warn("Failed to parse '{s}': {}", .{ FILE_NAME, err });
            return .{ .arena = arena };
        };
    }

    /// Only if something changed; logs its own failure.
    pub fn save(self: *Memory, io: std.Io) void {
        if (!self.has_changed) return;
        const json = self.toJson() catch |err| {
            slog.err("Failed to save '{s}': {}", .{ FILE_NAME, err });
            return;
        };
        atomic_file.write(self.arena, io, FILE_NAME, json) catch return;
        self.has_changed = false;
    }

    /// `path` must outlive the arena's next reset.
    pub fn setCopied(self: *Memory, path: []const u8, copied: Copied) !void {
        try self.copied.put(self.arena, path, copied);
        self.has_changed = true;
    }

    /// `path` must outlive the arena's next reset.
    pub fn setSource(self: *Memory, path: []const u8, seen: Seen) !void {
        try self.sources.put(self.arena, path, seen);
        self.has_changed = true;
    }

    /// `key` must outlive the arena's next reset.
    pub fn setLayout(self: *Memory, key: []const u8, held: HeldLayout) !void {
        try self.layouts.put(self.arena, key, held);
        self.has_changed = true;
    }

    /// So what the source's file holds next counts as made on the monitors connected then.
    pub fn forgetLayout(self: *Memory, key: []const u8) void {
        if (self.layouts.swapRemove(key)) self.has_changed = true;
    }

    /// Still to come with its state as asked_for, keeping what's known of its last copy.
    pub fn ask(self: *Memory, path: []const u8) !void {
        var copied: Copied = self.copied.get(path) orelse .{ .state = .asked_for };
        copied.state = .asked_for;
        try self.setCopied(path, copied);
    }

    /// Drops what was asked for but no rule covers any more; `covered` holds the paths they do.
    pub fn forgetUncovered(self: *Memory, covered: *const std.array_hash_map.String(void)) void {
        var index = self.copied.count();
        while (index > 0) {
            index -= 1;
            const copied = &self.copied.values()[index];
            if (copied.state != .asked_for or covered.contains(self.copied.keys()[index])) continue;
            self.has_changed = true;
            if (copied.fingerprint == null) self.copied.swapRemoveAt(index) else copied.state = .copied;
        }
    }

    fn parse(arena: std.mem.Allocator, content: []const u8) !Memory {
        const saved = try std.json.parseFromSliceLeaky(Saved, arena, content, .{ .ignore_unknown_fields = true });
        var self: Memory = .{ .arena = arena };
        for (saved.copied.map.keys(), saved.copied.map.values()) |path, copied| {
            const fingerprint = if (copied.fingerprint.len == 0) null else try parseFingerprint(copied.fingerprint);
            try self.copied.put(arena, path, .{ .state = copied.state, .fingerprint = fingerprint, .copied_at = copied.copied_at });
        }
        for (saved.sources.map.keys(), saved.sources.map.values()) |path, source| {
            try self.sources.put(arena, path, .{ .stamp = .{ .modified_at = source.modified_at, .size = source.size }, .fingerprint = try parseFingerprint(source.fingerprint) });
        }
        for (saved.layouts.map.keys(), saved.layouts.map.values()) |key, held| {
            try self.layouts.put(arena, key, .{ .setup = held.setup, .fingerprint = try parseFingerprint(held.fingerprint) });
        }
        return self;
    }

    fn toJson(self: *const Memory) ![]u8 {
        var saved: Saved = .{};
        for (self.copied.keys(), self.copied.values()) |path, copied| {
            const fingerprint = if (copied.fingerprint) |known| try hexOf(self.arena, known) else "";
            try saved.copied.map.put(self.arena, path, .{ .state = copied.state, .fingerprint = fingerprint, .copied_at = copied.copied_at });
        }
        for (self.sources.keys(), self.sources.values()) |path, seen| {
            try saved.sources.map.put(self.arena, path, .{ .modified_at = seen.stamp.modified_at, .size = seen.stamp.size, .fingerprint = try hexOf(self.arena, seen.fingerprint) });
        }
        for (self.layouts.keys(), self.layouts.values()) |key, held| {
            try saved.layouts.map.put(self.arena, key, .{ .setup = held.setup, .fingerprint = try hexOf(self.arena, held.fingerprint) });
        }
        return std.json.Stringify.valueAlloc(self.arena, saved, .{ .whitespace = .indent_2 });
    }
};

fn hexOf(arena: std.mem.Allocator, fingerprint: Fingerprint) ![]const u8 {
    const hex = std.fmt.bytesToHex(fingerprint, .lower);
    return arena.dupe(u8, &hex);
}

fn parseFingerprint(hex: []const u8) !Fingerprint {
    var fingerprint: Fingerprint = undefined;
    const bytes = try std.fmt.hexToBytes(&fingerprint, hex);
    if (bytes.len != fingerprint.len) return error.InvalidFingerprint;
    return fingerprint;
}

const testing = std.testing;

fn testFingerprint(byte: u8) Fingerprint {
    return @splat(byte);
}

test "an automatic rule owes a copy only once its source has changed since" {
    const copied: Copied = .{ .state = .copied, .fingerprint = testFingerprint(1), .copied_at = 20261201143005 };
    try testing.expect(!copied.isDue(testFingerprint(1), true));
    try testing.expect(copied.isDue(testFingerprint(2), true));
    try testing.expect(!copied.isDue(testFingerprint(2), false));
    try testing.expect(Copied.isDueFor(null, testFingerprint(1), true));
    try testing.expect(!Copied.isDueFor(null, testFingerprint(1), false));
}

test "a failed copy waits for the source to change, and one asked for doesn't" {
    const failed: Copied = .{ .state = .failed, .fingerprint = testFingerprint(1) };
    try testing.expect(!failed.isDue(testFingerprint(1), true));
    try testing.expect(failed.isDue(testFingerprint(2), true));
    const asked_for: Copied = .{ .state = .asked_for, .fingerprint = testFingerprint(1) };
    try testing.expect(asked_for.isDue(testFingerprint(1), false));
}

test "what's remembered is written and read back" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var memory: Memory = .{ .arena = arena };
    try memory.setCopied("C:\\EVE\\core_char_1.dat", .{ .state = .copied, .fingerprint = testFingerprint(7), .copied_at = 20261201143005 });
    try memory.ask("core_char_2.dat");
    try memory.setSource("core_char_3.dat", .{ .stamp = .{ .modified_at = -5, .size = 9 }, .fingerprint = testFingerprint(8) });
    try memory.setLayout("tranquility-3", .{ .setup = .{ .value = 0xAB }, .fingerprint = testFingerprint(9) });

    const read_back: Memory = try .parse(arena, try memory.toJson());
    try testing.expectEqualDeep(memory.copied.get("C:\\EVE\\core_char_1.dat"), read_back.copied.get("C:\\EVE\\core_char_1.dat"));
    try testing.expectEqual(null, read_back.copied.get("core_char_2.dat").?.fingerprint);
    try testing.expectEqualDeep(memory.sources.get("core_char_3.dat"), read_back.sources.get("core_char_3.dat"));
    try testing.expectEqualDeep(memory.layouts.get("tranquility-3"), read_back.layouts.get("tranquility-3"));
}

test "what was asked for is dropped once no rule covers it" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var memory: Memory = .{ .arena = arena };
    try memory.setCopied("copied before", .{ .state = .copied, .fingerprint = testFingerprint(1) });
    for ([_][]const u8{ "copied before", "never copied", "still covered" }) |path| try memory.ask(path);
    var covered: std.array_hash_map.String(void) = .empty;
    try covered.put(arena, "still covered", {});
    memory.forgetUncovered(&covered);
    try testing.expectEqual(.copied, memory.copied.get("copied before").?.state);
    try testing.expectEqual(null, memory.copied.get("never copied"));
    try testing.expectEqual(.asked_for, memory.copied.get("still covered").?.state);
}

test "a damaged fingerprint is an error" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    try testing.expectError(error.InvalidFingerprint, Memory.parse(arena.allocator(), "{\"copied\":{\"a\":{\"state\":\"copied\",\"fingerprint\":\"0a\"}}}"));
}
