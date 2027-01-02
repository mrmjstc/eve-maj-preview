//! What the Map Panel shows besides its own settings, and which of its layers the settings let through.
const window_id = @import("../../platform/window_id.zig");
const config_mod = @import("../../config.zig");
const destinations_mod = @import("../destinations.zig");
const traffic_mod = @import("traffic.zig");
const stats_mod = @import("../../map/stats.zig");
const holder_colors = @import("../../map/holder_colors.zig");
const storms = @import("../../map/storms.zig");
const incursions = @import("../../map/incursions.zig");
const campaigns = @import("../../map/campaigns.zig");
const wormholes = @import("../../map/wormholes.zig");
const evestars = @import("../../map/evestars.zig");
const layout = @import("../../map/layout.zig");
const zkill = @import("../../map/zkill.zig");
const intel_pins = @import("../../map/intel_pins.zig");
const roster = @import("../../clients/roster.zig");

const Bridges = evestars.Bridges;
const Campaigns = campaigns.Campaigns;
const Client = roster.Client;
const Config = config_mod.Config;
const Connections = wormholes.Connections;
const Destinations = destinations_mod.Destinations;
const Incursions = incursions.Incursions;
const KillNames = zkill.Names;
const Kills = zkill.Kills;
const LogoColors = holder_colors.LogoColors;
const Snapshot = stats_mod.Snapshot;
const Storms = storms.Storms;
const Traffic = traffic_mod.Traffic;

pub const Scene = struct {
    /// Borrowed for one render.
    clients: []const Client = &.{},
    /// The last client that had focus, even while the map or another app has it now.
    active_source: ?window_id.WindowId = null,
    /// Borrowed for one render.
    stats: ?*const Snapshot,
    /// Borrowed for one render; null until the first colours arrive.
    logo_colors: ?*const LogoColors = null,
    /// Changes with each new logo_colors, for the redraw check.
    logo_revision: u64 = 0,
    /// Borrowed for one render.
    pins: *const intel_pins.IntelPins,
    /// Borrowed for one render.
    destinations: *const Destinations,
    /// Borrowed for one render.
    traffic: *const Traffic,
    /// Seconds since 1970, UTC, for the sov timers' countdowns and the kills' ages.
    now_seconds: i64 = 0,
    /// Borrowed for one render; null while kills are hidden.
    kills: ?*const Kills = null,
    /// Borrowed for one render; null while kills are hidden.
    kill_names: ?*const KillNames = null,

    /// Null while they're hidden, or the last fetch didn't get them.
    pub fn shownCampaigns(self: *const Scene, config: *const Config) ?*const Campaigns {
        const stats = self.stats orelse return null;
        return if (config.map_panel.show_sov_timers and stats.has_campaigns) &stats.campaigns else null;
    }

    /// Null while they're hidden, or the last fetch didn't get them.
    pub fn shownWormholes(self: *const Scene, config: *const Config) ?*const Connections {
        const stats = self.stats orelse return null;
        return if (config.map_panel.show_wormholes and stats.has_wormholes) &stats.wormholes else null;
    }

    /// Null while they're hidden, or the last fetch didn't get them.
    pub fn shownStorms(self: *const Scene, config: *const Config) ?*const Storms {
        const stats = self.stats orelse return null;
        return if (config.map_panel.show_storms and stats.has_storms) &stats.storms else null;
    }

    /// Null while they're hidden, or the last fetch didn't get them.
    pub fn shownIncursions(self: *const Scene, config: *const Config) ?*const Incursions {
        const stats = self.stats orelse return null;
        return if (config.map_panel.show_incursions and stats.has_incursions) &stats.incursions else null;
    }

    /// Null while they're hidden, without Eve Stars, or before any arrive.
    pub fn shownBridges(self: *const Scene, config: *const Config, has_eve_stars: bool) ?*const Bridges {
        if (!config.map_panel.show_ansiblex or !has_eve_stars) return null;
        const bridges = &self.destinations.bridges;
        return if (bridges.count > 0) bridges else null;
    }

    /// The far ends of the wormholes and Ansiblex gates leading off `map_layout`, which is built; `buffer` holds what's returned.
    pub fn portalEnds(self: *const Scene, config: *const Config, has_eve_stars: bool, map_layout: *const layout.Layout, buffer: *[layout.MAX_PORTALS]layout.PortalEnd) []const layout.PortalEnd {
        var count: usize = 0;
        if (self.shownWormholes(config)) |connections| {
            for (connections.slice()) |connection| {
                if (count == buffer.len) break;
                if (map_layout.nodeOf(connection.system) == null) continue;
                buffer[count] = .{ .system = connection.system, .target = .{ .hub = connection.hub } };
                count += 1;
            }
        }
        if (self.shownBridges(config, has_eve_stars)) |bridges| {
            for (bridges.slice()) |bridge| {
                if (count == buffer.len) break;
                // One with both ends shown is drawn across the map instead.
                if (map_layout.nodeOf(bridge.from) == null or map_layout.nodeOf(bridge.to) != null) continue;
                buffer[count] = .{ .system = bridge.from, .target = .{ .system = bridge.to } };
                count += 1;
            }
        }
        return buffer[0..count];
    }
};
