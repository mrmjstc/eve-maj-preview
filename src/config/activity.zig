//! What the activity trackers measure and how often, and the travel left-behind check.
const std = @import("std");
const wire = @import("wire.zig");
const ranges_mod = @import("ranges.zig");

const UPDATE_INTERVAL_MS = .{ 1000, 10000 };
// The thumbnails' and the client list's default rate colours, softened and kept off the accent presets.
pub const INCOMING_COLOR: u32 = 0xFFE05A4E;
pub const OUTGOING_COLOR: u32 = 0xFF68CA6B;
pub const MINING_COLOR: u32 = 0xFF7E98E7;
pub const BOUNTY_COLOR: u32 = 0xFFE1C747;

/// What shows a rate; each averages and refreshes it by its own settings.
pub const Surface = enum { thumbnails, client_list };

/// The tracker runs while its DPS is shown or the Taking Damage, Attacked by Player or Stopped Shooting alert is on; see Config.tracksCombat.
pub const Combat = struct {
    window_seconds: u32 = 60,
    update_interval_ms: u32 = 1000,
    /// Comma-separated, case-insensitive weapon-name substrings whose hits count toward DPS but don't trigger the Taking Damage or Attacked by Player alert.
    damage_alert_excluded_weapons: []const u8 = "",
    /// Long enough for most launchers to reload, cycle and land their next missile.
    stopped_alert_window_seconds: u32 = 45,

    pub const ranges = .{
        .window_seconds = .{ 5, 600 },
        .update_interval_ms = UPDATE_INTERVAL_MS,
        // Well above the slowest artillery's cycle, or each volley would look like a stop.
        .stopped_alert_window_seconds = .{ 30, 3600 },
    };
    pub const zero_means_default = .{ "window_seconds", "stopped_alert_window_seconds" };

    pub fn validate(self: *Combat) void {
        ranges_mod.clamp(Combat, self);
    }

    pub const Wire = wire.Wire(Combat);
};

pub const RateUnit = enum {
    minute,
    hour,

    pub fn seconds(self: RateUnit) f32 {
        return switch (self) {
            .minute => 60.0,
            .hour => 3600.0,
        };
    }

    /// After a rate's "/", as in "ISK/hr".
    pub fn suffix(self: RateUnit) []const u8 {
        return switch (self) {
            .minute => "min",
            .hour => "hr",
        };
    }
};

/// What a mining rate counts: m3, or its worth at the ore table's prices.
pub const MiningMeasure = enum { volume, isk };

/// The tracker runs while its rate is shown or the Mining Idle or Mining Stopped alert is on; see Config.tracksMining.
pub const Mining = struct {
    window_seconds: u32 = 60,
    update_interval_ms: u32 = 1000,
    /// How long a laser may sit idle before Mining Idle fires.
    idle_alert_window_seconds: u32 = 15,
    stopped_alert_window_seconds: u32 = 60,
    m3_rate_unit: RateUnit = .hour,
    isk_rate_unit: RateUnit = .hour,

    pub const ranges = .{
        .window_seconds = .{ 30, 3600 },
        .update_interval_ms = UPDATE_INTERVAL_MS,
        // Under lasers.zig's FORGET_IDLE_MS, after which an idle laser is no longer counted as fitted.
        .idle_alert_window_seconds = .{ 10, 240 },
        .stopped_alert_window_seconds = .{ 30, 3600 },
    };
    pub const zero_means_default = .{ "window_seconds", "idle_alert_window_seconds", "stopped_alert_window_seconds" };

    pub fn validate(self: *Mining) void {
        ranges_mod.clamp(Mining, self);
    }

    pub const Wire = wire.Wire(Mining);
};

/// Like Mining's ISK rate, without an m3 rate or ore table, since bounties already arrive in ISK; see Config.tracksBounty.
pub const Bounty = struct {
    window_seconds: u32 = 1200,
    update_interval_ms: u32 = 1000,
    isk_rate_unit: RateUnit = .hour,

    pub const ranges = .{
        .window_seconds = .{ 60, 3600 },
        .update_interval_ms = UPDATE_INTERVAL_MS,
    };
    pub const zero_means_default = .{"window_seconds"};

    pub fn validate(self: *Bounty) void {
        ranges_mod.clamp(Bounty, self);
    }

    pub const Wire = wire.Wire(Bounty);
};

/// Each client's CPU, RAM and VRAM, sampled while the thumbnails show them; see Config.tracksResources.
pub const Resources = struct {
    update_interval_ms: u32 = 10000,

    pub const ranges = .{
        // A higher ceiling than the log-fed trackers': each refresh samples every client's CPU, RAM and VRAM.
        .update_interval_ms = .{ 1000, 60000 },
    };

    pub fn validate(self: *Resources) void {
        ranges_mod.clamp(Resources, self);
    }

    pub const Wire = wire.Wire(Resources);
};

/// Each client's round trip to its server, pinged while the thumbnails show it; see Config.tracksPing.
pub const Ping = struct {
    update_interval_ms: u32 = 10000,

    pub const ranges = .{
        // Like Resources's ceiling, since a ping rarely changes between samples.
        .update_interval_ms = .{ 1000, 60000 },
    };

    pub fn validate(self: *Ping) void {
        ranges_mod.clamp(Ping, self);
    }

    pub const Wire = wire.Wire(Ping);
};

pub const TravelThresholdMode = enum { percent, count };

pub const Travel = struct {
    enabled: bool = false,
    window_seconds: u32 = 30,
    threshold_mode: TravelThresholdMode = .percent,
    threshold_percent: f32 = 50.0,
    threshold_count: u32 = 2,

    pub const ranges = .{
        .window_seconds = ranges_mod.WINDOW_SECONDS,
        .threshold_percent = .{ 1.0, 100.0 },
        .threshold_count = .{ 1, 50 },
    };
    pub const zero_means_default = .{"window_seconds"};

    pub const Wire = wire.Wire(Travel);

    pub fn validate(self: *Travel) void {
        ranges_mod.clamp(Travel, self);
    }
};

const testing = std.testing;

test "every activity section's defaults sit inside its ranges" {
    inline for (.{ Combat, Mining, Bounty, Resources, Ping, Travel }) |Section| {
        var section: Section = .{};
        section.validate();
        try testing.expectEqualDeep(Section{}, section);
    }
}
