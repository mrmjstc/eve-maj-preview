//! What the activity trackers last pushed for one client, and whether each reading is shown.
const std = @import("std");

/// Where a character's mining is heading.
pub const MiningTrend = enum {
    /// The lasers mining yield well over their recent average, as after a boost or a laser coming back.
    up,
    steady,
    /// A laser is idle, or every one is overdue.
    down,
};

/// What the log-fed trackers last pushed for one surface; a null rate has too short a span yet (see activity/tracker.zig).
pub const Rates = struct {
    incoming_dps: ?f32 = null,
    outgoing_dps: ?f32 = null,
    mining_rate: ?f32 = null,
    mining_isk_rate: ?f32 = null,
    bounty_isk_rate: ?f32 = null,
    /// Shown only beside a mining rate; null while there's too little to go by.
    mining_trend: ?MiningTrend = null,

    /// Whether the tracker has reported, so its first report counts as a change.
    has_dps: bool = false,
    has_mining: bool = false,
    has_bounty: bool = false,

    /// Null, so hidden, while the rate is still being measured or is zero.
    pub fn shownIncoming(self: *const Rates) ?f32 {
        return shown(self.incoming_dps);
    }

    pub fn shownOutgoing(self: *const Rates) ?f32 {
        return shown(self.outgoing_dps);
    }

    pub fn shownMining(self: *const Rates) ?f32 {
        return shown(self.mining_rate);
    }

    /// Only while the mined volume shows too.
    pub fn shownMiningIsk(self: *const Rates) ?f32 {
        if (self.shownMining() == null) return null;
        return shown(self.mining_isk_rate);
    }

    pub fn shownBounty(self: *const Rates) ?f32 {
        return shown(self.bounty_isk_rate);
    }

    fn shown(rate: ?f32) ?f32 {
        const value = rate orelse return null;
        return if (value > 0) value else null;
    }

    /// This and the other setters return true when a value is first reported or changes.
    pub fn setDps(self: *Rates, incoming: ?f32, outgoing: ?f32) bool {
        const changed = !self.has_dps or self.incoming_dps != incoming or self.outgoing_dps != outgoing;
        self.has_dps = true;
        self.incoming_dps = incoming;
        self.outgoing_dps = outgoing;
        return changed;
    }

    pub fn setMining(self: *Rates, rate: ?f32, isk_rate: ?f32) bool {
        const changed = !self.has_mining or self.mining_rate != rate or self.mining_isk_rate != isk_rate;
        self.has_mining = true;
        self.mining_rate = rate;
        self.mining_isk_rate = isk_rate;
        return changed;
    }

    pub fn setMiningTrend(self: *Rates, trend: ?MiningTrend) bool {
        const changed = self.mining_trend != trend;
        self.mining_trend = trend;
        return changed;
    }

    pub fn setBounty(self: *Rates, isk_rate: ?f32) bool {
        const changed = !self.has_bounty or self.bounty_isk_rate != isk_rate;
        self.has_bounty = true;
        self.bounty_isk_rate = isk_rate;
        return changed;
    }

    /// Returns true if there was a reading to forget.
    pub fn clear(self: *Rates) bool {
        const had_any = self.has_dps or self.has_mining or self.has_bounty;
        self.* = .{};
        return had_any;
    }
};

