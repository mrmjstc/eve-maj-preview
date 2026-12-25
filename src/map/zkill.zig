//! zKillboard's live kills: parsing its R2Z2 files, and the recent kills the map shows with the names they need; no I/O.
const std = @import("std");
const universe = @import("universe.zig");
const campaigns = @import("campaigns.zig");
const fixed_text = @import("../util/fixed_text.zig");

const FixedText = fixed_text.FixedText;
const SystemIndex = universe.SystemIndex;

/// Past an hour of New Eden's kills at a busy time; the oldest go first once full, whatever the lifetime.
pub const MAX_KILLS = 4096;
/// Past this, the names no kill in the ring uses are dropped; each kill uses at most two.
pub const MAX_NAMES = 4 * MAX_KILLS;
pub const KILL_URL_FORMAT = "https://zkillboard.com/kill/{d}/";

pub const Kill = struct {
    id: u64,
    system: SystemIndex,
    /// Seconds since 1970, UTC, as the killmail gives it.
    time_seconds: i64,
    /// When it arrived, in ms since boot, for its ripple.
    seen_ms: u64 = 0,
    ship_type_id: u32,
    /// The victim's alliance, else its corporation; 0 for neither.
    victim_id: u32,
    value_isk: f64,
};

const SequenceAnswer = struct { sequence: u64 = 0 };
const ErrorAnswer = struct { @"error": []const u8 = "" };
const VictimRow = struct { ship_type_id: u32 = 0, alliance_id: ?u32 = null, corporation_id: ?u32 = null };
const EsiRow = struct { killmail_id: u64 = 0, solar_system_id: u32 = 0, killmail_time: []const u8 = "", victim: VictimRow = .{} };
const ZkbRow = struct { totalValue: f64 = 0, npc: bool = false };
const KillFile = struct { killmail_id: u64 = 0, esi: EsiRow = .{}, zkb: ZkbRow = .{} };

/// The kills still within their lifetime.
pub const Kills = struct {
    /// Oldest first; holds no memory while empty, freed in deinit.
    ring: std.Deque(Kill) = .empty,
    /// Raised by each change, for the render signature.
    revision: u32 = 0,

    pub fn deinit(self: *Kills, allocator: std.mem.Allocator) void {
        self.ring.deinit(allocator);
    }

    /// Past MAX_KILLS the oldest goes.
    pub fn add(self: *Kills, allocator: std.mem.Allocator, kill: Kill) !void {
        if (self.ring.len == MAX_KILLS) _ = self.ring.popFront();
        try self.ring.pushBack(allocator, kill);
        self.revision +%= 1;
    }

    /// Drops those older than `lifetime_seconds`.
    pub fn prune(self: *Kills, allocator: std.mem.Allocator, now_seconds: i64, lifetime_seconds: i64) void {
        while (self.ring.frontPtr()) |oldest| {
            if (now_seconds - oldest.time_seconds <= lifetime_seconds) return;
            _ = self.ring.popFront();
            self.revision +%= 1;
        }
        self.ring.deinit(allocator);
        self.ring = .empty;
    }

    pub fn count(self: *const Kills) usize {
        return self.ring.len;
    }

    /// `index` 0 is the newest; it must be below `count`.
    pub fn fromNewest(self: *const Kills, index: usize) *const Kill {
        return self.ring.atPtr(self.ring.len - 1 - index);
    }
};

/// Ship types', alliances' and corporations' names, as ESI gives them; main thread only.
pub const Names = struct {
    /// Each value owned; freed in deinit.
    map: std.AutoHashMapUnmanaged(u32, []const u8) = .empty,

    pub fn deinit(self: *Names, allocator: std.mem.Allocator) void {
        var values = self.map.valueIterator();
        while (values.next()) |name| allocator.free(name.*);
        self.map.deinit(allocator);
    }

    /// Takes ownership of `name`, freeing it on failure or when `id` already has one.
    pub fn put(self: *Names, allocator: std.mem.Allocator, id: u32, name: []const u8) !void {
        errdefer allocator.free(name);
        const entry = try self.map.getOrPut(allocator, id);
        if (entry.found_existing) {
            allocator.free(name);
            return;
        }
        entry.value_ptr.* = name;
    }

    /// Borrows from the map; null while unknown.
    pub fn get(self: *const Names, id: u32) ?[]const u8 {
        return self.map.get(id);
    }

    pub fn count(self: *const Names) usize {
        return self.map.count();
    }

    /// Drops the names no kill in `kills` uses; on failure every name stays.
    pub fn retainUsed(self: *Names, allocator: std.mem.Allocator, kills: *const Kills) !void {
        comptime std.debug.assert(MAX_NAMES > 2 * MAX_KILLS);
        var kept: std.AutoHashMapUnmanaged(u32, []const u8) = .empty;
        errdefer kept.deinit(allocator);
        try kept.ensureTotalCapacity(allocator, @intCast(@min(self.map.count(), 2 * kills.count())));
        for (0..kills.count()) |index| {
            const kill = kills.fromNewest(index);
            for ([_]u32{ kill.ship_type_id, kill.victim_id }) |id| {
                if (kept.contains(id)) continue;
                const name = self.map.get(id) orelse continue;
                kept.putAssumeCapacity(id, name);
            }
        }
        var entries = self.map.iterator();
        while (entries.next()) |entry| {
            if (!kept.contains(entry.key_ptr.*)) allocator.free(entry.value_ptr.*);
        }
        self.map.deinit(allocator);
        self.map = kept;
    }
};

