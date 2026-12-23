//! Each character's EVE character ID, learned from its log file names and cached in character_ids.json so later lookups skip reading log headers.
const std = @import("std");
const atomic_file = @import("../platform/atomic_file.zig");
const files = @import("../config/files.zig");
const log = @import("../log.zig");

const slog = log.Scoped("chatlog");

/// Written only by this module.
const FILE_NAME = files.CHARACTER_IDS_FILE;

pub const CharacterIds = struct {
    allocator: std.mem.Allocator,
    /// Set by load and never changed, so both threads read it unlocked.
    io: std.Io,
    /// Guarded by mutex; the chatlog worker adds to it while the config window reads it for portraits.
    map: std.StringHashMapUnmanaged([]const u8) = .empty,
    mutex: std.Io.Mutex = .init,

    /// Starts empty if the file is missing or unreadable; the monitor learns the IDs again as it needs them.
    pub fn load(allocator: std.mem.Allocator, io: std.Io) CharacterIds {
        var ids: CharacterIds = .{ .allocator = allocator, .io = io };
        const content = std.Io.Dir.cwd().readFileAlloc(io, FILE_NAME, allocator, .limited(files.MAX_CONFIG_FILE_SIZE)) catch |err| {
            if (err != error.FileNotFound) slog.warn("Failed to read '{s}': {}", .{ FILE_NAME, err });
            return ids;
        };
        defer allocator.free(content);

        const parsed = std.json.parseFromSlice(std.json.ArrayHashMap([]const u8), allocator, content, .{}) catch |err| {
            slog.warn("Failed to parse '{s}': {}", .{ FILE_NAME, err });
            return ids;
        };
        defer parsed.deinit();
        var it = parsed.value.map.iterator();
        while (it.next()) |entry| {
            ids.putOwned(entry.key_ptr.*, entry.value_ptr.*) catch |err| {
                slog.warn("Failed to load character ID for '{s}': {}", .{ entry.key_ptr.*, err });
                return ids;
            };
        }
        return ids;
    }

    pub fn deinit(self: *CharacterIds) void {
        var it = self.map.iterator();
        while (it.next()) |entry| {
            self.allocator.free(entry.key_ptr.*);
            self.allocator.free(entry.value_ptr.*);
        }
        self.map.deinit(self.allocator);
    }

    /// Caller holds mutex, or no other thread has the ids yet.
    fn putOwned(self: *CharacterIds, name: []const u8, id: []const u8) !void {
        log.hideName(.character, name);
        log.hideName(.character_id, id);
        const name_copy = try self.allocator.dupe(u8, name);
        errdefer self.allocator.free(name_copy);
        const id_copy = try self.allocator.dupe(u8, id);
        errdefer self.allocator.free(id_copy);
        const entry = try self.map.getOrPut(self.allocator, name_copy);
        // The map keeps the key it holds, so the new copy goes instead.
        if (entry.found_existing) {
            self.allocator.free(name_copy);
            self.allocator.free(entry.value_ptr.*);
        }
        entry.value_ptr.* = id_copy;
    }

    pub fn contains(self: *CharacterIds, name: []const u8) !bool {
        try self.mutex.lock(self.io);
        defer self.mutex.unlock(self.io);
        return self.map.contains(name);
    }

    /// Caller owns the result.
    pub fn get(self: *CharacterIds, allocator: std.mem.Allocator, name: []const u8) !?[]const u8 {
        try self.mutex.lock(self.io);
        defer self.mutex.unlock(self.io);
        const id = self.map.get(name) orelse return null;
        return try allocator.dupe(u8, id);
    }

    /// get for a name typed by hand: ignoring case and spaces at either end, as EVE has no two names that differ only by those.
    pub fn findTyped(self: *CharacterIds, allocator: std.mem.Allocator, name: []const u8) !?[]const u8 {
        const trimmed = std.mem.trim(u8, name, " ");
        if (try self.get(allocator, trimmed)) |id| return id;
        try self.mutex.lock(self.io);
        defer self.mutex.unlock(self.io);
        var it = self.map.iterator();
        while (it.next()) |entry| {
            if (std.ascii.eqlIgnoreCase(entry.key_ptr.*, trimmed)) return try allocator.dupe(u8, entry.value_ptr.*);
        }
        return null;
    }

    /// Either name of a renamed character; caller owns the result.
    pub fn nameOf(self: *CharacterIds, allocator: std.mem.Allocator, id: []const u8) !?[]const u8 {
        try self.mutex.lock(self.io);
        defer self.mutex.unlock(self.io);
        var it = self.map.iterator();
        while (it.next()) |entry| {
            if (std.mem.eql(u8, entry.value_ptr.*, id)) return try allocator.dupe(u8, entry.key_ptr.*);
        }
        return null;
    }

    /// Saves the file when `id` is new for `name`.
    pub fn put(self: *CharacterIds, name: []const u8, id: []const u8) !void {
        const json = blk: {
            try self.mutex.lock(self.io);
            defer self.mutex.unlock(self.io);
            if (self.map.get(name)) |existing| {
                if (std.mem.eql(u8, existing, id)) return;
            }
            try self.putOwned(name, id);
            break :blk try self.toJson(self.allocator);
        };
        defer self.allocator.free(json);
        slog.info("Cached character ID: {s} -> {s}", .{ name, id });
        try atomic_file.write(self.allocator, self.io, FILE_NAME, json);
    }

    /// `{name: id}`.
    pub fn write(self: *CharacterIds, json_writer: *std.json.Stringify) !void {
        try self.mutex.lock(self.io);
        defer self.mutex.unlock(self.io);
        try writeMap(&self.map, json_writer);
    }

    /// Caller holds mutex.
    fn toJson(self: *const CharacterIds, allocator: std.mem.Allocator) ![]u8 {
        var out: std.Io.Writer.Allocating = .init(allocator);
        errdefer out.deinit();
        var json_writer: std.json.Stringify = .{ .writer = &out.writer, .options = .{ .whitespace = .indent_2 } };
        try writeMap(&self.map, &json_writer);
        return out.toOwnedSlice();
    }
};

