//! Sovereignty campaigns: which systems have a sov timer, when it starts and how its scores stand, parsed from ESI's reply; no I/O.
const std = @import("std");
const universe = @import("universe.zig");
const time = @import("../util/time.zig");
const log = @import("../log.zig");

const ConstellationIndex = universe.ConstellationIndex;
const SystemIndex = universe.SystemIndex;
const slog = log.Scoped("map");

/// Well past the hundred or so ESI lists at a busy time; any beyond it go unshown.
pub const MAX_CAMPAIGNS = 256;

pub const Kind = enum {
    ihub_defense,
    tcu_defense,
    station_defense,
    station_freeport,
    /// One ESI added after this was written.
    other,
};

const Row = struct {
    solar_system_id: u32,
    event_type: []const u8,
    start_time: []const u8,
    defender_id: ?u32 = null,
    defender_score: ?f32 = null,
    attackers_score: ?f32 = null,
};

pub const Campaign = struct {
    system: SystemIndex,
    kind: Kind,
    /// An alliance's ID; 0 when ESI names none.
    defender_id: u32,
    defender_percent: u8,
    attackers_percent: u8,
    /// Seconds since 1970, UTC.
    start_seconds: i64,

    pub fn hasStarted(self: *const Campaign, now_seconds: i64) bool {
        return now_seconds >= self.start_seconds;
    }
};

/// A constellation with a sov timer, whose command nodes spawn anywhere in it.
pub const Contested = struct {
    constellation: ConstellationIndex,
    /// True once any of its timers has.
    has_started: bool,
};

pub const Campaigns = struct {
    campaigns: [MAX_CAMPAIGNS]Campaign = undefined,
    count: usize = 0,

    /// `body` is /sovereignty/campaigns/'s reply; a campaign with an unreadable start, or in a system with no gates, is skipped.
    pub fn parse(allocator: std.mem.Allocator, body: []const u8) !Campaigns {
        var arena: std.heap.ArenaAllocator = .init(allocator);
        defer arena.deinit();
        const rows = try std.json.parseFromSliceLeaky([]const Row, arena.allocator(), body, .{ .ignore_unknown_fields = true, .allocate = .alloc_always });

        var parsed: Campaigns = .{};
        for (rows) |row| {
            if (parsed.count == MAX_CAMPAIGNS) break;
            const system = universe.findSystemById(row.solar_system_id) orelse continue;
            const start_seconds = parseUtcSeconds(row.start_time) catch |err| {
                slog.warn("Failed to read a sov campaign's start '{s}': {}", .{ row.start_time, err });
                continue;
            };
            parsed.campaigns[parsed.count] = .{
                .system = system,
                .kind = std.meta.stringToEnum(Kind, row.event_type) orelse .other,
                .defender_id = row.defender_id orelse 0,
                .defender_percent = percentOf(row.defender_score orelse 0),
                .attackers_percent = percentOf(row.attackers_score orelse 0),
                .start_seconds = start_seconds,
            };
            parsed.count += 1;
        }
        return parsed;
    }

    pub fn slice(self: *const Campaigns) []const Campaign {
        return self.campaigns[0..self.count];
    }

    /// Each campaign's constellation once, searched linearly as there are few; `buffer` holds what's returned.
    pub fn contestedConstellations(self: *const Campaigns, now_seconds: i64, buffer: *[MAX_CAMPAIGNS]Contested) []const Contested {
        var count: usize = 0;
        next: for (self.slice()) |*campaign| {
            const constellation = universe.systemInfo(campaign.system).constellation;
            const has_started = campaign.hasStarted(now_seconds);
            for (buffer[0..count]) |*contested| {
                if (contested.constellation != constellation) continue;
                contested.has_started = contested.has_started or has_started;
                continue :next;
            }
            buffer[count] = .{ .constellation = constellation, .has_started = has_started };
            count += 1;
        }
        return buffer[0..count];
    }

    /// The soonest to start, or the one running, of those in `system`.
    pub fn soonestIn(self: *const Campaigns, system: SystemIndex) ?*const Campaign {
        var soonest: ?*const Campaign = null;
        for (self.slice()) |*campaign| {
            if (campaign.system != system) continue;
            if (soonest == null or campaign.start_seconds < soonest.?.start_seconds) soonest = campaign;
        }
        return soonest;
    }
};

