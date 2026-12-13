//! The running app: owns every long-lived subsystem, rebuilds them on a profile switch or Save, and runs each tick.
const std = @import("std");
const builtin = @import("builtin");
const win32 = @import("platform/win32.zig");
const clock = @import("platform/clock.zig");
const mailbox_mod = @import("platform/mailbox.zig");
const window_id = @import("platform/window_id.zig");
const protocol_handler = @import("platform/protocol_handler.zig");
const run_on_startup = @import("platform/run_on_startup.zig");
const config = @import("config.zig");
const scout_mod = @import("clients/scout.zig");
const roster_mod = @import("clients/roster.zig");
const auto_colors_mod = @import("clients/auto_colors.zig");
const exclusions_mod = @import("clients/exclusions.zig");
const auto_move_mod = @import("clients/auto_move.zig");
const actions = @import("clients/actions.zig");
const taskbar = @import("clients/taskbar.zig");
const activation = @import("control/activation.zig");
const auto_minimize = @import("control/auto_minimize.zig");
const focus_mod = @import("control/focus.zig");
const restart = @import("control/restart.zig");
const thumbnail_input = @import("control/thumbnail_input.zig");
const tick_pace = @import("control/tick_pace.zig");
const set = @import("thumbnail/set.zig");
const hotkeys = @import("hotkeys/manager.zig");
const commands_mod = @import("hotkeys/commands.zig");
const cycling = @import("hotkeys/cycling.zig");
const membership = @import("hotkeys/membership.zig");
const hook_bindings = @import("hotkeys/hook_bindings.zig");
const hooks = @import("hotkeys/hooks.zig");
const launch = @import("hotkeys/launch.zig");
const paste_upload = @import("hotkeys/paste_upload.zig");
const profile_switch = @import("hotkeys/profile_switch.zig");
const center = @import("notifications/center.zig");
const alert_effects = @import("notifications/alert_effects.zig");
const notifier_mod = @import("notifications/notifier.zig");
const intel_mod = @import("map/intel.zig");
const list_view = @import("panels/list_view.zig");
const history_panel_mod = @import("panels/history_panel.zig");
const intel_panel_mod = @import("panels/intel_panel.zig");
const map_panel_mod = @import("panels/map_panel.zig");
const panel_host = @import("panels/panel_host.zig");
const panel_look = @import("panels/panel_look.zig");
const chatlog = @import("chatlog.zig");
const character_ids_mod = @import("chatlog/character_ids.zig");
const runtime = @import("activity/runtime.zig");
const ores = @import("activity/ores.zig");
const ore_prices_mod = @import("activity/ore_prices.zig");
const travel_left_behind = @import("travel/left_behind.zig");
const cpu_priority_mod = @import("performance/cpu_priority.zig");
const tray = @import("tray.zig");
const dialog_host = @import("dialog/dialog_host.zig");
const schedule = @import("util/schedule.zig");
const detached = @import("util/detached.zig");
const app_state = @import("diagnostics/app_state.zig");
const state_file = @import("diagnostics/state_file.zig");
const events = @import("events.zig");
const log = @import("log.zig");

const CharacterIds = character_ids_mod.CharacterIds;
const ThumbnailSet = set.ThumbnailSet;
const HotkeyManager = hotkeys.HotkeyManager;
const Recorders = app_state.Recorders;
const slog = log.Scoped("app");

/// Timed, not counted in ticks, so a slower scan interval doesn't stretch it.
const FORCED_SCAN_INTERVAL_MS: u64 = 1000;
/// With nothing happening, the tick only keeps up with the forced scan.
const IDLE_TICK_INTERVAL_MS: win32.UINT = FORCED_SCAN_INTERVAL_MS;
const TRAVEL_CHECK_INTERVAL_MS: u64 = 2000;
/// How often the saved ore prices' age is checked; also how soon a failed refresh is tried again.
const PRICE_CHECK_INTERVAL_MS: u64 = std.time.ms_per_hour;
const PROFILE_NAME_BUFFER_SIZE = 256;
/// Enough for a request finishing as the app exits, without holding exit up; past it, the process ends rather than returning.
const DETACHED_EXIT_WAIT_MS = 2000;
/// What the panels ask of App, which they can't import.
pub const PANEL_HOST: panel_host.Host = .{
    .thumbnail_set = currentThumbnailSet,
    .roster = currentRoster,
    .exclusions = currentExclusions,
    .run = runPanelRequest,
};
/// What the configuration window asks of App, which it can't import.
pub const DIALOG_HOST: dialog_host.Host = .{
    .thumbnail_set = currentThumbnailSet,
    .notifier = currentNotifier,
    .mailbox = currentMailbox,
    .save = saveDialogSettings,
    .switch_profile = switchDialogProfile,
    .run = runDialogRequest,
};

/// Windows' module handle, which panels make their windows with; nothing on Linux, which needs none.
pub const Instance = if (builtin.os.tag == .windows) win32.HINSTANCE else void;

/// What loadFromDisk reads before App is built.
pub const Loaded = struct {
    global_settings: config.Global,
    character_ids: CharacterIds,
    store: config.ProfileStore,
};

/// App's parts that outlive a thumbnail set rebuild, a Save and a profile switch.
pub const Persistent = struct {
    /// Synced from Scout each tick.
    roster: roster_mod.Roster,
    /// Unique system and character colours.
    auto_colors: auto_colors_mod.AutoColorStore,
    exclusions: exclusions_mod.Exclusions,
    check_marks: exclusions_mod.Exclusions,
    /// So a client still loading through a profile switch is still corrected.
    auto_move: auto_move_mod.Verifier,
    notifications: center.NotificationCenter = .{},
    /// Lists `notifications`' history.
    history_panel: history_panel_mod.HistoryPanel = .{},
    /// The pins and reports the Map Panel, Intel Panel and thumbnails show.
    intel: intel_mod.Intel = .{},
    map_panel: map_panel_mod.MapPanel,
    /// Lists `intel`'s reports.
    intel_panel: intel_panel_mod.IntelPanel = .{},
    /// Reset when another profile is loaded.
    auto_minimizer: auto_minimize.AutoMinimizer,
    cpu_priority: cpu_priority_mod.CpuPriority,
    /// Its thread can outlive a Save or the configuration window that started it.
    ore_prices: ore_prices_mod.Fetcher,
};

/// The parts control/restart.zig rebuilds, so never cache them elsewhere; read them from here each time.
pub const Rebuilt = struct {
    thumbnail_set: ?*ThumbnailSet = null,
    /// Non-null only while the view mode shows the client list: made and dropped with `thumbnail_set`, and by followViewMode.
    list_window: ?list_view.ListWindow = null,
    hotkey_manager: ?*HotkeyManager = null,
    /// Rebuilt only when a reload changes the log folders.
    chatlog_monitor: ?*chatlog.Monitor = null,
};