/// What a client's thumbnail can show.
pub const ActivityStats = struct {
    rates: Rates = .{},
    cpu_percent: f32 = 0.0,
    ram_mb: f32 = 0.0,
    vram_mb: f32 = 0.0,
    /// Null until the server's first reply, and after a timeout.
    ping_ms: ?u32 = null,

    /// Whether the tracker has reported, so its first report counts as a change.
    has_resources: bool = false,
    /// VRAM can stay unavailable once CPU and RAM are known.
    has_vram: bool = false,
    /// Connected to a game server, so there's a ping to show.
    has_ping: bool = false,

    /// Returns true when a value is first reported or changes, as setPing does.
    pub fn setResources(self: *ActivityStats, cpu_percent: f32, ram_mb: f32, vram_mb: f32, has_vram: bool) bool {
        const changed = !self.has_resources or self.cpu_percent != cpu_percent or self.ram_mb != ram_mb or
            self.vram_mb != vram_mb or self.has_vram != has_vram;
        self.has_resources = true;
        self.cpu_percent = cpu_percent;
        self.ram_mb = ram_mb;
        self.vram_mb = vram_mb;
        self.has_vram = has_vram;
        return changed;
    }

    pub fn setPing(self: *ActivityStats, is_connected: bool, ping_ms: ?u32) bool {
        const changed = self.has_ping != is_connected or self.ping_ms != ping_ms;
        self.has_ping = is_connected;
        self.ping_ms = ping_ms;
        return changed;
    }
};

const testing = std.testing;

test "a stat never reported shows nothing" {
    const rates: Rates = .{};
    try testing.expectEqual(null, rates.shownIncoming());
    try testing.expectEqual(null, rates.shownOutgoing());
    try testing.expectEqual(null, rates.shownMining());
    try testing.expectEqual(null, rates.shownBounty());
}

test "a reported rate hides while still being measured and at zero, and shows above it" {
    var rates: Rates = .{};
    _ = rates.setDps(null, 0);
    try testing.expectEqual(null, rates.shownIncoming());
    try testing.expectEqual(null, rates.shownOutgoing());
    _ = rates.setDps(0, 12.5);
    try testing.expectEqual(null, rates.shownIncoming());
    try testing.expectEqual(12.5, rates.shownOutgoing());
    _ = rates.setBounty(null);
    try testing.expectEqual(null, rates.shownBounty());
    _ = rates.setBounty(0);
    try testing.expectEqual(null, rates.shownBounty());
}

test "mining ISK shows only with a measured volume beside it" {
    var rates: Rates = .{};
    _ = rates.setMining(null, 100);
    try testing.expectEqual(null, rates.shownMiningIsk());
    _ = rates.setMining(4, null);
    try testing.expectEqual(4, rates.shownMining());
    try testing.expectEqual(null, rates.shownMiningIsk());
    _ = rates.setMining(4, 100);
    try testing.expectEqual(100, rates.shownMiningIsk());
}

test "a setter reports a change on its first report, and then only when a value changes" {
    var rates: Rates = .{};
    try testing.expect(rates.setDps(null, null));
    try testing.expect(!rates.setDps(null, null));
    try testing.expect(rates.setDps(10, null));
    try testing.expect(rates.setMining(null, null));
    try testing.expect(!rates.setMining(null, null));
    try testing.expect(rates.setMining(null, 50));
    try testing.expect(rates.setBounty(null));
    try testing.expect(!rates.setBounty(null));
}

test "resources count as changed when VRAM becomes available" {
    var stats: ActivityStats = .{};
    try testing.expect(stats.setResources(5, 1024, 0, false));
    try testing.expect(!stats.setResources(5, 1024, 0, false));
    try testing.expect(stats.setResources(5, 1024, 0, true));
}

test "ping changes only when the connection or the reading does" {
    var stats: ActivityStats = .{};
    try testing.expect(!stats.setPing(false, null));
    try testing.expect(stats.setPing(true, null));
    try testing.expect(stats.setPing(true, 30));
    try testing.expect(!stats.setPing(true, 30));
    try testing.expect(stats.setPing(false, null));
}

test "clearing the rates forgets every reading, and reports it only when there was one" {
    var rates: Rates = .{};
    _ = rates.setDps(10, 20);
    _ = rates.setMining(3, 900);
    _ = rates.setMiningTrend(.down);
    _ = rates.setBounty(1000);
    try testing.expect(rates.clear());
    try testing.expectEqual(Rates{}, rates);
    try testing.expect(!rates.clear());
}