/// `body` is sequence.json; the number of the newest file.
pub fn parseSequence(arena: std.mem.Allocator, body: []const u8) !u64 {
    const answer = try std.json.parseFromSliceLeaky(SequenceAnswer, arena, body, .{ .ignore_unknown_fields = true });
    if (answer.sequence == 0) return error.MissingSequence;
    return answer.sequence;
}

/// `body` is a 429's; true when zKillboard has blocked the IP address rather than asking it to slow down.
pub fn isBlocked(arena: std.mem.Allocator, body: []const u8) !bool {
    const answer = try std.json.parseFromSliceLeaky(ErrorAnswer, arena, body, .{ .ignore_unknown_fields = true });
    return std.mem.eql(u8, answer.@"error", "temporarily_blocked");
}

/// `body` is one R2Z2 file; null for a kill only NPCs took part in, or one in wormhole space, which the map hasn't.
pub fn parseKill(arena: std.mem.Allocator, body: []const u8) !?Kill {
    const file = try std.json.parseFromSliceLeaky(KillFile, arena, body, .{ .ignore_unknown_fields = true });
    if (file.zkb.npc) return null;
    const system = universe.findSystemById(file.esi.solar_system_id) orelse return null;
    const victim = file.esi.victim;
    return .{
        .id = if (file.killmail_id != 0) file.killmail_id else file.esi.killmail_id,
        .system = system,
        .time_seconds = try campaigns.parseUtcSeconds(file.esi.killmail_time),
        .ship_type_id = victim.ship_type_id,
        .victim_id = victim.alliance_id orelse victim.corporation_id orelse 0,
        .value_isk = file.zkb.totalValue,
    };
}

/// "1.2B", "120M" or "850K" ISK.
pub fn valueText(isk: f64) FixedText {
    // Rounded before the unit is picked, so 999.6M reads "1.0B" and not "1000M".
    const thousands = @round(isk / 1e3);
    if (thousands < 1000) return .print("{d:.0}K", .{thousands});
    const millions = @round(isk / 1e6);
    if (millions < 1000) return .print("{d:.0}M", .{millions});
    return .print("{d:.1}B", .{isk / 1e9});
}

const testing = std.testing;

const KILL_FILE =
    \\{"killmail_id":139786862,"hash":"98f1","esi":{"attackers":[],"killmail_id":139786862,"killmail_time":"2026-11-09T08:09:50Z","solar_system_id":30000142,"victim":{"alliance_id":1354830081,"character_id":2124818099,"corporation_id":98642382,"damage_taken":496,"items":[],"ship_type_id":11132}},"zkb":{"locationID":50001474,"totalValue":14135.33,"npc":false,"solo":false},"uploaded_at":1794211949,"sequence_id":100463489}
;

/// Names ids 1, 2 and 3, and adds one kill using 1 and 2.
fn nameThreeUseTwo(names: *Names, kills: *Kills) !void {
    for ([_]u32{ 1, 2, 3 }) |id| try names.put(testing.allocator, id, try testing.allocator.dupe(u8, "Name"));
    try kills.add(testing.allocator, .{ .id = 1, .system = .fromInt(0), .time_seconds = 0, .ship_type_id = 1, .victim_id = 2, .value_isk = 0 });
}