/// start brings its subsystems up and deinit tears them down; main thread only.
pub const App = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    store: config.ProfileStore,
    global_settings: config.Global,
    character_ids: CharacterIds,
    /// Its WinEvent hooks find it once start calls listenForEvents, after which App mustn't move.
    scout: scout_mod.Scout,
    persistent: Persistent,
    rebuilt: Rebuilt = .{},
    instance: Instance,
    /// Each cycle command's position; reset whenever the hotkey manager is recreated, after a Save or profile switch.
    cycle: cycling.CycleState = .{},
    focus: focus_mod.Tracker = .{},
    trackers: runtime.Trackers,
    /// Windows' hidden window whose WM_TIMER drives the tick; null on Linux, whose tick runs on the EventLoop.
    timer_hwnd: ?win32.HWND = null,
    /// Where the tick's timer and the background threads' events go; null until start.
    main_mailbox: ?mailbox_mod.Mailbox = null,
    /// Set by requestExit on Linux, where the event loop checks it; Windows quits its message loop instead.
    has_exit_request: bool = false,
    tray_icon: ?tray.Icon = null,
    /// Null until the dialog has started.
    dialog: ?dialog_host.DialogHooks = null,
    pending_profile_buffer: [PROFILE_NAME_BUFFER_SIZE]u8 = undefined,
    /// Borrows from pending_profile_buffer.
    pending_profile: ?[]const u8 = null,
    last_forced_scan: clock.Ticks = .{},
    tick_interval_ms: win32.UINT = 0,
    /// Zero until the first wake; the tick runs at the scan interval for tick_pace.AWAKE_MS after it.
    last_wake: clock.Ticks = .{},
    last_travel_check: clock.Ticks = .{},
    /// Zero until the first tick, so that tick checks at once.
    last_price_check: clock.Ticks = .{},
    /// The ThumbnailSet.placementHash the open dialog was last redrawn for.
    thumbnail_placement_hash: u64 = 0,
    /// What every client was last marked for the taskbar; null until the first tick and after Explorer restarts, which forgets the marks.
    taskbar_marks: ?bool = null,
    /// Null unless the end-to-end tests asked for it.
    state_report: ?state_file.StateFile = null,
    /// Owned; null unless state_report is set.
    recorders: ?*Recorders = null,

    /// Takes ownership of `loaded`, which deinit frees.
    pub fn init(allocator: std.mem.Allocator, io: std.Io, instance: Instance, loaded: Loaded) App {
        return .{
            .allocator = allocator,
            .io = io,
            .instance = instance,
            .store = loaded.store,
            .global_settings = loaded.global_settings,
            .character_ids = loaded.character_ids,
            .persistent = .{
                .roster = .init(allocator),
                .auto_colors = .init(allocator, io),
                .exclusions = .init(allocator),
                .check_marks = .init(allocator),
                .auto_move = .init(allocator),
                .map_panel = .{ .host = PANEL_HOST },
                .auto_minimizer = .init(allocator),
                .cpu_priority = .init(allocator),
                .ore_prices = .init(allocator),
            },
            .trackers = .init(allocator, io),
            .scout = .init(allocator),
            .state_report = .init(if (config.environMap()) |environ_map| environ_map.get(state_file.ENVIRONMENT_VARIABLE) else null),
        };
    }

    /// Everything the entry point doesn't set up itself, built by the restart plan from nothing running; once, before the message loop.
    /// `timer_hwnd`: Windows' timer window, which hosts the tray icon; null on Linux.
    pub fn start(self: *App, main_mailbox: mailbox_mod.Mailbox, timer_hwnd: ?win32.HWND) !void {
        self.main_mailbox = main_mailbox;
        self.timer_hwnd = timer_hwnd;
        self.store.live.logSettings();
        if (self.state_report != null) self.startRecorders();
        self.persistent.history_panel.start(self.panelContext(), .{ .host = PANEL_HOST, .history = &self.persistent.notifications.history });
        self.persistent.intel_panel.start(self.panelContext(), .{ .host = PANEL_HOST, .history = &self.persistent.intel.history });
        self.persistent.map_panel.start(self.panelContext(), &self.persistent.intel, &self.global_settings);
        if (builtin.os.tag == .windows) self.focus.start();
        self.scout.listenForEvents(wakeFromEvent);
        if (builtin.os.tag == .windows) {
            if (timer_hwnd) |hwnd| self.tray_icon = try tray.Icon.init(self.allocator, hwnd);
        } else {
            self.tray_icon = tray.Icon.init(self.allocator) catch |err| blk: {
                slog.warn("Failed to make the tray icon, so the app runs without one: {}", .{err});
                break :blk null;
            };
        }
        try restart.run(self, null, null);
        if (self.rebuilt.chatlog_monitor) |monitor| {
            for (self.store.live.characters.items) |character_config| {
                monitor.resolveCharacterId(character_config.name) catch |err| {
                    slog.warn("Failed to queue ID backfill for '{s}': {}", .{ character_config.name, err });
                };
            }
        }
        // Clients already running never show up in a tick's changes.
        self.followClientLogFolders(self.scout.getWindows());
        // Only the tick's syncs move and minimize clients that joined, so these, already running, stay put unless asked.
        if (self.store.live.auto_move_position.move_on_startup) self.moveClientsToSavedPositions();
        self.wake();
    }

    /// Safe after a startup that failed partway, but only once background threads have finished.
    pub fn deinit(self: *App) void {
        // Each part goes before what it borrows.
        if (self.mailbox()) |main_mailbox| events.Timer.tick.stop(main_mailbox);
        self.destroyHotkeyManager();
        if (self.tray_icon) |*icon| icon.deinit();
        self.tray_icon = null;
        // Before the timer window, which its hide timer runs on.
        self.focus.deinit(self.mailbox());
        if (builtin.os.tag == .windows) {
            if (self.timer_hwnd) |timer_hwnd| _ = win32.DestroyWindow(timer_hwnd);
        }
        self.timer_hwnd = null;
        // Before the trackers, which its worker thread writes to.
        self.destroyChatlogMonitor();
        self.trackers.deinit();
        self.destroyThumbnailSet();
        self.persistent.auto_minimizer.deinit();
        if (builtin.os.tag == .windows) self.persistent.cpu_priority.deinit();
        self.persistent.ore_prices.deinit();
        self.cycle.deinit(self.allocator);
        self.persistent.auto_move.deinit();
        self.persistent.exclusions.deinit();
        self.persistent.check_marks.deinit();
        self.persistent.auto_colors.deinit();
        // Explorer would otherwise keep hiding the taskbar behind clients after the app has gone.
        if (builtin.os.tag == .windows and self.taskbar_marks == true) taskbar.markClients(self.persistent.roster.clients.items, .all, false);
        self.persistent.roster.deinit();
        self.scout.deinit();
        self.persistent.map_panel.deinit(self.allocator);
        self.persistent.history_panel.deinit();
        self.persistent.intel_panel.deinit();
        self.persistent.notifications.deinit(self.allocator);
        self.store.deinit();
        self.character_ids.deinit();
        self.global_settings.deinit();
        if (self.state_report) |*report| report.deinit(self.allocator);
        self.stopRecorders();
    }

    fn startRecorders(self: *App) void {
        const recorders = Recorders.create(self.allocator) catch |err| {
            slog.warn("Failed to start recording renders for the state file: {}", .{err});
            return;
        };
        self.recorders = recorders;
        self.persistent.notifications.alert_effects.play_counts = &recorders.plays;
    }

    fn stopRecorders(self: *App) void {
        const recorders = self.recorders orelse return;
        self.recorders = null;
        self.persistent.notifications.alert_effects.play_counts = null;
        recorders.destroy(self.allocator);
    }

    /// Shows alerts on the roster's clients, with or without a thumbnail set.
    pub fn notifier(self: *App) notifier_mod.Notifier {
        return .{
            .allocator = self.allocator,
            .config = &self.store.live,
            .auto_colors = &self.persistent.auto_colors,
            .records = self.persistent.notifications.records(),
            .alert_effects = &self.persistent.notifications.alert_effects,
            .roster = &self.persistent.roster,
            .intel = &self.persistent.intel,
        };
    }

    /// What every user command, from a hotkey, the tray or a protocol link, runs through; needs no hotkey manager.
    pub fn commands(self: *App) commands_mod.Commands {
        return .{
            .allocator = self.allocator,
            .config = &self.store.saved,
            .store = &self.store,
            .global_settings = &self.global_settings,
            .live_global = if (self.dialog) |dialog| dialog.live_global() else &self.global_settings,
            .scout = &self.scout,
            .exclusions = &self.persistent.exclusions,
            .check_marks = &self.persistent.check_marks,
            .notified_queue = &self.persistent.notifications.notified_queue,
            .notifier = self.notifier(),
            .roster = &self.persistent.roster,
            .cycle = &self.cycle,
            .mailbox = self.mailbox(),
        };
    }

    /// After a client was focused by hand: every cycle continues from it.
    pub fn syncCyclesToFocused(self: *App, character_name: []const u8, window: window_id.WindowId) void {
        if (!cycling.syncToFocusedCharacter(&self.commands(), character_name, window)) return;
        if (self.rebuilt.hotkey_manager) |manager| manager.syncCharacterCursors(character_name);
    }

    pub fn panelContext(self: *App) panel_host.Context {
        return .{ .allocator = self.allocator, .store = &self.store, .auto_colors = &self.persistent.auto_colors, .instance = self.instance };
    }

    pub fn dialogContext(self: *App) dialog_host.Context {
        return .{
            .allocator = self.allocator,
            .io = self.io,
            .store = &self.store,
            .global_settings = &self.global_settings,
            .scout = &self.scout,
            .character_ids = &self.character_ids,
            .ore_prices = &self.persistent.ore_prices,
        };
    }

    /// Null until start.
    pub fn mailbox(self: *const App) ?mailbox_mod.Mailbox {
        return self.main_mailbox;
    }

    /// Deferred to the next message-loop turn, since the switch would tear down the caller; copies `profile_name`.
    pub fn requestProfileSwitch(self: *App, profile_name: []const u8) void {
        if (profile_name.len > self.pending_profile_buffer.len) {
            slog.err("Failed to switch to profile '{s}': name too long", .{profile_name});
            return;
        }
        const main_mailbox = self.mailbox() orelse {
            slog.err("Failed to switch profile: the main loop isn't ready", .{});
            return;
        };
        @memcpy(self.pending_profile_buffer[0..profile_name.len], profile_name);
        self.pending_profile = self.pending_profile_buffer[0..profile_name.len];
        events.AppEvent.post(.switch_profile, main_mailbox) catch |err| {
            slog.err("Failed to switch to profile '{s}': the switch couldn't be queued: {}", .{ profile_name, err });
            self.pending_profile = null;
        };
    }

    pub fn runPendingProfileSwitch(self: *App) void {
        const pending = self.pending_profile orelse return;
        self.pending_profile = null;
        // Copied out, so a switch requested while this one runs can't overwrite the name in use.
        var name_buffer: [PROFILE_NAME_BUFFER_SIZE]u8 = undefined;
        const name = name_buffer[0..pending.len];
        @memcpy(name, pending);
        slog.info("Switching to profile: {s}", .{name});
        self.switchProfile(name);
    }

    pub fn switchProfile(self: *App, profile_name: []const u8) void {
        self.reloadWithProfile(profile_name) catch |err| {
            slog.err("Failed to switch to profile '{s}': {}", .{ profile_name, err });
        };
    }

    /// The configuration window's Save; see dialog_host.Host.save.
    fn saveSettings(self: *App, save: dialog_host.Save) !void {
        if (save.is_profile_dirty) try self.store.commit();
        if (!save.is_profile_dirty and save.global_draft == null) return;
        // Adopting swaps in the replaced values, which a restart failing after it would otherwise leave in the window's draft.
        var draft_copy: ?config.Global = if (save.global_draft) |draft| try draft.clone(self.allocator) else null;
        defer if (draft_copy) |*copy| copy.deinit();
        try restart.run(self, null, if (draft_copy) |*copy| copy else null);
        if (save.global_draft == null) return;

        try self.global_settings.save(self.io);
        applyGlobalSettings(self.allocator, self.io, &self.global_settings);
    }

    /// On ore_prices_fetched: a refresh is saved, then every result goes to the configuration window.
    pub fn applyFetchedOrePrices(self: *App) void {
        var next = self.persistent.ore_prices.takeAll();
        while (next) |fetched| {
            next = fetched.next;
            defer fetched.deinit();
            switch (fetched.origin) {
                .button => {},
                .stale => if (!self.adoptOrePrices(fetched)) continue,
            }
            if (self.dialog) |dialog| dialog.use_fetched_ore_prices(fetched);
        }
    }

    /// Returns false once it has logged why it didn't; the chatlog worker reads the prices, so it's paused meanwhile.
    fn adoptOrePrices(self: *App, fetched: *const ore_prices_mod.Fetched) bool {
        // The fetch's thread logged the failure.
        if (fetched.has_failed) return false;
        if (fetched.prices.len == 0) {
            slog.warn("Failed to refresh ore prices: ESI had none of them", .{});
            return false;
        }
        const paused = self.pauseChatlogWorker();
        defer if (paused) |monitor| monitor.startWorkerThread() catch |err| {
            slog.err("Failed to restart the chatlog worker after refreshing ore prices: {}", .{err});
        };
        self.storeOrePrices(fetched) catch |err| {
            slog.err("Failed to save the refreshed ore prices: {}", .{err});
            return false;
        };
        slog.info("Refreshed {d} of {d} ore price(s)", .{ fetched.prices.len, ore_prices_mod.NAMES.len });
        return true;
    }

    fn storeOrePrices(self: *App, fetched: *const ore_prices_mod.Fetched) !void {
        for (fetched.prices) |price| try self.global_settings.setOrePrice(price.name, price.price);
        self.global_settings.ore_prices_fetched_at_seconds = fetched.fetched_at_seconds;
        try self.global_settings.save(self.io);
    }

    /// The monitor whose worker was running, for the caller to start again.
    fn pauseChatlogWorker(self: *const App) ?*chatlog.Monitor {
        const monitor = self.rebuilt.chatlog_monitor orelse return null;
        if (monitor.worker_thread == null) return null;
        monitor.stopWorkerThread();
        return monitor;
    }

    /// After a dialog edit to the live profile.
    fn onLiveProfileEdited(self: *App, layout: dialog_host.LiveLayout) void {
        self.persistent.roster.refreshConfig(&self.store.live, &self.persistent.auto_colors, .all);
        self.syncPanels();
        self.followViewMode();
        self.restyleThumbnails(layout);
        const thumbnail_set = self.rebuilt.thumbnail_set orelse return;
        // Remakes the thumbnails followViewMode dropped, once a mode shows them again.
        thumbnail_set.populate(self.scout.getWindows());
    }

    /// The thumbnails and client list, after the running profile changed under them; `layout` is which places the change can have moved.
    pub fn restyleThumbnails(self: *App, layout: dialog_host.LiveLayout) void {
        const thumbnail_set = self.rebuilt.thumbnail_set orelse return;
        if (self.rebuilt.list_window) |*list_window| list_window.sync();
        thumbnail_set.refreshAllThumbnailConfigCaches();
        // Moved before redrawing, so a re-shown thumbnail doesn't flash in its old place.
        switch (layout) {
            .none => {},
            .spaces => thumbnail_set.reflowIfSpacesActive(),
            .all => thumbnail_set.repositionAllThumbnails(),
        }
        thumbnail_set.refreshAllThumbnailVisuals();
        if (self.rebuilt.list_window) |*list_window| list_window.redraw();
    }

    /// Applies the view mode in place: adds or removes the client list, and drops thumbnails for a mode without them, which populate remakes.
    pub fn followViewMode(self: *App) void {
        const thumbnail_set = self.rebuilt.thumbnail_set orelse return;
        const view_mode = self.store.live.display.view_mode;
        if (thumbnail_set.view_mode == view_mode) return;
        thumbnail_set.followViewMode(view_mode);
        if (!view_mode.showsClientList()) {
            self.destroyListWindow();
        } else if (self.rebuilt.list_window == null) {
            self.createListWindow();
        }
        slog.info("Switched the thumbnails to view mode {s}", .{@tagName(view_mode)});
    }

    pub fn tick(self: *App) void {
        log.flushConsole();
        const tick_start = clock.Ticks.now();
        const should_force_scan = schedule.nextTickWouldBeLate(tick_start.elapsedSince(self.last_forced_scan), FORCED_SCAN_INTERVAL_MS, self.tick_interval_ms);
        if (should_force_scan) self.last_forced_scan = tick_start;
        if (self.tray_icon) |*icon| icon.retryIfMissing(tick_start);
        // Checked each tick rather than on Save, so an alert still playing then can finish first.
        if (should_force_scan) alert_effects.releaseUnused(&self.store.live);

        var scout_result = self.scout.update(should_force_scan, self.store.saved.window_filters.items);
        defer scout_result.deinit(self.allocator);
        // A client joining, leaving or logging in or out sets off follow-ups that the next ticks finish.
        const has_client_changes = scout_result.windows.len != self.persistent.roster.clients.items.len or scout_result.name_changes.items.len > 0 or scout_result.closed_windows.items.len > 0;
        if (has_client_changes) self.last_wake = tick_start;
        self.discoverWindows(&scout_result);
        self.updateThumbnails(&scout_result, tick_start);
        self.ingestLogs(&scout_result);
        self.updatePanels(scout_result.windows, tick_start);
        self.checkOrePrices(scout_result.windows, tick_start);
        if (has_client_changes) self.followClientLogFolders(scout_result.windows);
        self.scheduleNextTick(scout_result.windows.len);
        self.publishState();
    }

    /// Off Windows, EVE's Wine prefix is a guess until a client runs; waits while the settings window is open, whose Save would undo it.
    fn followClientLogFolders(self: *App, windows: []const scout_mod.EveWindow) void {
        if (builtin.os.tag == .windows) return;
        if (self.dialog) |dialog| {
            if (dialog.is_open()) return;
        }
        if (!self.global_settings.chatlog.hasMissingDir(self.io)) return;
        var draft = self.global_settings.clone(self.allocator) catch |err| {
            slog.warn("Failed to copy the settings to follow a client's log folders: {}", .{err});
            return;
        };
        defer draft.deinit();
        for (windows) |window| {
            const changed = draft.chatlog.followClient(self.allocator, self.io, window.process_id) catch |err| {
                slog.warn("Failed to find the log folders of process {d}: {}", .{ window.process_id, err });
                continue;
            };
            if (changed) break;
        } else return;
        slog.info("Following a client's log folders: '{s}' and '{s}'", .{ draft.chatlog.chatlog_dir, draft.chatlog.gamelog_dir });
        restart.run(self, null, &draft) catch |err| {
            slog.err("Failed to switch to a client's log folders: {}", .{err});
            return;
        };
        self.global_settings.save(self.io) catch |err| {
            slog.err("Failed to save the client's log folders: {}", .{err});
        };
    }

    /// First, since every later phase reads the roster it syncs.
    fn discoverWindows(self: *App, scout_result: *const scout_mod.UpdateResult) void {
        self.syncRoster(scout_result.windows);
        if (builtin.os.tag == .windows) self.persistent.cpu_priority.update(&self.global_settings.cpu_priority, &self.store.live, scout_result.windows, clock.Ticks.now());
        self.followNewClients();
        if (builtin.os.tag == .windows) self.syncTaskbarMarks();
        if (self.persistent.roster.clients.items.len == 0) self.persistent.auto_colors.flush();
        self.clearLoggedOutMarks(scout_result.name_changes.items);
        // The Characters tab marks who's logged in, which only a login, logout or closed client changes.
        if (scout_result.name_changes.items.len > 0 or scout_result.closed_windows.items.len > 0) {
            if (self.dialog) |dialog| dialog.redraw();
        }
        if (self.rebuilt.hotkey_manager) |manager| manager.syncFocusFilter(scout_result.windows);
        if (builtin.os.tag == .windows) hook_bindings.logFailedPosts();
        focus_mod.afterActiveRefresh(self, scout_result.name_changes.items);
    }

    /// After discoverWindows; the thumbnails, the client list and auto-minimize.
    fn updateThumbnails(self: *App, scout_result: *const scout_mod.UpdateResult, tick_start: clock.Ticks) void {
        self.persistent.roster.expireAlerts(clock.Ticks.now());
        const dragged = if (self.rebuilt.thumbnail_set) |thumbnail_set| thumbnail_set.draggedSource() else null;
        self.persistent.roster.refreshMinimized(dragged);
        if (self.rebuilt.thumbnail_set) |thumbnail_set| {
            thumbnail_set.updateConnections(&self.persistent.intel.pins, tick_start.ms);
            thumbnail_set.update(scout_result.windows, scout_result.closed_windows.items, scout_result.name_changes.items);
            thumbnail_set.checkHoverZoom();
            self.redrawDialogIfThumbnailsMoved(thumbnail_set);
        }
        self.renderListWindow();
        self.persistent.auto_minimizer.check(&self.store.live, self.persistent.roster.clients.items, self.persistent.roster.active, dragged);
    }

    /// Delivers what the chatlog worker found since the last tick.
    fn ingestLogs(self: *App, scout_result: *const scout_mod.UpdateResult) void {
        const monitor = self.rebuilt.chatlog_monitor orelse return;
        monitor.update(scout_result) catch |err| {
            slog.err("Failed to update Chatlog Monitor: {}", .{err});
        };
        var findings = monitor.drain();
        defer findings.deinit(self.allocator);
        self.deliverChatlogFindings(&findings);
    }

    /// On chatlog_findings: what the worker just found, shown now rather than on the next tick.
    pub fn showChatlogFindings(self: *App) void {
        const monitor = self.rebuilt.chatlog_monitor orelse return;
        var findings = monitor.drain();
        defer findings.deinit(self.allocator);
        if (findings.isEmpty()) return;
        self.deliverChatlogFindings(&findings);
        self.updateAlertPanels(self.panelPresence());
        if (self.rebuilt.thumbnail_set) |thumbnail_set| thumbnail_set.renderDirtyThumbnails(null);
        self.renderListWindow();
    }

    fn renderListWindow(self: *App) void {
        const list_window = if (self.rebuilt.list_window) |*list_window| list_window else return;
        list_window.render(&self.persistent.roster, list_view.viewOf(self.rebuilt.thumbnail_set)) catch |err| {
            slog.err("Failed to render list window: {}", .{err});
        };
    }

    /// After ingestLogs, so the panels list its alerts this tick; also the trackers and Travel Mode.
    fn updatePanels(self: *App, windows: []const scout_mod.EveWindow, tick_start: clock.Ticks) void {
        const presence = self.panelPresence();
        self.persistent.map_panel.update(self.allocator, self.io, &self.store.live, presence);
        self.updateAlertPanels(presence);

        self.trackers.tick(&self.store.live, windows, tick_start, self.tick_interval_ms, &self.notifier());
        // The trackers' pushed stats mark thumbnails dirty.
        if (self.rebuilt.thumbnail_set) |thumbnail_set| thumbnail_set.renderDirtyThumbnails(null);

        if (schedule.isDue(tick_start.elapsedSince(self.last_travel_check), TRAVEL_CHECK_INTERVAL_MS, self.tick_interval_ms)) {
            self.last_travel_check = tick_start;
            travel_left_behind.check(&self.notifier(), &self.persistent.exclusions, tick_start);
        }
    }

    /// The History and Intel panels; after ingestLogs, so they list this tick's alerts.
    fn updateAlertPanels(self: *App, presence: panel_look.Presence) void {
        self.persistent.history_panel.update(&self.store.live, presence);
        self.persistent.intel_panel.update(&self.store.live, presence);
    }

    /// Matches every panel to the running profile, after a dialog edit or a new profile.
    pub fn syncPanels(self: *App) void {
        const context = self.panelContext();
        self.persistent.map_panel.sync(context);
        self.persistent.history_panel.sync(context);
        self.persistent.intel_panel.sync(context);
    }

    /// Once the saved prices are older than ore_price_refresh allows, and only with no client open, so it never competes with the game.
    fn checkOrePrices(self: *App, windows: []const scout_mod.EveWindow, tick_start: clock.Ticks) void {
        // Before the hourly gate, so prices gone stale meanwhile are fetched as soon as the last client closes.
        if (scout_mod.anyEveClient(windows)) return;
        if (!schedule.isDue(tick_start.elapsedSince(self.last_price_check), PRICE_CHECK_INTERVAL_MS, self.tick_interval_ms)) return;
        self.last_price_check = tick_start;
        const max_age_seconds = self.global_settings.ore_price_refresh.maxAgeSeconds() orelse return;
        const fetched_at_seconds = self.global_settings.ore_prices_fetched_at_seconds;
        if (!ores.arePricesStale(fetched_at_seconds, std.Io.Timestamp.now(self.io, .real).toSeconds(), max_age_seconds)) return;
        const main_mailbox = self.mailbox() orelse return;
        if (self.persistent.ore_prices.fetch(self.io, .stale, main_mailbox)) {
            slog.info("Refreshing ore prices last fetched at {d}", .{fetched_at_seconds});
        }
    }

    /// Last before publishing, since the trackers read the interval this tick ran at.
    fn scheduleNextTick(self: *App, window_count: usize) void {
        const wanted_interval = self.tickIntervalFor(window_count);
        if (wanted_interval == self.tick_interval_ms) return;
        self.setTickInterval(wanted_interval) catch |err| {
            slog.warn("Failed to update the timer interval to {} ms, keeping {} ms: {}", .{ wanted_interval, self.tick_interval_ms, err });
            return;
        };
        slog.debug("Tick interval now {} ms", .{wanted_interval});
    }

    fn publishState(self: *App) void {
        const report = if (self.state_report) |*report| report else return;
        var arena_state: std.heap.ArenaAllocator = .init(self.allocator);
        defer arena_state.deinit();
        const snapshot = app_state.capture(arena_state.allocator(), self.stateSources()) catch |err| {
            slog.warn("Failed to gather the app state: {}", .{err});
            return;
        };
        report.publish(self.allocator, self.io, snapshot);
    }

    /// Borrows from App, so publish it before App changes.
    fn stateSources(self: *const App) app_state.Sources {
        return .{
            .profile_name = self.store.live.profile_name,
            .active = self.persistent.roster.active,
            .are_hotkeys_suspended = if (self.rebuilt.hotkey_manager) |manager| manager.are_hotkeys_suspended else false,
            .excluded_characters = self.persistent.exclusions.names.items,
            .checked_characters = self.persistent.check_marks.names.items,
            .hotkey_groups = self.store.live.hotkey_groups.items,
            .thumbnails = if (self.rebuilt.thumbnail_set) |thumbnail_set| thumbnail_set.thumbnails.items else &.{},
            .clients = self.persistent.roster.clients.items,
            .history = &self.persistent.notifications.history,
            .intel_history = &self.persistent.intel.history,
            .panel_hwnds = if (builtin.os.tag != .windows) .initFill(null) else .init(.{
                .client_list = if (self.rebuilt.list_window) |*window| window.panel.hwnd else null,
                .history = if (self.persistent.history_panel.window) |*window| window.panel.hwnd else null,
                .intel = if (self.persistent.intel_panel.window) |*window| window.panel.hwnd else null,
                .map = if (self.persistent.map_panel.window) |*window| window.panel.hwnd else null,
            }),
            .are_alerts_muted = self.persistent.notifications.alert_effects.is_muted,
            .recorders = self.recorders,
        };
    }

    /// Saves what teardown would, for exits that skip teardown: Windows ending the session, or a background thread outlasting the exit wait.
    pub fn saveBeforeAbruptExit(self: *App) void {
        self.persistent.auto_colors.flush();
        if (builtin.os.tag == .windows) self.persistent.cpu_priority.restoreAll();
        log.flush();
    }

    /// At exit, before the deinits of the state background threads use; past the wait, ending the process is safer than tearing that state down.
    pub fn waitForBackgroundThreads(self: *App) void {
        if (detached.waitForAll(self.io, DETACHED_EXIT_WAIT_MS)) return;
        self.saveBeforeAbruptExit();
        std.process.exit(0);
    }

    /// Temporary; not saved to the profile.
    fn toggleAutoMinimize(self: *App) void {
        const is_enabled = self.persistent.auto_minimizer.toggle(&self.store.live);
        self.notifier().notifyAll(.{ .notification_type = .auto_minimize_toggle, .state = if (is_enabled) .on else .off });
    }

    fn toggleDragging(self: *App) void {
        const is_enabled = !self.store.live.interaction.enable_dragging;
        self.store.update(.{ .interaction = .{ .enable_dragging = is_enabled } });
        slog.info("Thumbnail dragging toggled: {s}", .{if (is_enabled) "enabled" else "disabled"});
    }

    fn toggleTravelMode(self: *App) void {
        const is_enabled = !self.store.live.travel.enabled;
        self.store.update(.{ .travel = .{ .enabled = is_enabled } });
        slog.info("Travel Mode toggled: {s}", .{if (is_enabled) "enabled" else "disabled"});
    }

    fn toggleNotificationHistory(self: *App) void {
        self.persistent.history_panel.toggle(self.panelContext(), scout_mod.anyCharacterLoggedIn(self.scout.getWindows()));
    }

    fn toggleMapPanel(self: *App) void {
        self.persistent.map_panel.toggle(self.panelContext(), scout_mod.anyCharacterLoggedIn(self.scout.getWindows()));
    }

    fn toggleIntelPanel(self: *App) void {
        const presence = self.panelPresence();
        const is_map_shown = self.persistent.map_panel.isVisible(&self.store.live, presence.any_character_logged_in);
        self.persistent.intel_panel.toggle(self.panelContext(), presence, is_map_shown);
        // An attached Intel Panel is drawn inside the map, so turning it on has to show the map as well.
        if (self.store.live.intel_panel.attached and !is_map_shown) self.toggleMapPanel();
    }

    pub fn isIntelPanelVisible(self: *const App) bool {
        const presence = self.panelPresence();
        return self.persistent.intel_panel.isVisible(&self.store.live, presence, self.persistent.map_panel.isVisible(&self.store.live, presence.any_character_logged_in));
    }

    fn panelPresence(self: *const App) panel_look.Presence {
        return .{ .any_character_logged_in = scout_mod.anyCharacterLoggedIn(self.scout.getWindows()), .is_eve_focused = self.isEveFocused() };
    }

    /// For the panels' auto-hide; our own windows count, so the config dialog doesn't hide a panel being edited.
    fn isEveFocused(self: *const App) bool {
        const foreground = window_id.WindowId.foreground() orelse return false;
        return foreground.isOwn() or self.persistent.roster.contains(foreground);
    }

    fn deliverChatlogFindings(self: *App, findings: *const chatlog.Findings) void {
        const now_ms = clock.Ticks.now().ms;
        for (findings.system_updates.items) |system_update| {
            const client = self.persistent.roster.byName(system_update.character_name) orelse {
                slog.debug("Dropped system update for '{s}': no window", .{system_update.character_name});
                continue;
            };
            self.persistent.roster.updateSystem(client.window, system_update.system_name, system_update.event_timestamp, if (system_update.is_jump) now_ms else null) catch |err| {
                slog.err("Failed to update system name for '{s}': {}", .{ system_update.character_name, err });
            };
        }

        for (findings.notifications.items) |event| {
            const client = self.persistent.roster.byName(event.character_name) orelse {
                slog.debug("Dropped {s} notification for '{s}': no window", .{ @tagName(event.notification.notification_type), event.character_name });
                continue;
            };
            self.notifier().notify(client.window, event.notification);
        }

        for (findings.intel_sightings.items) |sighting| {
            if (sighting.is_pinned) {
                const intel_settings = &self.store.live.intel;
                self.persistent.intel.pin(sighting.system, sighting.message, sighting.is_clear, .{
                    .shows_clear = intel_settings.show_clear,
                    .lifetime_ms = intel_settings.shrinkMs(),
                }, now_ms);
            }
            if (sighting.is_message_first) {
                self.notifier().listIntel(sighting.system, sighting.message, sighting.is_clear);
            }
        }

        const now_seconds = std.Io.Timestamp.now(self.io, .real).toSeconds();
        for (findings.session_starts.items) |session_start| {
            const window = self.scout.getWindowByName(session_start.character_name) orelse {
                slog.debug("Dropped session start for '{s}': no window", .{session_start.character_name});
                continue;
            };
            // The roster takes the backdated time from Scout on its next sync.
            _ = self.scout.backdateLogin(window, session_start.started_at, now_seconds);
        }
    }

    fn clearLoggedOutMarks(self: *App, name_changes: []const scout_mod.NameChange) void {
        const clears_exclusion = self.store.live.exclusion.logout_clears_exclusion;
        const clears_check_mark = self.store.live.check_mark.logout_clears_check_mark;
        if (!clears_exclusion and !clears_check_mark) return;
        for (name_changes) |change| {
            if (!scout_mod.isGenericCharacterName(change.new_name) or scout_mod.isGenericCharacterName(change.old_name)) continue;
            if (clears_exclusion) membership.clearLoggedOutExclusion(&self.commands(), change.old_name);
            if (clears_check_mark) membership.clearLoggedOutCheckMark(&self.commands(), change.old_name);
        }
    }

    /// The Placement tab's map shows where thumbnails are, which the dialog doesn't see change.
    fn redrawDialogIfThumbnailsMoved(self: *App, thumbnail_set: *const ThumbnailSet) void {
        const dialog = self.dialog orelse return;
        if (!dialog.is_open()) return;
        const hash = thumbnail_set.placementHash();
        if (hash == self.thumbnail_placement_hash) return;
        self.thumbnail_placement_hash = hash;
        dialog.redraw();
    }

    pub fn tickIntervalFor(self: *const App, window_count: usize) win32.UINT {
        const now = clock.Ticks.now();
        return tick_pace.intervalFor(.{
            .has_windows = window_count > 0,
            .is_busy = self.isBusy(now),
            .is_awake = !self.last_wake.isZero() and now.elapsedSince(self.last_wake) < tick_pace.AWAKE_MS,
        }, self.store.saved.timer.scan_interval_ms, IDLE_TICK_INTERVAL_MS);
    }

    /// After input, a hotkey or a client event, which the next ticks follow up on; cheap, since every mouse move calls it.
    pub fn wake(self: *App) void {
        self.last_wake = clock.Ticks.now();
        // With no clients, waking alone doesn't keep the tick fast, so the next tick would only undo it.
        if (self.persistent.roster.clients.items.len == 0) return;
        const fast_ms = self.store.saved.timer.scan_interval_ms;
        if (self.tick_interval_ms == fast_ms) return;
        self.setTickInterval(fast_ms) catch |err| {
            slog.warn("Failed to speed the tick up to {} ms, keeping {} ms: {}", .{ fast_ms, self.tick_interval_ms, err });
        };
    }

    /// Before the message loop dispatches `msg`.
    pub fn wakeForMessage(self: *App, msg: *const win32.MSG) void {
        if (!tick_pace.isWakingMessage(msg.message)) return;
        // The panels follow the cursor in their own window procedures, unlike thumbnails, whose hover zoom waits on the tick.
        if (tick_pace.isPointerMove(msg.message) and self.isPanelWindow(msg.hwnd)) return;
        self.wake();
    }

    fn isPanelWindow(self: *const App, hwnd: ?win32.HWND) bool {
        const target = hwnd orelse return false;
        if (self.rebuilt.list_window) |*window| {
            if (window.panel.hwnd == target) return true;
        }
        if (self.persistent.history_panel.window) |*window| {
            if (window.panel.hwnd == target) return true;
        }
        if (self.persistent.intel_panel.window) |*window| {
            if (window.panel.hwnd == target) return true;
        }
        if (self.persistent.map_panel.window) |*window| {
            if (window.panel.hwnd == target) return true;
        }
        return false;
    }

    /// Something on screen keeps changing that no event announces, so the tick mustn't idle.
    fn isBusy(self: *const App, now: clock.Ticks) bool {
        // Never idle under the end-to-end tests, which wait on the state file only a tick writes.
        if (self.state_report != null) return true;
        if (self.dialog) |dialog| {
            if (dialog.is_open()) return true;
        }
        const roster = &self.persistent.roster;
        if (roster.hasAlertChangeWithin(now, IDLE_TICK_INTERVAL_MS)) return true;
        if (self.persistent.auto_minimizer.isDueWithin(&self.store.live, roster.clients.items, roster.active, now, IDLE_TICK_INTERVAL_MS)) return true;
        if (self.persistent.auto_move.pending.items.len > 0) return true;
        if (builtin.os.tag == .windows and self.persistent.cpu_priority.isSettling(now)) return true;
        const thumbnail_set = self.rebuilt.thumbnail_set orelse return false;
        return thumbnail_set.draggedSource() != null or thumbnail_set.isHoverZoomShown();
    }

    /// Mirrors `windows` into the roster, and takes the foreground window as its active one.
    pub fn syncRoster(self: *App, windows: []const scout_mod.EveWindow) void {
        self.persistent.roster.sync(windows);
        self.persistent.roster.refreshConfig(&self.store.live, &self.persistent.auto_colors, .stale);
        self.persistent.roster.setActive(window_id.WindowId.foreground());
    }

    /// Replaces the running timer in place.
    pub fn setTickInterval(self: *App, interval_ms: u32) !void {
        const main_mailbox = self.mailbox() orelse return error.MissingMailbox;
        try events.Timer.tick.start(main_mailbox, interval_ms);
        self.tick_interval_ms = interval_ms;
    }

    fn createThumbnailSet(self: *App) !*ThumbnailSet {
        const new_set = try self.allocator.create(ThumbnailSet);
        errdefer self.allocator.destroy(new_set);
        new_set.* = try ThumbnailSet.init(self.allocator, .{
            .store = &self.store,
            .exclusions = &self.persistent.exclusions,
            .check_marks = &self.persistent.check_marks,
            .auto_colors = &self.persistent.auto_colors,
            .roster = &self.persistent.roster,
        }, .{
            .destroy_hook = if (builtin.os.tag == .windows) thumbnail_input.windowDestroyProc else null,
            .window_procedures = if (builtin.os.tag == .windows) .{ .thumbnail = thumbnail_input.windowProc, .text = thumbnail_input.textWindowProc } else .{},
        });
        self.rebuilt.thumbnail_set = new_set;
        if (new_set.view_mode.showsClientList()) self.createListWindow();
        return new_set;
    }

    fn createListWindow(self: *App) void {
        self.rebuilt.list_window = list_view.ListWindow.init(self.panelContext(), PANEL_HOST, .{
            .press = thumbnail_input.press,
            .release = thumbnail_input.release,
            .apply_hover_cursor = thumbnail_input.applyHoverCursor,
        }) catch |err| {
            slog.err("Failed to create list window: {}", .{err});
            return;
        };
        const list_window = &self.rebuilt.list_window.?;
        list_window.panel.attachOwner(list_window) catch |err| {
            slog.err("Failed to link the list window to its list: {}", .{err});
            list_window.deinit();
            self.rebuilt.list_window = null;
        };
    }

    fn destroyListWindow(self: *App) void {
        if (self.rebuilt.list_window) |*list_window| list_window.deinit();
        self.rebuilt.list_window = null;
    }

    pub fn destroyThumbnailSet(self: *App) void {
        self.destroyListWindow();
        const old_set = self.rebuilt.thumbnail_set orelse return;
        self.rebuilt.thumbnail_set = null;
        old_set.deinit();
        self.allocator.destroy(old_set);
    }

    pub fn buildThumbnailSet(self: *App, windows: []const scout_mod.EveWindow) !void {
        const new_set = try self.createThumbnailSet();
        new_set.populate(windows);
    }

    /// What reached the main loop through its Mailbox.
    pub fn handleEvent(self: *App, event: events.AppEvent) void {
        switch (event) {
            .switch_profile => self.runPendingProfileSwitch(),
            .ore_prices_fetched => self.applyFetchedOrePrices(),
            .chatlog_findings => self.showChatlogFindings(),
            .knots_command => |command| if (self.dialog) |dialog| dialog.run_command(command),
            .timer => |timer| switch (timer) {
                .tick => self.tick(),
                .hide_debounce => focus_mod.onHideTimer(self),
            },
            .hotkey => |press| if (self.rebuilt.hotkey_manager) |manager| self.runHotkeyOutcome(manager.handleHotkeyPress(press, &self.commands(), self.rebuilt.thumbnail_set)),
            .key_captured => |combo| hooks.onKeyCaptured(combo),
            .paste_uploaded => paste_upload.copyUploadedPage(),
            .hotkeys_state_changed => if (self.rebuilt.hotkey_manager) |manager| self.notifier().notifyAll(.{
                .notification_type = .hotkey_suspend,
                .state = if (manager.areHotkeysSuspended()) .suspended else .resumed,
            }),
        }
    }

    /// What a command left for App, run once it has returned.
    pub fn runHotkeyOutcome(self: *App, outcome: commands_mod.Outcome) void {
        switch (outcome) {
            .none => {},
            .activate => |window| activation.activate(self, window),
            .switch_profile => |profile_name| self.requestProfileSwitch(profile_name),
            .app => |command| switch (command) {
                .next_profile => self.cycleProfile(true),
                .previous_profile => self.cycleProfile(false),
                .toggle_auto_minimize => self.toggleAutoMinimize(),
                .toggle_dragging => self.toggleDragging(),
                .toggle_travel_mode => self.toggleTravelMode(),
                .toggle_notification_history => self.toggleNotificationHistory(),
                .clear_notification_history => self.clearNotificationHistories(),
                .toggle_map_panel => self.toggleMapPanel(),
                .toggle_intel_panel => self.toggleIntelPanel(),
                .return_to_last_app => launch.returnToLastApp(&self.focus.last_non_eve_foreground),
                .suspend_hotkeys => {
                    const manager = self.rebuilt.hotkey_manager orelse {
                        slog.warn("Failed to suspend or resume hotkeys: the hotkey manager is being rebuilt", .{});
                        return;
                    };
                    manager.toggleSuspend();
                },
                .exit => requestExit(),
            },
        }
    }

    /// Empties the History Panel's list and the Intel Panel's.
    fn clearNotificationHistories(self: *App) void {
        self.persistent.notifications.history.clear();
        self.persistent.intel.history.clear();
    }

    fn cycleProfile(self: *App, is_forward: bool) void {
        const target_profile = profile_switch.cycleTarget(self.allocator, self.io, self.store.saved.profile_name, is_forward) orelse return;
        defer self.allocator.free(target_profile);
        self.requestProfileSwitch(target_profile);
    }

    pub fn destroyHotkeyManager(self: *App) void {
        const manager = self.rebuilt.hotkey_manager orelse return;
        self.rebuilt.hotkey_manager = null;
        manager.deinit();
        self.allocator.destroy(manager);
    }

    pub fn destroyChatlogMonitor(self: *App) void {
        const monitor = self.rebuilt.chatlog_monitor orelse return;
        self.rebuilt.chatlog_monitor = null;
        monitor.destroy();
    }

    fn reloadWithProfile(self: *App, new_profile_name: []const u8) !void {
        slog.info("=== Starting profile reload: {s} ===", .{new_profile_name});

        // Strict, so a mistyped name from a link or hotkey is refused rather than switching to the default.
        const loaded = try config.loadExistingProfile(self.allocator, self.io, new_profile_name);
        // Built before anything is torn down, so a failure here leaves the running profile intact.
        const new_store = config.ProfileStore.init(loaded, self.io) catch |err| {
            slog.err("Failed to set up profile '{s}': {}", .{ new_profile_name, err });
            return err;
        };

        const profile_changed = !std.mem.eql(u8, self.store.live.profile_name, new_store.live.profile_name);
        if (profile_changed) self.persistent.auto_minimizer.reset();
        try restart.run(self, new_store, null);

        if (profile_changed) {
            self.notifier().notifyAll(.{ .notification_type = .profile_switch, .target = config.profileDisplayName(self.store.live.profile_name) });
            if (self.global_settings.move_on_profile_switch) self.moveClientsToSavedPositions();
        }

        slog.info("=== Profile reload complete: {s} ===", .{new_profile_name});
    }

    /// Every EVE client to its saved window position, as on startup or a profile switch when the settings ask.
    fn moveClientsToSavedPositions(self: *App) void {
        for (self.scout.getWindows()) |eve_window| {
            if (eve_window.is_eve_client) self.persistent.auto_move.moveToSavedPosition(&self.store.live, eve_window.window, eve_window.character_name);
        }
    }

    /// After the tick's sync: moves clients that joined or logged in to their saved positions, and starts new ones minimized, as the profile asks.
    fn followNewClients(self: *App) void {
        const live = &self.store.live;
        for (self.persistent.roster.clients.items) |*client| {
            if (!client.is_eve_client) continue;
            switch (client.last_sync) {
                .none => {},
                .joined => {
                    if (live.auto_move_position.enabled) self.persistent.auto_move.moveToSavedPosition(live, client.window, client.character_name);
                    if (live.auto_minimize.start_minimized) actions.minimizeNewClient(live, client.window);
                },
                .logged_in => if (live.auto_move_position.enabled) self.persistent.auto_move.moveToSavedPosition(live, client.window, client.character_name),
            }
        }
        self.persistent.auto_move.verify(live);
    }

    /// After the tick's sync: marks every client when the setting changed or Explorer restarted, else only those that joined.
    fn syncTaskbarMarks(self: *App) void {
        const should_hide = self.store.live.interaction.hide_taskbar_over_clients;
        if (self.taskbar_marks == should_hide) {
            if (should_hide) taskbar.markClients(self.persistent.roster.clients.items, .joined, true);
            return;
        }
        // With nothing marked yet, unmarking would have nothing to undo.
        if (self.taskbar_marks != null or should_hide) taskbar.markClients(self.persistent.roster.clients.items, .all, should_hide);
        self.taskbar_marks = should_hide;
    }
};

