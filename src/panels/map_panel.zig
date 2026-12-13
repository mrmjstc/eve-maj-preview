//! The Map Panel: a schematic of one region or a few side by side, with live stats, where the clients are and chat intel, and New Eden for picking a region.
const std = @import("std");
const builtin = @import("builtin");
const win32 = @import("../platform/win32.zig");
const event_decoder = @import("../platform/windows/event_decoder.zig");
const clock = @import("../platform/clock.zig");
const gdi_overlay = @import("../platform/windows/gdi_overlay.zig");
const panel_window = @import("../platform/panel_window.zig");
const topmost = @import("../platform/windows/topmost.zig");
const window_event = @import("../platform/window_event.zig");
const config_mod = @import("../config.zig");
const history = @import("../notifications/history.zig");
const destinations_mod = @import("map/destinations.zig");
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
const drag = @import("drag.zig");
const title_bar = @import("title_bar.zig");
const log = @import("../log.zig");

const Destinations = destinations_mod.Destinations;
const LogoColors = holder_colors.LogoColors;
const MapPanelWindow = window_mod.MapPanelWindow;
const Scene = scene_mod.Scene;
const Snapshot = stats_mod.Snapshot;
const SystemIndex = universe.SystemIndex;
const WindowEvent = window_event.WindowEvent;
const slog = log.Scoped("map_panel");

const MAP_PANEL_WINDOW_CLASS = "EVE_MAP_PANEL_CLASS";
/// While a popup or an Eve Stars call is open, or Ctrl-clicked regions wait for Ctrl's release, as the app's tick can be a second apart.
const PUMP_TIMER_ID: usize = 1;
const PUMP_INTERVAL_MS: u32 = 100;
/// Re-armed by each frame a moving map skips, so where it stopped is still drawn.
const FRAME_TIMER_ID: usize = 2;
const FRAME_CATCH_UP_MS: u32 = 50;
/// While a pin's, kill's or ping's ripple plays; about the shortest a timer goes.
const RIPPLE_TIMER_ID: usize = 3;
const RIPPLE_FRAME_MS: u32 = 16;
/// Shown instead of the real pins while map_panel.show_intel is off.
const NO_PINS: intel_pins.IntelPins = .{};

/// Windows' frame needs a window procedure of its own; X11's panels go through the shared one.
const Class = if (builtin.os.tag == .windows) gdi_overlay.WindowClass(MAP_PANEL_WINDOW_CLASS, mapPanelWindowProc) else panel_window.PanelClass(MapPanel, MAP_PANEL_WINDOW_CLASS, handleOwnEvent);

