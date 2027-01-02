//! The Map Panel: a schematic of one region or a few side by side, with live stats, where the clients are and chat intel, and New Eden for picking a region.
const std = @import("std");
const builtin = @import("builtin");
const clock = @import("../platform/clock.zig");
const panel_window = @import("../platform/panel_window.zig");
const window_event = @import("../platform/window_event.zig");
const config_mod = @import("../config.zig");
const destinations_mod = @import("destinations.zig");
const traffic_mod = @import("map/traffic.zig");
const input = @import("map/input.zig");
const scene_mod = @import("map/scene.zig");
const window_mod = @import("map/window.zig");
const panel_host = @import("panel_host.zig");
const panel_lifecycle = @import("panel_lifecycle.zig");
const panel_look = @import("panel_look.zig");
const universe = @import("../map/universe.zig");
const stats_mod = @import("../map/stats.zig");
const campaigns_feed = @import("../map/campaigns_feed.zig");
const stats_feed = @import("../map/stats_feed.zig");
const holder_colors = @import("../map/holder_colors.zig");
const intel_pins = @import("../map/intel_pins.zig");
const intel_mod = @import("../map/intel.zig");
const zkill = @import("../map/zkill.zig");
const zkill_feed = @import("../map/zkill_feed.zig");
const pilots_feed = @import("../map/pilots_feed.zig");
const drag = @import("drag.zig");
const log = @import("../log.zig");

const LogoColors = holder_colors.LogoColors;
const MapPanelWindow = window_mod.MapPanelWindow;
const Scene = scene_mod.Scene;
const Snapshot = stats_mod.Snapshot;
const SystemIndex = universe.SystemIndex;
const WindowEvent = window_event.WindowEvent;
const slog = log.Scoped("map_panel");

pub const WINDOW_CLASS_NAME = "EVE_MAP_PANEL_CLASS";
/// Runs while something needs looking at sooner than the app's tick, which can be a second apart.
const PUMP_TIMER_ID: usize = 1;
const PUMP_INTERVAL_MS: u32 = 100;
/// Re-armed by each frame a moving map skips, so where it stopped is still drawn.
const FRAME_TIMER_ID: usize = 2;
const FRAME_CATCH_UP_MS: u32 = 50;
/// Runs while a pin's, kill's or ping's ripple plays.
const RIPPLE_TIMER_ID: usize = 3;
/// About the shortest a timer goes.
const RIPPLE_FRAME_MS: u32 = 16;
/// Shown instead of the real pins while map_panel.show_intel is off.
const NO_PINS: intel_pins.IntelPins = .{};

const impl = switch (builtin.target.os.tag) {
    .windows => @import("map_panel/windows.zig"),
    .linux => @import("map_panel/x11.zig"),
    else => @compileError("Unsupported OS"),
};

/// What the panel reads from outside itself; each outlives it.
pub const Links = struct {
    /// App's pins, and the reports the Intel Panel lists, drawn here while it's inside the map.
    intel: *const intel_mod.Intel,
    /// Holds the Eve Stars token.
    global: *const config_mod.Global,
    /// Shared with the other panels.
    destinations: *destinations_mod.Destinations,
    /// Shared with the Intel Panel.
    pilots: *pilots_feed.PilotsFeed,
};