/// For OS callbacks, which get no context of ours; null outside the run.
pub var g_app: ?*App = null;

/// Null outside the run and while a rebuild failed.
pub fn currentThumbnailSet() ?*ThumbnailSet {
    const app = g_app orelse return null;
    return app.rebuilt.thumbnail_set;
}

/// Quits the message loop, after the configuration window has closed if it's open.
pub fn requestExit() void {
    if (g_app) |app| {
        if (app.dialog) |dialog| {
            if (dialog.close_for_exit()) return;
        }
        if (builtin.os.tag != .windows) {
            app.has_exit_request = true;
            return;
        }
    }
    if (builtin.os.tag == .windows) win32.PostQuitMessage(0);
}

/// The settings that reach outside the app: the log, the startup entry and the protocol handler.
pub fn applyGlobalSettings(allocator: std.mem.Allocator, io: std.Io, settings: *const config.Global) void {
    log.setLevel(settings.log_level);
    if (settings.log_level == .debug) log.openDebugConsole() else log.closeDebugConsole();
    // Every launch too, since the startup entry can be lost or point at a moved executable while the setting stays on.
    run_on_startup.apply(allocator, io, settings.run_on_startup);
    if (settings.auto_register_protocol) protocol_handler.ensureRegistered(allocator, io);
}