/// Owns the Map Panel window and its figures: map_panel.show creates the window, and the stats outlive it.
pub const MapPanel = struct {
    /// App's PANEL_HOST.
    host: panel_host.Host,
    window: ?MapPanelWindow = null,
    visibility: panel_look.Visibility = .{},
    /// Windows' move loop, which it runs for the title bar.
    panel_drag: drag.PanelDrag = .{},
    /// X11's drag by the title bar, which the panel runs itself; null while none is held.
    title_drag: ?drag.PointerDrag = null,
    feed: stats_feed.StatsFeed = .{},
    /// Between the stats' fetches, while a running timer shows.
    campaign_feed: campaigns_feed.CampaignsFeed = .{},
    /// The newest figures; owned, freed in deinit.
    stats: ?*Snapshot = null,
    /// The newest alliance logo colours; owned, freed in deinit.
    logo_colors: ?*LogoColors = null,
    /// Changes with each new logo_colors.
    logo_revision: u64 = 0,
    /// App's pins, and the reports the Intel Panel lists, drawn here while it's inside the map; borrowed, outlives the panel.
    intel: ?*const intel_mod.Intel = null,
    /// Holds the Eve Stars token; borrowed, outlives the panel.
    global: ?*const config_mod.Global = null,
    destinations: Destinations = .{},
    traffic: traffic_mod.Traffic = .{},
    kill_feed: zkill_feed.ZkillFeed = .{},
    /// zKillboard's kills within their lifetime.
    kills: zkill.Kills = .{},
    /// What the kills' ships and victims are called; freed in deinit.
    kill_names: zkill.Names = .{},

    /// Creates the window if the context's profile shows it.
    pub fn start(self: *MapPanel, context: panel_host.Context, intel: *const intel_mod.Intel, global: *const config_mod.Global) void {
        self.intel = intel;
        self.global = global;
        panel_lifecycle.sync(self, context);
    }

    /// Only once the feeds' threads have finished; `allocator` is the one update was given.
    pub fn deinit(self: *MapPanel, allocator: std.mem.Allocator) void {
        self.destroyWindow();
        self.feed.deinit(allocator);
        self.campaign_feed.deinit(allocator);
        self.kill_feed.deinit(allocator);
        self.kill_names.deinit(allocator);
        self.destinations.deinit();
        self.traffic.deinit();
        if (self.stats) |snapshot| stats_feed.destroySnapshot(snapshot);
        self.stats = null;
        if (self.logo_colors) |colors| allocator.destroy(colors);
        self.logo_colors = null;
    }

    /// Accounts for the panel's auto-hide settings and the tray-toggle override.
    pub fn isVisible(self: *const MapPanel, config: *const config_mod.Config, any_character_logged_in: bool) bool {
        return self.window != null and self.visibility.allowsFor(&config.map_panel, any_character_logged_in, clock.Ticks.now().ms);
    }

    /// Selects and ripples `system`, opening its region unless that's shown, for an Intel Panel row.
    pub fn showSystem(self: *MapPanel, system: SystemIndex) void {
        const window = if (self.window) |*w| w else return;
        window.pingSystem(system);
        self.redraw();
    }

    /// Keyed on isVisible(), not the window: a visible map is dismissed, and a hidden one is forced on past its auto-hide.
    pub fn toggle(self: *MapPanel, context: panel_host.Context, any_character_logged_in: bool) void {
        if (self.isVisible(&context.store.live, any_character_logged_in)) return self.dismiss();
        panel_lifecycle.show(self, context);
        self.redraw();
    }

    /// Hides the window until the tray or a hotkey shows it, or the app restarts.
    fn dismiss(self: *MapPanel) void {
        self.visibility.dismiss();
        if (self.window) |*window| self.hideWindow(window);
    }

    /// Matches the window to map_panel.show, its position and regions, for a change made in the config dialog or by a new profile.
    pub fn sync(self: *MapPanel, context: panel_host.Context) void {
        panel_lifecycle.sync(self, context);
        if (self.window) |*window| window.followSettings();
    }

    /// For panel_lifecycle.
    pub fn wantsWindow(_: *const MapPanel, config: *const config_mod.Config) bool {
        return config.map_panel.show;
    }

    /// For panel_lifecycle.
    pub fn setShown(_: *const MapPanel, store: *config_mod.ProfileStore, is_shown: bool) void {
        store.update(.{ .map_panel = .{ .show = is_shown } });
    }

    /// Per tick: takes any new figures, then renders the panel or hides it.
    pub fn update(self: *MapPanel, allocator: std.mem.Allocator, io: std.Io, config: *const config_mod.Config, presence: panel_look.Presence) void {
        self.visibility.note(presence, clock.Ticks.now().ms);

        if (self.feed.take()) |fresh| {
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
        if (!self.isVisible(config, presence.any_character_logged_in)) {
            self.hideWindow(window);
            return;
        }
        if (config.map_panel.live_stats) self.feed.poll(allocator, io, clock.Ticks.now());
        if (config.map_panel.show_kills) self.kill_feed.poll(allocator, clock.Ticks.now().ms);
        if (self.stats) |snapshot| {
            if (config.map_panel.live_stats and config.map_panel.show_sov_timers and window.listsRunningTimer(&snapshot.campaigns, clock.unixSecondsNow())) self.campaign_feed.poll(allocator, clock.Ticks.now().ms);
        }
        if (window.hasEveStars()) {
            const now_ms = clock.Ticks.now().ms;
            self.destinations.refreshTargets(allocator, window.evestarsToken(), destinations_mod.TARGETS_SHOWN_STALE_MS, now_ms);
            if (config.map_panel.show_ansiblex) self.destinations.refreshBridges(allocator, window.evestarsToken(), now_ms);
            self.destinations.refreshAvoid(allocator, window.evestarsToken(), destinations_mod.AVOID_STALE_MS, now_ms);
            const span = config.map_panel.traffic_span;
            if (window.showsSpans() and span != .hour) self.traffic.refreshTotals(allocator, window.evestarsToken(), span, now_ms);
            if (config.map_panel.live_stats and config.map_panel.metric == .npc_delta) {
                if (self.stats) |snapshot| self.traffic.refreshNpcHours(allocator, window.evestarsToken(), snapshot, now_ms);
            }
        }
        self.redraw();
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
                self.kills.add(arrived);
            }
        }
        self.kills.prune(clock.unixSecondsNow(), config.map_panel.killLifetimeSeconds());
        // Only the main thread starts a run, so none can start between this check and the reset.
        if (self.kill_names.count() <= zkill.MAX_NAMES or self.kill_feed.isRunning()) return;
        self.kill_names.retainUsed(allocator, &self.kills) catch |err| {
            slog.warn("Failed to drop the names of past kills: {}", .{err});
            return;
        };
        self.kill_feed.resetAsked(allocator, &self.kill_names) catch |err| {
            slog.warn("Failed to forget the names asked for past kills, so known ones may be asked for again: {}", .{err});
        };
    }

    /// For panel_lifecycle.
    pub fn createWindow(self: *MapPanel, context: panel_host.Context) void {
        // Linked to the panel rather than the window, as the window's input reaches the panel's feeds.
        const intel_history = if (self.intel) |intel| &intel.history else null;
        panel_lifecycle.install(MapPanelWindow, &self.window, initWindow(context, intel_history, self.global), self, "Map Panel");
    }

    /// For panel_lifecycle.
    pub fn destroyWindow(self: *MapPanel) void {
        if (self.window) |*window| {
            input.closeSearch(window, self.inputContext(), .hand_back);
            window.deinit();
        }
        self.window = null;
    }

    /// Per tick, and on the pump timer: takes Eve Stars' replies, keeps an open menu's list fresh and closes New Eden once Ctrl is let go.
    fn pump(self: *MapPanel, allocator: std.mem.Allocator) void {
        const now_ms = clock.Ticks.now().ms;
        self.destinations.poll(now_ms);
        self.traffic.poll(self.stats);
        const window = if (self.window) |*w| w else return;
        input.finishChoosingRegions(window);
        if (window.state.menu != null and window.hasEveStars()) self.destinations.refreshTargets(allocator, window.evestarsToken(), destinations_mod.TARGETS_STALE_MS, now_ms);
    }

    /// App's, or none before start.
    fn shownPins(self: *const MapPanel) *const intel_pins.IntelPins {
        const intel = self.intel orelse return &NO_PINS;
        return &intel.pins;
    }

    /// Also from the window's own input, since the tick can be a second apart with no clients running.
    fn redraw(self: *MapPanel) void {
        const window = if (self.window) |*w| w else return;
        setPumping(window, window.state.isPopupOpen() or self.destinations.isWaiting() or self.traffic.isWaiting() or window.state.is_choosing_regions);
        var scene: Scene = .{
            .stats = self.stats,
            .logo_colors = self.logo_colors,
            .logo_revision = self.logo_revision,
            .pins = if (window.config.map_panel.show_intel) self.shownPins() else &NO_PINS,
            .destinations = &self.destinations,
            .traffic = &self.traffic,
            .now_seconds = clock.unixSecondsNow(),
        };
        if (window.config.map_panel.show_kills) {
            scene.kills = &self.kills;
            scene.kill_names = &self.kill_names;
        }
        if (self.host.roster()) |roster| {
            scene.clients = roster.clients.items;
            scene.active_source = roster.active;
        }
        window.render(scene) catch |err| {
            slog.err("Failed to render Map Panel window: {}", .{err});
        };
        setRippling(window, window.hasRipple(scene, clock.Ticks.now().ms));
    }

    /// Closes the popups and stops the timers, whose redraws would re-show the hidden panel.
    fn hideWindow(self: *MapPanel, window: *MapPanelWindow) void {
        if (!window.panel.isShown()) return;
        input.closePopup(window, self.inputContext(), .keyboard_gone);
        setPumping(window, false);
        setRippling(window, false);
        window.panel.stopTimer(FRAME_TIMER_ID);
        window.hide();
    }

    /// Not while hidden, as a frame would re-show the panel: a message can follow hideWindow, such as the close button's mouse leave.
    fn redrawAfterInput(self: *MapPanel) void {
        const window = if (self.window) |*w| w else return;
        if (!window.panel.isShown()) return;
        self.redraw();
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

    /// False for an event left to the OS.
    fn handle(self: *MapPanel, window: *MapPanelWindow, event: WindowEvent) bool {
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
                    PUMP_TIMER_ID => self.pump(window.panel.panelAllocator()),
                    else => {},
                }
                self.redrawAfterInput();
            },
            .close_requested => self.dismiss(),
            .pointer_move, .pointer_leave, .left_press, .left_release, .right_press, .right_release, .capture_lost, .wheel, .key_press, .text_input, .focus_lost, .set_cursor, .caption_double_click => {
                const response = input.handleEvent(window, self.inputContext(), event) orelse {
                    if (bar.needs_redraw) self.redrawAfterInput();
                    return false;
                };
                self.respond(if (bar.needs_redraw and response == .none) .redraw else response);
            },
        }
        return true;
    }

    /// Unless the map's position is locked; on X11, where the title bar's presses reach the panel.
    fn startTitleDrag(self: *MapPanel, window: *MapPanelWindow) void {
        if (window.config.map_panel.lock_position) return;
        self.title_drag = drag.PointerDrag.begin(&window.panel);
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
            else => return false,
        }
        return true;
    }

    fn inputContext(self: *MapPanel) input.Context {
        return .{ .destinations = &self.destinations, .host = self.host };
    }
};