/// Owns the Map Panel window and its figures: map_panel.show creates the window unless map_panel.hidden is set, and the stats outlive it.
pub const MapPanel = struct {
    pub const section = "map_panel";

    /// App's PANEL_HOST.
    host: panel_host.Host,
    window: ?MapPanelWindow = null,
    /// What Panels last asked of the window, kept for the next one made.
    is_click_through: bool = false,
    visibility: panel_look.Visibility = .{},
    /// The title bar's drag on Windows, which runs the move itself; empty on X11.
    panel_drag: impl.PanelDrag = .{},
    /// X11's drag by the title bar, which the panel runs itself; null while none is held.
    title_drag: ?drag.PointerDrag = null,
    feed: stats_feed.StatsFeed = .{},
    /// Fetches campaigns between the stats' fetches, while a running timer shows.
    campaign_feed: campaigns_feed.CampaignsFeed = .{},
    /// The newest figures; owned, freed in deinit.
    stats: ?*Snapshot = null,
    /// The newest alliance logo colours; owned, freed in deinit.
    logo_colors: ?*LogoColors = null,
    /// Changes with each new logo_colors.
    logo_revision: u64 = 0,
    /// Null until start.
    links: ?Links = null,
    traffic: traffic_mod.Traffic = .{},
    kill_feed: zkill_feed.ZkillFeed = .{},
    /// zKillboard's kills within their lifetime; freed in deinit.
    kills: zkill.Kills = .{},
    /// What the kills' ships and victims are called; freed in deinit.
    kill_names: zkill.Names = .{},

    /// Creates the window if the context's profile shows it.
    pub fn start(self: *MapPanel, context: panel_host.Context, links: Links) void {
        self.links = links;
        panel_lifecycle.sync(self, context);
    }

    /// `allocator` is the one update was given; a feed's thread that's still running frees what it holds.
    pub fn deinit(self: *MapPanel, allocator: std.mem.Allocator) void {
        self.destroyWindow();
        self.feed.deinit();
        self.campaign_feed.deinit();
        self.kill_feed.deinit(allocator);
        self.kills.deinit(allocator);
        self.kill_names.deinit(allocator);
        self.traffic.deinit();
        if (self.stats) |snapshot| stats_feed.destroySnapshot(snapshot);
        self.stats = null;
        if (self.logo_colors) |colors| allocator.destroy(colors);
        self.logo_colors = null;
    }

    /// Accounts for map_panel.hidden, the panel's auto-hide settings and the tray-toggle override.
    pub fn isVisible(self: *const MapPanel, config: *const config_mod.Config, presence: panel_look.Presence) bool {
        return self.window != null and self.visibility.allowsFor(&config.map_panel, presence, clock.Ticks.now().ms);
    }

    /// Selects and ripples `system` for an Intel Panel row, opening its region if needed; brings up a hidden map, but not one turned off.
    pub fn showSystem(self: *MapPanel, context: panel_host.Context, system: SystemIndex) void {
        const map_settings = &context.store.live.map_panel;
        if (!map_settings.show) return;
        // Only a map the user hid, as showing it saves the profile.
        if (map_settings.hidden) panel_lifecycle.show(self, context) else self.visibility.force();
        const window = if (self.window) |*w| w else return;
        _ = window.dropPeek();
        window.pingSystem(system);
        self.redraw();
    }

    /// For the Intel Panel row the pointer rests on, until it's null; a map that isn't on screen stays off it.
    pub fn peekAt(self: *MapPanel, system: ?SystemIndex) void {
        const window = if (self.window) |*w| w else return;
        if (!window.panel.isShown()) return;
        if (system) |peeked| {
            window.peekAt(peeked);
        } else if (!window.endPeek()) return;
        self.redraw();
    }

    /// Keyed on isVisible(), not the window: a visible map hides, and any other is turned on and shown past its auto-hide.
    pub fn toggle(self: *MapPanel, context: panel_host.Context, presence: panel_look.Presence) void {
        const is_visible = self.isVisible(&context.store.live, presence);
        panel_lifecycle.toggle(self, context, is_visible);
        if (!is_visible) self.redraw();
    }

    /// Turns the map on if needed, shows it past its auto-hide and brings it forward; does nothing in Simple Mode.
    pub fn open(self: *MapPanel, context: panel_host.Context, presence: panel_look.Presence) void {
        if (self.isVisible(&context.store.live, presence)) {
            self.visibility.force();
        } else {
            panel_lifecycle.show(self, context);
            self.redraw();
        }
        // A click-through map stays over the game, which keeps the keyboard.
        if (self.is_click_through) return;
        const window = if (self.window) |*w| w else return;
        window.panel.takeKeyboard() catch |err| slog.warn("Failed to bring the map forward: {}", .{err});
    }

    /// Matches the window to map_panel.show and hidden, its position and regions, for a change made in the config dialog or by a new profile.
    pub fn sync(self: *MapPanel, context: panel_host.Context) void {
        panel_lifecycle.sync(self, context);
        if (self.window) |*window| window.followSettings();
    }

    /// Shows the map in a borderless overlay while it's click-through, as a normal window can't be relied on to let clicks through on X11.
    pub fn followClickThrough(self: *MapPanel, context: panel_host.Context, is_click_through: bool) void {
        if (self.is_click_through == is_click_through) return;
        self.is_click_through = is_click_through;
        const window = if (self.window) |*w| w else return;
        const was_shown = window.panel.isShown();
        const fills_screen = window.fillsScreen();
        input.closePopup(window, self.inputContext(window), .hand_back);
        stopTimers(window);
        if (self.title_drag != null) {
            // Ended first, so the capture_lost from releasing the pointer finds no drag.
            self.title_drag = null;
            window.panel.releasePointer();
        }
        var replaced = window.replacePanel(context, WINDOW_CLASS_NAME, is_click_through) catch |err| {
            slog.err("Failed to replace the Map Panel's window, so its Click Through setting doesn't apply: {}", .{err});
            return;
        };
        // Last, so the map is never off the screen between the two.
        defer replaced.deinit();
        window.panel.attachOwner(self) catch |err| {
            slog.err("Failed to link the Map Panel's new window to its panel: {}", .{err});
            self.destroyWindow();
            return;
        };
        if (!was_shown) return;
        self.redraw();
        if (fills_screen and !is_click_through) window.panel.toggleMaximized();
    }

    /// For panel_lifecycle.
    pub fn wantsWindow(_: *const MapPanel, config: *const config_mod.Config) bool {
        return config.allowsPanels() and panel_look.isWanted(&config.map_panel);
    }

    /// Per tick: takes any new figures, then renders the panel or hides it.
    pub fn update(self: *MapPanel, allocator: std.mem.Allocator, io: std.Io, config: *const config_mod.Config, presence: panel_look.Presence) void {
        self.visibility.note(presence, clock.Ticks.now().ms);

        if (self.feed.take(allocator, io)) |fresh| {
            if (self.stats) |old| {
                fresh.carryNpcDelta(old);
                stats_feed.destroySnapshot(old);
            }
            self.stats = fresh;
        }
        if (self.campaign_feed.take()) |fresh| {
            defer allocator.destroy(fresh);
            if (self.stats) |snapshot| snapshot.applyLiveCampaigns(fresh);
        }
        if (self.feed.takeColors()) |fresh| {
            if (self.logo_colors) |old| allocator.destroy(old);
            self.logo_colors = fresh;
            self.logo_revision +%= 1;
        }
        self.takeKills(allocator, config);
        self.pump(allocator);

        const window = if (self.window) |*w| w else return;
        if (!self.isVisible(config, presence)) {
            self.hideWindow();
            return;
        }
        if (config.map_panel.live_stats) self.feed.poll(allocator, .now());
        if (config.map_panel.show_kills) self.kill_feed.poll(allocator, clock.Ticks.now().ms);
        if (self.stats) |snapshot| {
            if (config.map_panel.live_stats and config.map_panel.show_sov_timers and window.listsRunningTimer(&snapshot.campaigns, clock.unixSecondsNow())) self.campaign_feed.poll(allocator, clock.Ticks.now().ms);
        }
        if (window.hasEveStars()) {
            const now_ms = clock.Ticks.now().ms;
            window.destinations.refreshTargets(allocator, window.evestarsToken(), destinations_mod.TARGETS_SHOWN_STALE_MS, now_ms);
            if (config.map_panel.show_ansiblex) window.destinations.refreshBridges(allocator, window.evestarsToken(), now_ms);
            window.destinations.refreshAvoid(allocator, window.evestarsToken(), destinations_mod.AVOID_STALE_MS, now_ms);
            const span = config.map_panel.traffic_span;
            if (window.showsSpans() and span != .hour) self.traffic.refreshTotals(allocator, window.evestarsToken(), span, now_ms);
            if (config.map_panel.live_stats and config.map_panel.metric == .npc_delta) {
                if (self.stats) |snapshot| self.traffic.refreshNpcHours(allocator, window.evestarsToken(), snapshot, now_ms);
            }
        }
        self.redraw();
    }

    /// For panel_lifecycle.
    pub fn createWindow(self: *MapPanel, context: panel_host.Context) void {
        // Linked to the panel rather than the window, as the window's input reaches the panel's feeds.
        const links = self.links orelse {
            slog.err("Failed to create Map Panel window: the panel wasn't started", .{});
            return;
        };
        const sources: window_mod.Sources = .{
            .intel_history = &links.intel.history,
            .global = links.global,
            .destinations = links.destinations,
            .pilots = links.pilots,
        };
        panel_lifecycle.install(MapPanelWindow, &self.window, initWindow(context, sources, self.is_click_through), self, "Map Panel");
    }

    /// For panel_lifecycle.
    pub fn destroyWindow(self: *MapPanel) void {
        if (self.window) |*window| {
            input.closeSearch(window, self.inputContext(window), .hand_back);
            window.deinit();
        }
        self.window = null;
    }

    /// For panel_lifecycle: closes the popups and stops the timers, whose redraws would re-show the hidden panel.
    pub fn hideWindow(self: *MapPanel) void {
        const window = if (self.window) |*w| w else return;
        if (!window.panel.isShown()) return;
        input.closePopup(window, self.inputContext(window), .keyboard_gone);
        stopTimers(window);
        window.hide();
    }

    /// Not while hidden, as a frame would re-show the panel: a message can follow hideWindow, such as the close button's mouse leave.
    pub fn redrawAfterInput(self: *MapPanel) void {
        const window = if (self.window) |*w| w else return;
        if (!window.panel.isShown()) return;
        self.redraw();
    }

    /// False for an event left to the OS.
    pub fn handle(self: *MapPanel, window: *MapPanelWindow, event: WindowEvent) bool {
        if (self.followTitleDrag(window, event)) return true;
        const bar = window.title_bar.handleEvent(&window.panel, event);
        if (bar.starts_drag) self.startTitleDrag(window);
        if (bar.is_handled) {
            if (bar.needs_redraw) self.redrawAfterInput();
            return true;
        }
        switch (event) {
            .move_ended => window.afterSizeMove(),
            .paint => window.panel.paint(),
            .resized => |size| if (window.onSize(size.width, size.height)) self.redrawAfterInput(),
            .timer => |id| {
                switch (id) {
                    FRAME_TIMER_ID => window.panel.stopTimer(FRAME_TIMER_ID),
                    PUMP_TIMER_ID => {
                        const allocator = window.panel.panelAllocator();
                        const now_ms = clock.Ticks.now().ms;
                        window.destinations.pump(allocator, window.evestarsToken(), now_ms);
                        if (self.links) |links| links.pilots.pump(allocator, now_ms);
                        self.pump(allocator);
                    },
                    window_mod.PEEK_TIMER_ID => window.finishPeekWait(),
                    else => {},
                }
                self.redrawAfterInput();
            },
            .close_requested => panel_lifecycle.hide(self, window.store),
            .pointer_move, .pointer_leave, .left_press, .left_release, .right_press, .right_release, .capture_lost, .wheel, .key_press, .text_input, .focus_lost, .set_cursor, .caption_double_click => {
                const response = input.handleEvent(window, self.inputContext(window), event) orelse {
                    if (bar.needs_redraw) self.redrawAfterInput();
                    return false;
                };
                self.respond(if (bar.needs_redraw and response == .none) .redraw else response);
            },
        }
        return true;
    }

    /// Adds the newest run's kills and names, and drops kills past their lifetime and, past MAX_NAMES, the names they used.
    fn takeKills(self: *MapPanel, allocator: std.mem.Allocator, config: *const config_mod.Config) void {
        const now_ms = clock.Ticks.now().ms;
        if (self.kill_feed.takeBatch(now_ms)) |batch| {
            defer batch.destroy();
            batch.takeNames(&self.kill_names);
            for (batch.kills.items) |kill| {
                var arrived = kill;
                arrived.seen_ms = now_ms;
                self.kills.add(allocator, arrived) catch |err| {
                    slog.warn("Failed to keep a kill for the map: {}", .{err});
                };
            }
        }
        self.kills.prune(allocator, clock.unixSecondsNow(), config.map_panel.killLifetimeSeconds());
        // Waits for the progress, so the asked ids are reset along with the names they cover.
        if (self.kill_names.count() <= zkill.MAX_NAMES or !self.kill_feed.hasProgress()) return;
        self.kill_names.retainUsed(allocator, &self.kills) catch |err| {
            slog.warn("Failed to drop the names of past kills: {}", .{err});
            return;
        };
        self.kill_feed.resetAsked(allocator, &self.kill_names) catch |err| {
            slog.warn("Failed to forget the names asked for past kills, so known ones may be asked for again: {}", .{err});
        };
    }

    /// Per tick, and on the pump timer: Eve Stars' traffic, an open menu's list, and New Eden closing once Ctrl is let go.
    fn pump(self: *MapPanel, allocator: std.mem.Allocator) void {
        self.traffic.poll(self.stats);
        const window = if (self.window) |*w| w else return;
        input.finishChoosingRegions(window);
        if (window.state.menu != null and window.hasEveStars()) window.destinations.refreshTargets(allocator, window.evestarsToken(), destinations_mod.TARGETS_STALE_MS, clock.Ticks.now().ms);
    }

    /// App's, or none before start.
    fn shownPins(self: *const MapPanel) *const intel_pins.IntelPins {
        const links = self.links orelse return &NO_PINS;
        return &links.intel.pins;
    }

    /// Also from the window's own input, since the tick can be a second apart with no clients running.
    fn redraw(self: *MapPanel) void {
        const window = if (self.window) |*w| w else return;
        var scene: Scene = .{
            .stats = self.stats,
            .logo_colors = self.logo_colors,
            .logo_revision = self.logo_revision,
            .pins = if (window.config.map_panel.show_intel) self.shownPins() else &NO_PINS,
            .destinations = window.destinations,
            .traffic = &self.traffic,
            .now_seconds = clock.unixSecondsNow(),
        };
        if (window.config.map_panel.show_kills) {
            scene.kills = &self.kills;
            scene.kill_names = &self.kill_names;
        }
        if (self.host.roster()) |roster| {
            scene.clients = roster.clients.items;
            // Not Roster.active, as a click on the map makes that the map.
            scene.active_source = roster.last_client;
        }
        window.render(scene) catch |err| {
            slog.err("Failed to render Map Panel window: {}", .{err});
        };
        // After the render, which can start a spread.
        setPumping(window, window.state.isPopupOpen() or window.destinations.isWaiting() or self.traffic.isWaiting() or window.isAwaitingSpread() or window.state.is_choosing_regions);
        setRippling(window, window.hasRipple(scene, clock.Ticks.now().ms));
    }

    /// For input that can come faster than the screen refreshes; a skipped frame waits for FRAME_TIMER_ID.
    fn redrawPaced(self: *MapPanel) void {
        const window = if (self.window) |*w| w else return;
        if (clock.microsecondsNow() -| window.last_frame_us >= window.frame_interval_us) return self.redrawAfterInput();
        window.panel.startTimer(FRAME_TIMER_ID, FRAME_CATCH_UP_MS) catch |err| {
            slog.warn("Failed to start the Map Panel's frame timer, so the map draws on every move: {}", .{err});
            self.redrawAfterInput();
        };
    }

    fn respond(self: *MapPanel, response: input.Response) void {
        switch (response) {
            .none => {},
            .redraw => self.redrawAfterInput(),
            .redraw_paced => self.redrawPaced(),
        }
    }

    /// Unless the map's position is locked; on X11, where the title bar's presses reach the panel.
    fn startTitleDrag(self: *MapPanel, window: *MapPanelWindow) void {
        if (window.config.map_panel.lock_position) return;
        self.title_drag = .begin(&window.panel);
        if (self.title_drag != null) window.panel.capturePointer();
    }

    /// Whether `event` belonged to a title bar drag under way; its release saves where the map ended up.
    fn followTitleDrag(self: *MapPanel, window: *MapPanelWindow, event: WindowEvent) bool {
        const dragging = if (self.title_drag) |*held| held else return false;
        switch (event) {
            .pointer_move => dragging.follow(self.host.thumbnail_set(), &window.panel),
            .left_release, .capture_lost => {
                const has_moved = dragging.has_moved;
                self.title_drag = null;
                window.panel.releasePointer();
                if (has_moved) window.afterSizeMove();
            },
            .pointer_leave, .left_press, .right_press, .right_release, .wheel, .key_press, .text_input, .focus_lost, .resized, .paint, .close_requested, .timer, .set_cursor, .move_ended, .caption_double_click => return false,
        }
        return true;
    }

    fn inputContext(self: *const MapPanel, window: *const MapPanelWindow) input.Context {
        return .{ .destinations = window.destinations, .host = self.host };
    }
};

