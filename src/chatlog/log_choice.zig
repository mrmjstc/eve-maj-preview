//! Which of a folder's logs a character's follow picks: the newest few to read headers from, and the newest log of each channel; no I/O.
const std = @import("std");

pub const ChannelLog = struct {
    /// Owned; freed in deinit.
    channel: []const u8,
    /// Owned; freed in deinit.
    path: []const u8,
    timestamp: u64,

    pub fn deinit(self: *const ChannelLog, allocator: std.mem.Allocator) void {
        allocator.free(self.channel);
        allocator.free(self.path);
    }
};

/// The newest `capacity` names offered, newest first, so a huge folder is never sorted or opened wholesale.
pub fn NewestNames(comptime capacity: usize) type {
    return struct {
        candidates: [capacity]Candidate = undefined,
        count: usize = 0,

        const Self = @This();

        pub const Candidate = struct {
            timestamp: u64,
            /// Owned; freed in deinit.
            name: []u8,
        };

        pub fn deinit(self: *Self, allocator: std.mem.Allocator) void {
            for (self.items()) |candidate| allocator.free(candidate.name);
            self.count = 0;
        }

        /// Whether a name with `timestamp` would be kept, so one that wouldn't isn't copied.
        pub fn wants(self: *const Self, timestamp: u64) bool {
            return self.count < capacity or timestamp > self.candidates[capacity - 1].timestamp;
        }

        /// Copies `name` in, dropping the oldest when full; does nothing unless `wants(timestamp)`.
        pub fn offer(self: *Self, allocator: std.mem.Allocator, timestamp: u64, name: []const u8) !void {
            if (!self.wants(timestamp)) return;
            const owned = try allocator.dupe(u8, name);
            if (self.count == capacity) {
                self.count -= 1;
                allocator.free(self.candidates[self.count].name);
            }
            var i = self.count;
            while (i > 0 and self.candidates[i - 1].timestamp < timestamp) : (i -= 1) self.candidates[i] = self.candidates[i - 1];
            self.candidates[i] = .{ .timestamp = timestamp, .name = owned };
            self.count += 1;
        }

        pub fn items(self: *const Self) []const Candidate {
            return self.candidates[0..self.count];
        }
    };
}

/// Keeps `name` in `dir` as its channel's log unless one as new is kept; searched linearly, as there are a few dozen channels at most.
pub fn keepNewest(allocator: std.mem.Allocator, logs: *std.ArrayList(ChannelLog), dir: []const u8, channel: []const u8, timestamp: u64, name: []const u8) !void {
    for (logs.items) |*kept| {
        if (!std.mem.eql(u8, kept.channel, channel)) continue;
        if (timestamp <= kept.timestamp) return;
        const path = try std.Io.Dir.path.join(allocator, &.{ dir, name });
        allocator.free(kept.path);
        kept.path = path;
        kept.timestamp = timestamp;
        return;
    }

    const path = try std.Io.Dir.path.join(allocator, &.{ dir, name });
    errdefer allocator.free(path);
    const owned_channel = try allocator.dupe(u8, channel);
    errdefer allocator.free(owned_channel);
    try logs.append(allocator, .{ .channel = owned_channel, .path = path, .timestamp = timestamp });
}

const testing = std.testing;

fn freeLogs(logs: *std.ArrayList(ChannelLog)) void {
    for (logs.items) |*channel_log| channel_log.deinit(testing.allocator);
    logs.deinit(testing.allocator);
}

test "newest names keep the newest few, newest first, whatever order they come in" {
    var newest: NewestNames(3) = .{};
    defer newest.deinit(testing.allocator);
    const offered = [_]struct { u64, []const u8 }{ .{ 20, "b" }, .{ 50, "e" }, .{ 10, "a" }, .{ 40, "d" }, .{ 30, "c" } };
    for (offered) |entry| try newest.offer(testing.allocator, entry[0], entry[1]);

    const expected = [_][]const u8{ "e", "d", "c" };
    try testing.expectEqual(expected.len, newest.items().len);
    for (expected, newest.items()) |name, candidate| try testing.expectEqualStrings(name, candidate.name);
}

test "full newest names don't want a name older than all they hold" {
    var newest: NewestNames(2) = .{};
    defer newest.deinit(testing.allocator);
    try newest.offer(testing.allocator, 20, "b");
    try testing.expect(newest.wants(5));
    try newest.offer(testing.allocator, 30, "c");
    try testing.expect(!newest.wants(20));
    try testing.expect(newest.wants(25));
}

test "a name as new as the oldest kept one doesn't push it out" {
    var newest: NewestNames(1) = .{};
    defer newest.deinit(testing.allocator);
    try newest.offer(testing.allocator, 20, "first");
    try newest.offer(testing.allocator, 20, "second");
    try testing.expectEqualStrings("first", newest.items()[0].name);
}

test "keepNewest keeps only each channel's newest log" {
    var logs: std.ArrayList(ChannelLog) = .empty;
    defer freeLogs(&logs);
    try keepNewest(testing.allocator, &logs, "logs", "Corp", 20, "Corp_20.txt");
    try keepNewest(testing.allocator, &logs, "logs", "Fleet", 10, "Fleet_10.txt");
    try keepNewest(testing.allocator, &logs, "logs", "Corp", 30, "Corp_30.txt");
    try keepNewest(testing.allocator, &logs, "logs", "Corp", 25, "Corp_25.txt");

    try testing.expectEqual(@as(usize, 2), logs.items.len);
    try testing.expectEqualStrings("Corp", logs.items[0].channel);
    try testing.expectEqual(@as(u64, 30), logs.items[0].timestamp);
    try testing.expect(std.mem.endsWith(u8, logs.items[0].path, "Corp_30.txt"));
    try testing.expectEqualStrings("Fleet", logs.items[1].channel);
}

test "keepNewest frees what it built when it can't keep a log" {
    var failing: testing.FailingAllocator = .init(testing.allocator, .{ .fail_index = 1 });
    var logs: std.ArrayList(ChannelLog) = .empty;
    defer logs.deinit(failing.allocator());
    try testing.expectError(error.OutOfMemory, keepNewest(failing.allocator(), &logs, "logs", "Corp", 20, "Corp_20.txt"));
    try testing.expectEqual(@as(usize, 0), logs.items.len);
}