fn initWindow(context: panel_host.Context, intel_history: ?*const history.NotificationHistory, global: ?*const config_mod.Global) !MapPanelWindow {
    try Class.register(context.instance);
    return MapPanelWindow.init(context, MAP_PANEL_WINDOW_CLASS, intel_history, global);
}

fn setPumping(window: *MapPanelWindow, is_wanted: bool) void {
    setTimerRunning(&window.panel, &window.is_pumping, PUMP_TIMER_ID, PUMP_INTERVAL_MS, is_wanted) catch |err| slog.warn("Failed to start the Map Panel's timer, so Eve Stars' replies wait for the tick: {}", .{err});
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

/// X11's panels' input, through PanelClass.
fn handleOwnEvent(map_panel: *MapPanel, event: WindowEvent) bool {
    const window = if (map_panel.window) |*open| open else return false;
    return map_panel.handle(window, event);
}

/// Nothing until the window is attached.
fn titleBarFrameOutcome(owner: ?*MapPanel, hwnd: win32.HWND, msg: win32.UINT, wParam: win32.WPARAM, lParam: win32.LPARAM) title_bar.Outcome {
    const map_panel = owner orelse return .{};
    const window = if (map_panel.window) |*open| open else return .{};
    return window.title_bar.handleFrameMessage(hwnd, msg, wParam, lParam);
}

fn mapPanelWindowProc(hwnd: win32.HWND, msg: win32.UINT, wParam: win32.WPARAM, lParam: win32.LPARAM) callconv(.c) win32.LRESULT {
    if (msg == win32.WM_NCCALCSIZE) return panel_window.calcClientArea(hwnd, wParam, lParam);
    // Being activated lifts it over every topmost window, the settings window included.
    if (msg == win32.WM_ACTIVATE and wParam & 0xFFFF != win32.WA_INACTIVE) topmost.restoreCeiling();
    // Messages sent while the window is created come before it's attached.
    const owner = panel_window.ownerOf(MapPanel, hwnd);
    const frame_outcome = titleBarFrameOutcome(owner, hwnd, msg, wParam, lParam);
    if (frame_outcome.needs_redraw) {
        if (owner) |map_panel| map_panel.redrawAfterInput();
    }
    if (frame_outcome.result) |result| return result;
    // The title bar hit-tests the frame.
    if (msg != win32.WM_NCHITTEST) {
        const thumbnail_set = if (owner) |map_panel| map_panel.host.thumbnail_set() else null;
        const panel_drag = if (owner) |map_panel| &map_panel.panel_drag else null;
        if (drag.handleMessage(panel_drag, thumbnail_set, hwnd, msg, wParam, lParam)) |result| return result;
    }
    const map_panel = owner orelse return win32.DefWindowProcA(hwnd, msg, wParam, lParam);
    const window = if (map_panel.window) |*open| open else return win32.DefWindowProcA(hwnd, msg, wParam, lParam);
    switch (msg) {
        win32.WM_SYSCOMMAND => {
            // A title bar drag asks to move by this, so a locked map stays put; sizing still works.
            if (wParam & 0xFFF0 == win32.SC_MOVE and window.config.map_panel.lock_position) return 0;
            return win32.DefWindowProcA(hwnd, msg, wParam, lParam);
        },
        win32.WM_GETMINMAXINFO => {
            window.limitSize(win32.lparamToPtr(win32.MINMAXINFO, lParam));
            return 0;
        },
        else => {},
    }
    const event = event_decoder.fromMessage(msg, wParam, lParam) orelse return win32.DefWindowProcA(hwnd, msg, wParam, lParam);
    if (!map_panel.handle(window, event)) return win32.DefWindowProcA(hwnd, msg, wParam, lParam);
    return event_decoder.handledResult(event);
}