fn initWindow(context: panel_host.Context, sources: window_mod.Sources, is_click_through: bool) !MapPanelWindow {
    try impl.Class.register(context.instance);
    return .init(context, WINDOW_CLASS_NAME, sources, is_click_through);
}

fn stopTimers(window: *MapPanelWindow) void {
    setPumping(window, false);
    setRippling(window, false);
    window.panel.stopTimer(FRAME_TIMER_ID);
}

fn setPumping(window: *MapPanelWindow, is_wanted: bool) void {
    setTimerRunning(&window.panel, &window.is_pumping, PUMP_TIMER_ID, PUMP_INTERVAL_MS, is_wanted) catch |err| slog.warn("Failed to start the Map Panel's timer, so Eve Stars' replies and spread maps wait for the tick: {}", .{err});
}

fn setRippling(window: *MapPanelWindow, is_wanted: bool) void {
    setTimerRunning(&window.panel, &window.is_rippling, RIPPLE_TIMER_ID, RIPPLE_FRAME_MS, is_wanted) catch |err| slog.warn("Failed to start the Map Panel's ripple timer, so ripples play only on the tick: {}", .{err});
}

/// Starts or stops timer `id`, with `is_running` tracking it.
fn setTimerRunning(panel: *const panel_window.PanelWindow, is_running: *bool, id: usize, interval_ms: u32, is_wanted: bool) !void {
    if (is_wanted == is_running.*) return;
    if (!is_wanted) {
        panel.stopTimer(id);
        is_running.* = false;
        return;
    }
    try panel.startTimer(id, interval_ms);
    is_running.* = true;
}
