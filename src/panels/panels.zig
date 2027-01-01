//! The History, Intel and Map panels App keeps for the whole run: when each shows, and which windows are theirs.
const std = @import("std");
const clock = @import("../platform/clock.zig");
const panel_window = @import("../platform/panel_window.zig");
const window_id = @import("../platform/window_id.zig");
const config_mod = @import("../config.zig");
const scout = @import("../clients/scout.zig");
const roster_mod = @import("../clients/roster.zig");
const history_mod = @import("../notifications/history.zig");
const intel_mod = @import("../map/intel.zig");
const pilots_feed = @import("../map/pilots_feed.zig");
const click_through_mod = @import("click_through.zig");
const destinations_mod = @import("destinations.zig");
const history_panel = @import("history_panel.zig");
const intel_panel = @import("intel_panel.zig");
const map_panel = @import("map_panel.zig");
const panel_host = @import("panel_host.zig");
const panel_look = @import("panel_look.zig");
const panel_place = @import("panel_place.zig");
const placement = @import("../layout/placement.zig");
const log = @import("../log.zig");

const Presence = panel_look.Presence;
const OwnWindow = window_id.OwnWindow;
const PanelWindow = panel_window.PanelWindow;
const slog = log.Scoped("panels");

pub const Kind = panel_look.Kind;

/// What the panels list and draw.
pub const Sources = struct {
    /// Listed by the History Panel; outlives the panels.
    notifications: *history_mod.History,
    /// Its reports listed by the Intel Panel and its pins drawn on the map; outlives the panels.
    intel: *const intel_mod.Intel,
    /// Holds the Eve Stars token; outlives the panels.
    global: *const config_mod.Global,
};

