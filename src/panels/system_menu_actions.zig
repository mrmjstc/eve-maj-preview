//! What a system's right-click menu shows and does wherever it's opened: copying its name, opening sites, the route's settings and Eve Stars' sends; main thread only.
const std = @import("std");
const clipboard = @import("../platform/clipboard.zig");
const shell = @import("../platform/shell.zig");
const config_mod = @import("../config.zig");
const destinations_mod = @import("destinations.zig");
const system_menu = @import("system_menu.zig");
const universe = @import("../map/universe.zig");
const evestars = @import("../map/evestars.zig");
const linked_names = @import("../map/linked_names.zig");
const pilots_feed = @import("../map/pilots_feed.zig");
const system_links = @import("../map/system_links.zig");
const log = @import("../log.zig");

const Destinations = destinations_mod.Destinations;
const LinkedNames = linked_names.LinkedNames;
const PilotsFeed = pilots_feed.PilotsFeed;
const SystemIndex = universe.SystemIndex;
const slog = log.Scoped("system_menu");

/// What the menu's rows act on, for one call.
pub const Actions = struct {
    allocator: std.mem.Allocator,
    store: *config_mod.ProfileStore,
    /// Eve Stars'; borrowed for the call, and empty without one.
    token: []const u8,
    destinations: *Destinations,
    /// Who a plan is for, and whose route shows after a send; borrowed for the call, and may be empty.
    character_name: []const u8,
    now_ms: u64,

    /// Returns what's left for the panel showing the menu to do; null once it's all done.
    pub fn run(self: *const Actions, action: system_menu.Action, system: SystemIndex) ?system_menu.PanelAction {
        const destinations = self.destinations;
        const map_settings = &self.store.live.map_panel;
        const options = routeOptions(&self.store.live);
        const request = self.routeRequest(&options);
        switch (action) {
            .none => {},
            .panel => |panel_action| return panel_action,
            .avoid_system => destinations.toggleAvoid(self.allocator, self.token, system, self.now_ms),
            .copy_name => copySystemName(destinations, system, self.now_ms),
            .open_pilot => |id| openUrl(destinations, .zkillboard, system_links.pilotUrl(id), self.now_ms),
            .open_site => |site| openUrl(destinations, site, system_links.siteUrl(site, system), self.now_ms),
            .cycle_preference => self.store.update(.{ .map_panel = .{ .route_preference = system_menu.nextPreference(map_settings.route_preference) } }),
            .toggle_ansiblex => self.store.update(.{ .map_panel = .{ .route_ansiblex = !map_settings.route_ansiblex } }),
            .toggle_zone => |zone| self.toggleZone(zone),
            .toggle_waypoints => self.store.update(.{ .map_panel = .{ .route_every_waypoint = !map_settings.route_every_waypoint } }),
            .send_to_all => destinations.sendToAll(request, system),
            .send => |index| destinations.send(request, &destinations.targets.slice()[index], system),
            .spread_to_all => destinations.spreadToAll(request, system),
            .spread => |index| destinations.spreadGroup(request, &destinations.targets.slice()[index], system),
        }
        return null;
    }

    /// `options` must outlive the request.
    pub fn routeRequest(self: *const Actions, options: *const evestars.RouteOptions) destinations_mod.RouteRequest {
        return .{ .allocator = self.allocator, .token = self.token, .options = options, .character_name = self.character_name, .now_ms = self.now_ms };
    }

    /// `zone` counts from 0, nearest the capital.
    fn toggleZone(self: *const Actions, zone: usize) void {
        const map_settings = &self.store.live.map_panel;
        switch (zone) {
            0 => self.store.update(.{ .map_panel = .{ .route_avoid_zone1 = !map_settings.route_avoid_zone1 } }),
            1 => self.store.update(.{ .map_panel = .{ .route_avoid_zone2 = !map_settings.route_avoid_zone2 } }),
            2 => self.store.update(.{ .map_panel = .{ .route_avoid_zone3 = !map_settings.route_avoid_zone3 } }),
            3 => self.store.update(.{ .map_panel = .{ .route_avoid_zone4 = !map_settings.route_avoid_zone4 } }),
            4 => self.store.update(.{ .map_panel = .{ .route_avoid_zone5 = !map_settings.route_avoid_zone5 } }),
            else => {},
        }
    }
};

/// Of a report's names, what to open its menu with: none once ESI has said that no pilot is among them.
pub fn menuNames(config: *const config_mod.Config, pilots: *const PilotsFeed, names: *const LinkedNames) LinkedNames {
    if (!config.intel_panel.look_up_pilots) return .{};
    const found = pilots.book.find(names);
    return if (found.count > 0 or found.is_incomplete) names.* else .{};
}

/// What `menu` shows in every panel, borrowing its linked names; the map adds what only it knows.
pub fn menuContext(config: *const config_mod.Config, destinations: *const Destinations, pilots: *const PilotsFeed, has_eve_stars: bool, menu: *const system_menu.Menu) system_menu.Context {
    const map_settings = &config.map_panel;
    const system = menu.system;
    const avoidance = destinations.avoid.avoidanceOf(system);
    return .{
        .has_eve_stars = has_eve_stars,
        .targets = &destinations.targets,
        .is_loading = destinations.feed.characters.isBusy(),
        .pilots = if (menu.linked_names.isEmpty()) null else pilots.book.find(&menu.linked_names),
        .has_pilot_lookup_failed = pilots.has_failed,
        .avoidance = avoidance,
        .avoided_area = if (avoidance == .in_area) destinations.avoid.areaName(system) orelse "" else "",
        .preference = map_settings.route_preference,
        .uses_ansiblex = map_settings.route_ansiblex,
        .avoids_zone = map_settings.avoidedZones(),
        .sets_every_waypoint = map_settings.route_every_waypoint,
        .name_book = config.name_book,
    };
}

/// Every panel's routes go by the map's settings.
pub fn routeOptions(config: *const config_mod.Config) evestars.RouteOptions {
    const map_settings = &config.map_panel;
    return .{
        .preference = map_settings.route_preference,
        .uses_ansiblex = map_settings.route_ansiblex,
        .sets_every_waypoint = map_settings.route_every_waypoint,
        .avoids_zone = map_settings.avoidedZones(),
    };
}

/// A failure shows as a notice naming `site`.
pub fn openUrl(destinations: *Destinations, site: system_links.Site, url: evestars.Text, now_ms: u64) void {
    shell.openUrl(url.slice()) catch |err| {
        slog.warn("Failed to open '{s}': {}", .{ url.slice(), err });
        destinations.showFailureText(.print("Couldn't open {s}", .{system_links.siteName(site)}), now_ms);
    };
}

fn copySystemName(destinations: *Destinations, system: SystemIndex, now_ms: u64) void {
    const name = universe.systemName(system);
    if (clipboard.setText(name)) {
        destinations.showInfo(.print("Copied {s}", .{name}), now_ms);
        return;
    }
    slog.warn("Failed to copy '{s}' to the clipboard", .{name});
    destinations.showFailureText(.print("Couldn't copy {s}", .{name}), now_ms);
}