/// "2026-11-09T22:54:09Z", as ESI writes times, to seconds since 1970.
pub fn parseUtcSeconds(text: []const u8) !i64 {
    if (text.len < 19 or text[4] != '-' or text[7] != '-' or text[10] != 'T' or text[13] != ':' or text[16] != ':') return error.InvalidTimestamp;
    const year = try std.fmt.parseInt(i64, text[0..4], 10);
    const month = try std.fmt.parseInt(i64, text[5..7], 10);
    const day = try std.fmt.parseInt(i64, text[8..10], 10);
    const hour = try std.fmt.parseInt(i64, text[11..13], 10);
    const minute = try std.fmt.parseInt(i64, text[14..16], 10);
    const second = try std.fmt.parseInt(i64, text[17..19], 10);
    if (month < 1 or month > 12 or day < 1 or day > 31 or hour > 23 or minute > 59 or second > 60) return error.InvalidTimestamp;
    return time.unixSeconds(.{ .year = year, .month = month, .day = day, .hour = hour, .minute = minute, .second = second });
}

/// ESI gives scores from 0 to 1.
fn percentOf(score: f32) u8 {
    return @intFromFloat(@round(std.math.clamp(score, 0, 1) * 100));
}

const testing = std.testing;

const REPLY =
    \\[{"attackers_score":0.4,"campaign_id":112477,"constellation_id":20000155,"defender_id":99013045,"defender_score":0.6,"event_type":"ihub_defense","solar_system_id":30001057,"start_time":"2026-11-09T22:54:09Z","structure_id":1051368520655},
    \\{"campaign_id":1,"constellation_id":1,"event_type":"station_freeport","solar_system_id":30001057,"start_time":"2026-11-09T20:00:00Z","structure_id":2},
    \\{"campaign_id":2,"constellation_id":1,"event_type":"ihub_defense","solar_system_id":31000005,"start_time":"2026-11-09T20:00:00Z","structure_id":3},
    \\{"campaign_id":3,"constellation_id":1,"event_type":"ihub_defense","solar_system_id":30005151,"start_time":"soon","structure_id":4}]
;
const SYSTEM_ID = 30001057;

test "parse reads each campaign's system, kind, defender, scores and start" {
    const parsed: Campaigns = try .parse(testing.allocator, REPLY);
    try testing.expectEqual(2, parsed.count);
    const campaign = parsed.campaigns[0];
    try testing.expectEqual(universe.findSystemById(SYSTEM_ID).?, campaign.system);
    try testing.expectEqual(Kind.ihub_defense, campaign.kind);
    try testing.expectEqual(99013045, campaign.defender_id);
    try testing.expectEqual(60, campaign.defender_percent);
    try testing.expectEqual(40, campaign.attackers_percent);
    try testing.expectEqual(try parseUtcSeconds("2026-11-09T22:54:09Z"), campaign.start_seconds);
    try testing.expectEqual(0, parsed.campaigns[1].defender_id);
}

test "soonestIn picks the campaign starting first in a system" {
    const parsed: Campaigns = try .parse(testing.allocator, REPLY);
    try testing.expectEqual(Kind.station_freeport, parsed.soonestIn(universe.findSystemById(SYSTEM_ID).?).?.kind);
    try testing.expect(parsed.soonestIn(universe.findSystem("Jita").?) == null);
}

test "contestedConstellations lists a constellation once, started if any of its timers has" {
    const reply =
        \\[{"event_type":"ihub_defense","solar_system_id":30001057,"start_time":"2026-11-09T22:00:00Z"},
        \\{"event_type":"tcu_defense","solar_system_id":30000142,"start_time":"2026-11-09T21:00:00Z"},
        \\{"event_type":"station_freeport","solar_system_id":30001057,"start_time":"2026-11-09T20:00:00Z"}]
    ;
    const parsed: Campaigns = try .parse(testing.allocator, reply);
    var buffer: [MAX_CAMPAIGNS]Contested = undefined;
    const contested = parsed.contestedConstellations(try parseUtcSeconds("2026-11-09T20:30:00Z"), &buffer);
    try testing.expectEqual(2, contested.len);
    try testing.expectEqual(universe.systemInfo(universe.findSystemById(SYSTEM_ID).?).constellation, contested[0].constellation);
    try testing.expect(contested[0].has_started);
    try testing.expectEqualStrings("Kimotoro", universe.constellationName(contested[1].constellation));
    try testing.expect(!contested[1].has_started);
}

test "parse fails on a malformed reply" {
    try testing.expectError(error.SyntaxError, Campaigns.parse(testing.allocator, "[{not json"));
}

test "parseUtcSeconds reads ESI's times" {
    try testing.expectEqual(0, try parseUtcSeconds("1970-01-01T00:00:00Z"));
    try testing.expectEqual(951782400, try parseUtcSeconds("2000-02-29T00:00:00Z"));
    try testing.expectEqual(1794264849, try parseUtcSeconds("2026-11-09T22:54:09Z"));
    try testing.expectError(error.InvalidTimestamp, parseUtcSeconds("2026-11-09 22:54"));
}