test "parseKill reads the system, ship, victim and value" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const kill = (try parseKill(arena.allocator(), KILL_FILE)).?;
    try testing.expectEqual(139786862, kill.id);
    try testing.expectEqual(universe.findSystem("Jita").?, kill.system);
    try testing.expectEqual(try campaigns.parseUtcSeconds("2026-11-09T08:09:50Z"), kill.time_seconds);
    try testing.expectEqual(11132, kill.ship_type_id);
    try testing.expectEqual(1354830081, kill.victim_id);
}

test "parseKill leaves out NPC kills and wormhole space" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    try testing.expect(try parseKill(arena.allocator(), "{\"esi\":{\"solar_system_id\":30000142},\"zkb\":{\"npc\":true}}") == null);
    try testing.expect(try parseKill(arena.allocator(), "{\"esi\":{\"solar_system_id\":31000005},\"zkb\":{\"npc\":false}}") == null);
}

test "parseSequence reads the newest file's number" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    try testing.expectEqual(100463490, try parseSequence(arena.allocator(), "{\"sequence\":100463490}"));
    try testing.expectError(error.MissingSequence, parseSequence(arena.allocator(), "{}"));
}

test "isBlocked tells a temporary block from other errors" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const blocked =
        \\{"error": "temporarily_blocked", "message": "Your IP has been temporarily blocked for excessive 404 responses or sequence.json requests. Please retry in one hour"}
    ;
    try testing.expect(try isBlocked(arena.allocator(), blocked));
    try testing.expect(!try isBlocked(arena.allocator(), "{\"error\": \"too_many_requests\"}"));
    try testing.expect(!try isBlocked(arena.allocator(), "{}"));
}

test "the ring keeps the newest kills, and prune drops those past their lifetime" {
    var kills: Kills = .{};
    defer kills.deinit(testing.allocator);
    for (0..MAX_KILLS + 2) |index| try kills.add(testing.allocator, .{
        .id = index,
        .system = .fromInt(0),
        .time_seconds = @intCast(index),
        .ship_type_id = 0,
        .victim_id = 0,
        .value_isk = 0,
    });
    try testing.expectEqual(MAX_KILLS, kills.count());
    try testing.expectEqual(MAX_KILLS + 1, kills.fromNewest(0).id);
    try testing.expectEqual(2, kills.fromNewest(MAX_KILLS - 1).id);
    kills.prune(testing.allocator, MAX_KILLS + 1, 10);
    try testing.expectEqual(11, kills.count());
    kills.prune(testing.allocator, MAX_KILLS + 100, 10);
    try testing.expectEqual(0, kills.count());
    try testing.expectEqual(0, kills.ring.buffer.len);
}

test "names keep the first given for an id" {
    var names: Names = .{};
    defer names.deinit(testing.allocator);
    try names.put(testing.allocator, 5, try testing.allocator.dupe(u8, "Rifter"));
    try names.put(testing.allocator, 5, try testing.allocator.dupe(u8, "Other"));
    try testing.expectEqualStrings("Rifter", names.get(5).?);
    try testing.expect(names.get(6) == null);
}

test "retainUsed keeps only the names the ring's kills use" {
    var names: Names = .{};
    defer names.deinit(testing.allocator);
    var kills: Kills = .{};
    defer kills.deinit(testing.allocator);
    try nameThreeUseTwo(&names, &kills);

    try names.retainUsed(testing.allocator, &kills);
    try testing.expectEqual(2, names.count());
    try testing.expect(names.get(1) != null and names.get(2) != null);
    try testing.expect(names.get(3) == null);
}

test "retainUsed keeps every name when it can't allocate" {
    var names: Names = .{};
    defer names.deinit(testing.allocator);
    var kills: Kills = .{};
    defer kills.deinit(testing.allocator);
    try nameThreeUseTwo(&names, &kills);
    var failing: testing.FailingAllocator = .init(testing.allocator, .{ .fail_index = 0 });

    try testing.expectError(error.OutOfMemory, names.retainUsed(failing.allocator(), &kills));
    try testing.expectEqual(3, names.count());
}

test "valueText shortens ISK" {
    try testing.expectEqualStrings("1.2B", valueText(1.24e9).slice());
    try testing.expectEqualStrings("120M", valueText(120.4e6).slice());
    try testing.expectEqualStrings("14K", valueText(14135.33).slice());
    try testing.expectEqualStrings("999M", valueText(999.4e6).slice());
    try testing.expectEqualStrings("1.0B", valueText(999.6e6).slice());
    try testing.expectEqualStrings("1M", valueText(999_600).slice());
}
