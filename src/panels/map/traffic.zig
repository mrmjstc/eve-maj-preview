//! The Map Panel's Eve Stars traffic: kills and jumps summed over the picked span, and NPC kills' hour before for the delta; main thread only.
const std = @import("std");
const types = @import("../../config/types.zig");
const activity_mod = @import("../../map/activity.zig");
const activity_feed = @import("../../map/activity_feed.zig");
const stats_mod = @import("../../map/stats.zig");
const universe = @import("../../map/universe.zig");

const Activity = activity_mod.Activity;
const Snapshot = stats_mod.Snapshot;
const TrafficSpan = types.TrafficSpan;

/// Lives as long as the app, like its feed.
pub const Traffic = struct {
    feed: activity_feed.ActivityFeed = .{},
    /// The newest sums for each span, kept so going back to one shows it at once; owned, destroyed in deinit.
    activities: std.EnumArray(TrafficSpan, ?*Activity) = .initFill(null),
    /// Raised by anything shown changing, for the render signature.
    revision: u32 = 0,

    /// Only once the feed's threads have finished.
    pub fn deinit(self: *Traffic) void {
        self.feed.deinit();
        for (&self.activities.values) |*slot| {
            if (slot.*) |activity| activity.destroy();
            slot.* = null;
        }
    }

    pub fn isWaiting(self: *const Traffic) bool {
        return self.feed.isBusy();
    }

    /// Takes any replies, and gives `stats` the hour before for its NPC delta when Eve Stars' last hour matches the one `stats` holds.
    pub fn poll(self: *Traffic, stats: ?*Snapshot) void {
        if (self.feed.takeTotals()) |fresh| {
            const slot = self.activities.getPtr(fresh.span);
            if (slot.*) |old| old.destroy();
            slot.* = fresh;
            self.revision +%= 1;
        }
        const hours = self.feed.takeNpcHours() orelse return;
        defer hours.destroy();
        const snapshot = stats orelse return;
        if (snapshot.applyHourBefore(hours.last_hour, hours.hour_before)) self.revision +%= 1;
    }

    /// Per tick while the map shows `span`'s figures.
    pub fn refreshTotals(self: *Traffic, allocator: std.mem.Allocator, token: []const u8, span: TrafficSpan, now_ms: u64) void {
        self.feed.pollTotals(allocator, token, span, now_ms);
    }

    /// Per tick while NPC delta shows and `stats` hasn't its hour before.
    pub fn refreshNpcHours(self: *Traffic, allocator: std.mem.Allocator, token: []const u8, stats: *const Snapshot, now_ms: u64) void {
        if (!stats.has_kills or stats.has_npc_delta) return;
        self.feed.pollNpcHours(allocator, token, now_ms);
    }

    /// The sums, once they've come for `span`.
    pub fn activityFor(self: *const Traffic, span: TrafficSpan) ?*const Activity {
        return self.activities.get(span);
    }
};

const testing = std.testing;

const JITA_NPC_HOURS = .{
    \\{"kills":{"hours":1,"to":"2026-11-15T10:00:00.000Z"},"systems":[{"id":30000142,"npcKills":40}]}
    ,
    \\{"kills":{"hours":2,"to":"2026-11-15T10:00:00.000Z"},"systems":[{"id":30000142,"npcKills":65}]}
};

fn deliverTotals(traffic: *Traffic, span: TrafficSpan, comptime ship_kills: u32) !void {
    const body = std.fmt.comptimePrint("{{\"kills\":{{\"hours\":1}},\"systems\":[{{\"id\":30000142,\"shipKills\":{d}}}]}}", .{ship_kills});
    const activity = try Activity.create(testing.allocator, span, body);
    if (traffic.feed.totals.deliver(activity)) |replaced| replaced.destroy();
}

fn deliverNpcHours(traffic: *Traffic) !void {
    const hours = (try activity_mod.NpcHours.create(testing.allocator, JITA_NPC_HOURS[0], JITA_NPC_HOURS[1])).?;
    if (traffic.feed.npc_hours.deliver(hours)) |replaced| replaced.destroy();
}

fn jitaIndex() usize {
    return universe.findSystem("Jita").?.toInt();
}

test "new sums replace the old for their span and leave the other spans' kept" {
    var traffic: Traffic = .{};
    defer traffic.deinit();
    try deliverTotals(&traffic, .day, 1);
    traffic.poll(null);
    try deliverTotals(&traffic, .week, 2);
    traffic.poll(null);
    try deliverTotals(&traffic, .day, 3);
    traffic.poll(null);

    try testing.expectEqual(3, traffic.activityFor(.day).?.systems[jitaIndex()].ship_kills);
    try testing.expectEqual(2, traffic.activityFor(.week).?.systems[jitaIndex()].ship_kills);
    try testing.expect(traffic.activityFor(.hour) == null);
    try testing.expectEqual(3, traffic.revision);
}

test "NPC hours give the snapshot its delta when their last hour matches it" {
    var traffic: Traffic = .{};
    defer traffic.deinit();
    var stats: Snapshot = try .init(testing.allocator);
    defer stats.deinit();
    stats.has_kills = true;
    stats.systems[jitaIndex()].npc_kills = 40;

    try deliverNpcHours(&traffic);
    traffic.poll(&stats);
    try testing.expect(stats.has_npc_delta);
    try testing.expectEqual(15, stats.systems[jitaIndex()].npc_delta);
    try testing.expectEqual(1, traffic.revision);
}

test "NPC hours for another hour than the snapshot's are dropped" {
    var traffic: Traffic = .{};
    defer traffic.deinit();
    var stats: Snapshot = try .init(testing.allocator);
    defer stats.deinit();
    stats.has_kills = true;
    stats.systems[jitaIndex()].npc_kills = 41;

    try deliverNpcHours(&traffic);
    traffic.poll(&stats);
    try testing.expect(!stats.has_npc_delta);
    try testing.expectEqual(0, traffic.revision);
}

test "NPC hours with no snapshot to give them to are freed" {
    var traffic: Traffic = .{};
    defer traffic.deinit();
    try deliverNpcHours(&traffic);
    traffic.poll(null);
    try testing.expect(traffic.feed.takeNpcHours() == null);
}