/// `profile_argument`: the --profile argument; without one, the last used profile loads.
pub fn loadFromDisk(allocator: std.mem.Allocator, io: std.Io, profile_argument: ?[]const u8) !Loaded {
    var global_settings: config.Global = try .load(allocator, io);
    errdefer global_settings.deinit();
    // First, so everything after it logs at the chosen level.
    applyGlobalSettings(allocator, io, &global_settings);
    // Before the dump, so it shows any Log Monitoring a profile brings along.
    global_settings.finishLoading(io);
    global_settings.logSettings();
    var character_ids: CharacterIds = .load(allocator, io);
    errdefer character_ids.deinit();

    const last_used = global_settings.last_used_profile;
    const profile_name = profile_argument orelse if (last_used.len > 0) last_used else config.DEFAULT_PROFILE;
    const store: config.ProfileStore = try .init(try config.loadProfile(allocator, io, profile_name), io);
    return .{ .global_settings = global_settings, .character_ids = character_ids, .store = store };
}

/// For the panels; null outside the run.
fn currentRoster() ?*const roster_mod.Roster {
    const app = g_app orelse return null;
    return &app.persistent.roster;
}

/// For the configuration window's alert tests; null outside the run.
fn currentNotifier() ?notifier_mod.Notifier {
    const app = g_app orelse return null;
    return app.notifier();
}