/// On App, so a thumbnail set rebuild or a profile switch keeps every panel's window and state.
pub const Panels = struct {
    history: history_panel.HistoryPanel = .{},
    /// In its own window, or drawn inside the map.
    intel: intel_panel.IntelPanel = .{},
    map: map_panel.MapPanel,
    /// Eve Stars' state, for every panel's menu on a system and for what the map draws.
    destinations: destinations_mod.Destinations = .{},
    /// Which names in the reports are pilots, for the menus on them.
    pilots: pilots_feed.PilotsFeed = .{},
    /// Null until start.
    sources: ?Sources = null,
    /// On here rather than saved, so a restart starts unpaused.
    click_through: click_through_mod.ClickThrough = .{},
    /// The monitors followScreens last kept the panels on; empty until its first call.
    followed_screens: placement.Screens = .{},

    pub fn init(host: panel_host.Host) Panels {
        return .{ .map = .{ .host = host } };
    }

    /// Creates the windows the context's profile shows; in place, as each window links back to where its panel is stored.
    pub fn start(self: *Panels, context: panel_host.Context, sources: Sources) void {
        self.sources = sources;
        self.followClickThrough(context);
        self.history.start(context, .{ .host = self.map.host, .history = sources.notifications, .content = .{} });
        self.intel.start(context, .{
            .host = self.map.host,
            .history = &sources.intel.history,
            .content = .{ .global = sources.global, .destinations = &self.destinations, .pilots = &self.pilots },
        });
        self.map.start(context, .{ .intel = sources.intel, .global = sources.global, .destinations = &self.destinations, .pilots = &self.pilots });
    }

    /// Only once the feeds' threads have finished; `allocator` is the one update was given.
    pub fn deinit(self: *Panels, allocator: std.mem.Allocator) void {
        self.map.deinit(allocator);
        self.history.deinit();
        self.intel.deinit();
        self.destinations.deinit();
        self.pilots.deinit(allocator);
    }

    /// Matches every panel to the running profile, after a dialog edit or a new profile.
    pub fn sync(self: *Panels, context: panel_host.Context) void {
        self.followClickThrough(context);
        self.map.sync(context);
        self.history.sync(context);
        self.intel.sync(context);
    }

    /// Per tick: Eve Stars' and ESI's replies and the map's new figures come in, then every panel renders or hides.
    pub fn update(self: *Panels, allocator: std.mem.Allocator, io: std.Io, config: *const config_mod.Config, presence: Presence) void {
        if (self.sources) |*sources| {
            const now_ms = clock.Ticks.now().ms;
            self.destinations.pump(allocator, sources.global.evestars_token, now_ms);
            self.pilots.pump(allocator, now_ms);
            if (config.intel_panel.look_up_pilots and self.isShown(.intel, config, presence)) self.pilots.ask(allocator, &sources.intel.history, now_ms);
        }
        self.map.update(allocator, io, config, presence);
        self.updateAlerts(config, presence);
    }

    /// The History and Intel panels alone, for alerts delivered between ticks.
    pub fn updateAlerts(self: *Panels, config: *const config_mod.Config, presence: Presence) void {
        self.history.update(config, presence);
        self.intel.update(config, presence);
    }

    /// Once a second: keeps every panel on a connected monitor, and puts it back once its own returns.
    /// `list_panel`: the client list's, which App keeps; null without one.
    pub fn followScreens(self: *Panels, list_panel: ?*PanelWindow, screens: *const placement.Screens) void {
        // An empty list is a lookup that failed, not a desktop with no monitors.
        if (screens.count == 0) return;
        const has_changed = !screens.eql(&self.followed_screens);
        self.followed_screens = screens.*;
        const open_panels = [_]?*PanelWindow{
            list_panel,
            if (self.history.window) |*window| &window.panel else null,
            if (self.intel.window) |*window| &window.panel else null,
            if (self.map.window) |*window| &window.panel else null,
        };
        for (open_panels) |open_panel| {
            const panel = open_panel orelse continue;
            if (has_changed) panel.is_place_unchecked = true;
            panel_place.keepOnScreen(panel, screens.slice());
        }
    }

    /// Keyed on isShown(), as each panel's own toggle is.
    pub fn toggle(self: *Panels, kind: Kind, context: panel_host.Context, presence: Presence) void {
        const any_character_logged_in = presence.any_character_logged_in;
        switch (kind) {
            .history => self.history.toggle(context, any_character_logged_in),
            .map => self.map.toggle(context, any_character_logged_in),
            .intel => {
                const is_map_shown = self.map.isVisible(&context.store.live, any_character_logged_in);
                self.intel.toggle(context, presence, is_map_shown);
                // An attached Intel Panel is drawn inside the map, so turning it on has to show the map as well.
                if (context.store.live.intel_panel.attached and !is_map_shown) self.map.toggle(context, any_character_logged_in);
            },
        }
    }

    /// Shows the panel and brings it forward; unlike toggle, never hides it.
    pub fn open(self: *Panels, kind: Kind, context: panel_host.Context, presence: Presence) void {
        const any_character_logged_in = presence.any_character_logged_in;
        switch (kind) {
            .history => self.history.open(context, any_character_logged_in),
            .map => self.map.open(context, any_character_logged_in),
            .intel => {
                self.intel.open(context, presence, self.map.isVisible(&context.store.live, any_character_logged_in));
                // An attached Intel Panel is drawn inside the map, so opening it has to open the map as well.
                if (context.store.live.intel_panel.attached) self.map.open(context, any_character_logged_in);
            },
        }
    }

    /// Pauses every panel's click-through so the user can reach them, or ends that.
    pub fn toggleClickThrough(self: *Panels, context: panel_host.Context) void {
        if (!click_through_mod.isUsed(&context.store.live)) {
            slog.info("No panel shown is set to Click Through, so there's nothing to pause", .{});
            return;
        }
        self.click_through.is_paused = !self.click_through.is_paused;
        slog.info("Panel click-through {s}", .{if (self.click_through.is_paused) "paused" else "resumed"});
        self.followClickThrough(context);
    }

    /// Called before any window is made, so each starts with the right click-through; one already open changes at once.
    fn followClickThrough(self: *Panels, context: panel_host.Context) void {
        self.click_through.follow(&context.store.live);
        self.history.followClickThrough(self.click_through.isActive(.history));
        self.intel.followClickThrough(self.click_through.isActive(.intel));
        self.map.followClickThrough(context, self.click_through.isActive(.map));
    }

    /// Accounts for the panel's auto-hide settings and the tray-toggle override.
    pub fn isShown(self: *const Panels, kind: Kind, config: *const config_mod.Config, presence: Presence) bool {
        const any_character_logged_in = presence.any_character_logged_in;
        return switch (kind) {
            .history => self.history.isVisible(config, any_character_logged_in),
            .intel => self.intel.isVisible(config, presence, self.map.isVisible(config, any_character_logged_in)),
            .map => self.map.isVisible(config, any_character_logged_in),
        };
    }

    pub fn ownsWindow(self: *const Panels, target: OwnWindow) bool {
        if (self.history.window) |*window| {
            if (window.panel.ownWindow() == target) return true;
        }
        if (self.intel.window) |*window| {
            if (window.panel.ownWindow() == target) return true;
        }
        if (self.map.window) |*window| {
            if (window.panel.ownWindow() == target) return true;
        }
        return false;
    }
};

/// For the panels' auto-hide; our own windows count as EVE, so the config dialog doesn't hide a panel being edited.
pub fn currentPresence(eve_windows: []const scout.EveWindow, roster: *const roster_mod.Roster) Presence {
    return .{ .any_character_logged_in = scout.anyCharacterLoggedIn(eve_windows), .is_eve_focused = isEveFocused(roster) };
}

fn isEveFocused(roster: *const roster_mod.Roster) bool {
    const foreground = window_id.WindowId.foreground() orelse return false;
    // The roster first, as the other can wait for the X server.
    return roster.contains(foreground) or foreground.isOwn();
}