fn writeMap(map: *const std.StringHashMapUnmanaged([]const u8), json_writer: *std.json.Stringify) !void {
    try json_writer.beginObject();
    var it = map.iterator();
    while (it.next()) |entry| {
        try json_writer.objectField(entry.key_ptr.*);
        try json_writer.write(entry.value_ptr.*);
    }
    try json_writer.endObject();
}

const testing = std.testing;

fn testIds() CharacterIds {
    return .{ .allocator = testing.allocator, .io = testing.io };
}

test "a character's newer ID replaces its old one" {
    var ids = testIds();
    defer ids.deinit();
    try ids.putOwned("Pilot One", "90000001");
    try ids.putOwned("Pilot One", "90000002");
    const id = (try ids.get(testing.allocator, "Pilot One")).?;
    defer testing.allocator.free(id);
    try testing.expectEqualStrings("90000002", id);
    try testing.expectEqual(1, ids.map.count());
}

test "an unknown character has no ID" {
    var ids = testIds();
    defer ids.deinit();
    try ids.putOwned("Pilot One", "90000001");
    try testing.expect(try ids.contains("Pilot One"));
    try testing.expect(!try ids.contains("Pilot Two"));
    try testing.expect(try ids.get(testing.allocator, "Pilot Two") == null);
}

test "a name typed by hand is found whatever its case and spaces" {
    var ids = testIds();
    defer ids.deinit();
    try ids.putOwned("Pilot One", "90000001");
    const id = (try ids.findTyped(testing.allocator, " pilot ONE ")).?;
    defer testing.allocator.free(id);
    try testing.expectEqualStrings("90000001", id);
    try testing.expectEqual(null, try ids.findTyped(testing.allocator, "Pilot Two"));
}

test "a character is found by its ID" {
    var ids = testIds();
    defer ids.deinit();
    try ids.putOwned("Pilot One", "90000001");
    const name = (try ids.nameOf(testing.allocator, "90000001")).?;
    defer testing.allocator.free(name);
    try testing.expectEqualStrings("Pilot One", name);
    try testing.expectEqual(null, try ids.nameOf(testing.allocator, "90000002"));
}

test "the IDs are written as one object of names to IDs" {
    var ids = testIds();
    defer ids.deinit();
    try ids.putOwned("Pilot One", "90000001");
    const json = try ids.toJson(testing.allocator);
    defer testing.allocator.free(json);
    try testing.expectEqualStrings("{\n  \"Pilot One\": \"90000001\"\n}", json);
}