/// For the panels; null outside the run.
fn currentExclusions() ?*const exclusions_mod.Exclusions {
    const app = g_app orelse return null;
    return &app.persistent.exclusions;
}

fn currentMailbox() ?mailbox_mod.Mailbox {
    const app = g_app orelse return null;
    return app.mailbox();
}

/// For Scout's hooks, which can't import App.
fn wakeFromEvent() void {
    const app = g_app orelse return;
    app.wake();
}

fn saveDialogSettings(save: dialog_host.Save) !void {
    const app = g_app orelse return error.MissingApp;
    try app.saveSettings(save);
}

fn switchDialogProfile(profile_name: []const u8) !void {
    const app = g_app orelse return error.MissingApp;
    try app.reloadWithProfile(profile_name);
}

/// For the configuration window, which reaches App only through DIALOG_HOST.
fn runDialogRequest(request: dialog_host.Request) void {
    const app = g_app orelse return;
    switch (request) {
        .live_profile_edited => |layout| app.onLiveProfileEdited(layout),
        .suspend_hotkeys_for_recording => if (app.rebuilt.hotkey_manager) |manager| manager.dialogSuspendHotkeys(),
        .resume_hotkeys_for_recording => {
            if (app.rebuilt.hotkey_manager) |manager| manager.dialogResumeHotkeys();
        },
        .quit => if (builtin.os.tag == .windows) win32.PostQuitMessage(0) else {
            app.has_exit_request = true;
        },
    }
}

/// For panel windows, which reach App only through PANEL_HOST.
fn runPanelRequest(request: panel_host.Request) void {
    const app = g_app orelse return;
    switch (request) {
        .activate => |window| activation.activate(app, window),
        .show_system => |system| app.persistent.map_panel.showSystem(system),
        .suspend_hotkeys => if (app.rebuilt.hotkey_manager) |manager| manager.typingSuspendHotkeys(),
        .resume_hotkeys => {
            if (app.rebuilt.hotkey_manager) |manager| manager.typingResumeHotkeys();
        },
        .open_settings => |page| {
            const dialog = app.dialog orelse {
                slog.err("Failed to open the settings: the configuration window hasn't started", .{});
                return;
            };
            dialog.open_at(page);
        },
    }
}
