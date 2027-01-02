//! The running app: owns every long-lived subsystem, rebuilds them on a profile switch or Save, and runs each tick.
const std = @import("std");
const clock = @import("platform/clock.zig");
const mailbox_mod = @import("platform/mailbox.zig");
const panel_window = @import("platform/panel_window.zig");
const window_id = @import("platform/window_id.zig");
const geometry = @import("util/geometry.zig");
const config = @import("config.zig");
const scout_mod = @import("clients/scout.zig");
const roster_mod = @import("clients/roster.zig");
const auto_colors_mod = @import("clients/auto_colors.zig");
const character_list = @import("clients/character_list.zig");
const exclusions_mod = @import("clients/exclusions.zig");
const auto_move_mod = @import("clients/auto_move.zig");
const actions = @import("clients/actions.zig");
const animation = @import("clients/animation.zig");
const taskbar = @import("clients/taskbar.zig");
const activation = @import("control/activation.zig");
const auto_minimize = @import("control/auto_minimize.zig");
const focus_mod = @import("control/focus.zig");
const restart = @import("control/restart.zig");
const external_settings = @import("control/external_settings.zig");
const taskbar_menu_mod = @import("control/taskbar_menu.zig");
const thumbnail_input = @import("control/thumbnail_input.zig");
const tick_pace = @import("control/tick_pace.zig");
const placement = @import("layout/placement.zig");
const set = @import("thumbnail/set.zig");
const manager_mod = @import("hotkeys/manager.zig");
const commands_mod = @import("hotkeys/commands.zig");
const cycling = @import("hotkeys/cycling.zig");
const membership = @import("hotkeys/membership.zig");
const hooks = @import("hotkeys/hooks.zig");
const launch = @import("hotkeys/launch.zig");
const profile_switch = @import("hotkeys/profile_switch.zig");
const center = @import("notifications/center.zig");
const alert_effects = @import("notifications/alert_effects.zig");
const notifier_mod = @import("notifications/notifier.zig");
const intel_mod = @import("map/intel.zig");
const list_view = @import("panels/list_view.zig");
const panels_mod = @import("panels/panels.zig");
const panel_host = @import("panels/panel_host.zig");
const panel_look = @import("panels/panel_look.zig");
const chatlog = @import("chatlog.zig");
const character_ids_mod = @import("chatlog/character_ids.zig");
const delivery = @import("chatlog/delivery.zig");
const log_folders = @import("chatlog/log_folders.zig");
const runtime = @import("activity/runtime.zig");
const ore_prices_mod = @import("activity/ore_prices.zig");
const left_behind_mod = @import("travel/left_behind.zig");
const cpu_priority_mod = @import("performance/cpu_priority.zig");
const tray = @import("tray.zig");
const notice = @import("tray/notice.zig");
const update = @import("update.zig");
const install = @import("update/install.zig");
const startup = @import("update/startup.zig");
const dialog_host = @import("dialog/dialog_host.zig");
const schedule = @import("util/schedule.zig");
const detached = @import("util/detached.zig");
const events = @import("events.zig");
const log = @import("log.zig");

const CharacterIds = character_ids_mod.CharacterIds;
const ThumbnailSet = set.ThumbnailSet;
const HotkeyManager = manager_mod.HotkeyManager;
const slog = log.Scoped("app");

/// Windows' module handle, which panels make their windows with; nothing on Linux, which needs none.
pub const Instance = panel_window.Instance;

/// Timed, not counted in ticks, so a slower scan interval doesn't stretch it.
const FORCED_SCAN_INTERVAL_MS: u64 = 1000;
/// With nothing happening, the tick only keeps up with the forced scan.
const IDLE_TICK_INTERVAL_MS: u32 = FORCED_SCAN_INTERVAL_MS;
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
    .panel_rect = currentPanelRect,
    .paused = currentPaused,
    .save = saveDialogSettings,
    .switch_profile = switchDialogProfile,
    .run = runDialogRequest,
};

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
    auto_colors: auto_colors_mod.Store,
    exclusions: exclusions_mod.Exclusions,
    check_marks: exclusions_mod.Exclusions,
    /// So a client still loading through a profile switch is still corrected.
    auto_move: auto_move_mod.Verifier,
    notifications: center.Center = .{},
    /// The pins and reports the Map Panel and Intel Panel show.
    intel: intel_mod.Intel = .{},
    /// List `notifications`' history and `intel`'s reports, and draw the map.
    panels: panels_mod.Panels,
    /// Reset when another profile is loaded.
    auto_minimizer: auto_minimize.AutoMinimizer,
    cpu_priority: cpu_priority_mod.CpuPriority,
    left_behind: left_behind_mod.Checker = .{},
    taskbar_menu: taskbar_menu_mod.TaskbarMenu = .{},
    /// Its thread can outlive a Save or the configuration window that started it.
    ore_prices: ore_prices_mod.Fetcher,
    /// Checks at startup and each time the configuration window opens, which its thread can outlive.
    update_checker: update.Checker,
    /// The install before startup, then Update Now's; its thread can outlive the configuration window that started it.
    update_install: install.Install = .{},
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
    /// The OS's window events find it once start calls listenForEvents, after which App mustn't move.
    scout: scout_mod.Scout,
    persistent: Persistent,
    rebuilt: Rebuilt = .{},
    instance: Instance,
    /// Each cycle command's position; reset whenever the hotkey manager is recreated, after a Save or profile switch.
    cycle: cycling.CycleState = .{},
    focus: focus_mod.Tracker = .{},
    pending_click: ?thumbnail_input.PendingClick = null,
    trackers: runtime.Trackers,
    /// Where the tick's timer and the background threads' events go.
    main_mailbox: mailbox_mod.Mailbox,
    tray_icon: ?tray.Icon = null,
    /// Null until the dialog has started.
    dialog: ?dialog_host.DialogHooks = null,
    pending_profile_buffer: [PROFILE_NAME_BUFFER_SIZE]u8 = undefined,
    /// Borrows from pending_profile_buffer.
    pending_profile: ?[]const u8 = null,
    last_forced_scan: clock.Ticks = .{},
    tick_interval_ms: u32 = 0,
    /// Zero until the first wake; the tick runs at the scan interval for tick_pace.AWAKE_MS after it.
    last_wake: clock.Ticks = .{},
    taskbar_marks: taskbar.Marks = .{},

    /// Takes ownership of `loaded`, which deinit frees.
    pub fn init(allocator: std.mem.Allocator, io: std.Io, instance: Instance, main_mailbox: mailbox_mod.Mailbox, loaded: Loaded) App {
        return .{
            .allocator = allocator,
            .io = io,
            .instance = instance,
            .main_mailbox = main_mailbox,
            .store = loaded.store,
            .global_settings = loaded.global_settings,
            .character_ids = loaded.character_ids,
            .persistent = .{
                .roster = .init(allocator),
                .auto_colors = .init(allocator, io),
                .exclusions = .init(allocator),
                .check_marks = .init(allocator),
                .auto_move = .init(allocator),
                .panels = .init(PANEL_HOST),
                .auto_minimizer = .init(allocator),
                .cpu_priority = .init(allocator),
                .ore_prices = .init(allocator),
                .update_checker = .init(allocator),
            },
            .trackers = .init(allocator, io),
            .scout = .init(allocator),
        };
    }

    /// Everything the entry point doesn't set up itself, built by the restart plan from nothing running; once, before the message loop.
    pub fn start(self: *App, tray_owner: tray.Owner) !void {
        self.store.live.logSettings();
        self.persistent.panels.start(self.panelContext(), .{
            .notifications = &self.persistent.notifications.history,
            .intel = &self.persistent.intel,
            .global = &self.global_settings,
        });
        self.focus.start();
        self.scout.listenForEvents(wakeFromEvent);
        try restart.run(self, null, null);
        // After the thumbnails, since Explorer can be slow to take the icon.
        self.tray_icon = tray.Icon.init(self.allocator, tray_owner) catch |err| blk: {
            slog.warn("Failed to make the tray icon, so the app runs without one: {}", .{err});
            break :blk null;
        };
        if (self.rebuilt.chatlog_monitor) |monitor| monitor.resolveCharacterIds(self.store.live.characters.items);
        // Clients already running never show up in a tick's changes.
        self.followClientLogFolders(self.scout.eveWindows());
        // Only the tick's syncs move and minimize clients that joined, so these, already running, stay put unless asked.
        self.persistent.auto_move.moveAllFor(.startup, &self.store.live, &self.global_settings, self.scout.eveWindows());
        self.wake();
    }

    /// Safe after a startup that failed partway, but only once background threads have finished.
    pub fn deinit(self: *App) void {
        // Each part goes before what it borrows.
        events.Timer.tick.stop(self.mailbox());
        self.destroyHotkeyManager();
        if (self.tray_icon) |*icon| icon.deinit();
        self.tray_icon = null;
        self.focus.deinit(self.mailbox());
        // Before the trackers, which its worker thread writes to.
        self.destroyChatlogMonitor();
        self.trackers.deinit();
        self.destroyThumbnailSet();
        self.persistent.auto_minimizer.deinit();
        self.persistent.cpu_priority.deinit();
        self.persistent.taskbar_menu.deinit();
        self.persistent.ore_prices.deinit();
        self.persistent.update_checker.deinit();
        self.cycle.deinit(self.allocator);
        self.persistent.auto_move.deinit();
        self.persistent.exclusions.deinit();
        self.persistent.check_marks.deinit();
        self.persistent.auto_colors.deinit();
        self.taskbar_marks.clear(self.persistent.roster.clients.items);
        animation.restoreAll(self.persistent.roster.clients.items);
        self.persistent.roster.deinit();
        self.scout.deinit();
        self.persistent.panels.deinit(self.allocator);
        self.persistent.notifications.deinit(self.allocator);
        self.persistent.intel.deinit(self.allocator);
        self.store.deinit();
        self.character_ids.deinit();
        self.global_settings.deinit();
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
            .update_checker = &self.persistent.update_checker,
            .update_install = &self.persistent.update_install,
        };
    }

    /// For the update check and Auto-Update that run before start.
    pub fn startupContext(self: *App) startup.Context {
        return .{
            .allocator = self.allocator,
            .io = self.io,
            .settings = &self.global_settings,
            .checker = &self.persistent.update_checker,
            .update_install = &self.persistent.update_install,
            .mailbox = self.mailbox(),
        };
    }

    pub fn mailbox(self: *const App) mailbox_mod.Mailbox {
        return self.main_mailbox;
    }

    /// Deferred to the next message-loop turn, since the switch would tear down the caller; copies `profile_name`.
    pub fn requestProfileSwitch(self: *App, profile_name: []const u8) void {
        if (profile_name.len > self.pending_profile_buffer.len) {
            slog.err("Failed to switch to profile '{s}': name too long", .{profile_name});
            return;
        }
        @memcpy(self.pending_profile_buffer[0..profile_name.len], profile_name);
        self.pending_profile = self.pending_profile_buffer[0..profile_name.len];
        events.AppEvent.post(.switch_profile, self.mailbox()) catch |err| {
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

    /// On ore_prices_fetched.
    pub fn applyFetchedOrePrices(self: *App) void {
        var next = self.persistent.ore_prices.takeAll();
        while (next) |fetched| {
            next = fetched.next;
            defer fetched.destroy();
            switch (fetched.handling()) {
                .forward => {},
                .save_then_forward => if (!self.saveOrePrices(fetched)) continue,
                .drop => continue,
            }
            if (self.dialog) |dialog| dialog.use_fetched_ore_prices(fetched);
        }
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
        thumbnail_set.followViewMode(self.store.live.display.view_mode);
        self.followListWindow();
    }

    pub fn tick(self: *App) void {
        log.flushConsole();
        const tick_start: clock.Ticks = .now();
        const should_force_scan = schedule.nextTickWouldBeLate(tick_start.elapsedSince(self.last_forced_scan), FORCED_SCAN_INTERVAL_MS, self.tick_interval_ms);
        if (should_force_scan) self.last_forced_scan = tick_start;
        if (self.tray_icon) |*icon| icon.retryIfMissing(tick_start);
        self.persistent.taskbar_menu.update(self.allocator, &self.global_settings);
        // Checked once a second rather than on Save, so an alert still playing then can finish first.
        if (should_force_scan) alert_effects.releaseUnused(&self.store.live);

        var scout_result = self.scout.update(should_force_scan, self.store.saved.window_filters.items);
        defer scout_result.deinit(self.allocator);
        // A client joining, leaving or logging in or out sets off follow-ups that the next ticks finish.
        const has_client_changes = scout_result.hasClientChanges(self.persistent.roster.clients.items.len);
        if (has_client_changes) self.last_wake = tick_start;
        self.discoverWindows(&scout_result);
        self.updateThumbnails(&scout_result);
        if (should_force_scan) {
            const screens: placement.Screens = .current();
            if (self.rebuilt.thumbnail_set) |thumbnail_set| {
                thumbnail_set.followScreens(&screens);
                thumbnail_set.repairLivePreviews();
            }
            self.persistent.panels.followScreens(if (self.rebuilt.list_window) |*list_window| &list_window.panel else null, &screens);
        }
        self.ingestLogs(&scout_result);
        self.updatePanels(scout_result.windows, tick_start);
        self.persistent.ore_prices.fetchIfStale(self.io, self.mailbox(), &self.global_settings, .{
            .start = tick_start,
            .interval_ms = self.tick_interval_ms,
            .has_eve_client = scout_mod.anyEveClient(scout_result.windows),
        });
        if (has_client_changes) self.followClientLogFolders(scout_result.windows);
        self.scheduleNextTick(scout_result.windows.len);
    }

    /// On chatlog_findings: what the worker just found, shown now rather than on the next tick.
    pub fn showChatlogFindings(self: *App) void {
        const monitor = self.rebuilt.chatlog_monitor orelse return;
        var findings = monitor.drain();
        defer findings.deinit(self.allocator);
        if (findings.isEmpty()) return;
        delivery.deliver(&findings, self.io, self.chatlogTargets());
        self.persistent.panels.updateAlerts(&self.store.live, self.panelPresence());
        if (self.rebuilt.thumbnail_set) |thumbnail_set| thumbnail_set.renderDirtyThumbnails(null);
        self.renderListWindow();
    }

    pub fn syncPanels(self: *App) void {
        self.persistent.panels.sync(self.panelContext());
    }

    /// Saves what teardown would, for exits that skip teardown: Windows ending the session, or a background thread outlasting the exit wait.
    pub fn saveBeforeAbruptExit(self: *App) void {
        self.persistent.auto_colors.flush();
        self.persistent.cpu_priority.restoreAll();
        log.flush();
    }

    /// At exit, before the deinits of the state background threads use; past the wait, ending the process is safer than tearing that state down.
    pub fn waitForBackgroundThreads(self: *App) void {
        if (detached.waitForAll(self.io, DETACHED_EXIT_WAIT_MS)) return;
        self.saveBeforeAbruptExit();
        std.process.exit(0);
    }

    /// For the taskbar menu and links; the hotkeys and tray items toggle a panel.
    pub fn openPanel(self: *App, kind: panels_mod.Kind) void {
        self.persistent.panels.open(kind, self.panelContext(), self.panelPresence());
    }

    pub fn panelPresence(self: *const App) panel_look.Presence {
        return panels_mod.currentPresence(self.scout.eveWindows(), &self.persistent.roster);
    }

    pub fn tickIntervalFor(self: *const App, window_count: usize) u32 {
        const now: clock.Ticks = .now();
        return tick_pace.intervalFor(.{
            .has_windows = window_count > 0,
            .is_busy = self.isBusy(now),
            .is_awake = !self.last_wake.isZero() and now.elapsedSince(self.last_wake) < tick_pace.AWAKE_MS,
        }, self.store.saved.timer.scan_interval_ms, IDLE_TICK_INTERVAL_MS);
    }

    /// After input, a hotkey or a client event, which the next ticks follow up on; cheap, since every mouse move calls it.
    pub fn wake(self: *App) void {
        self.last_wake = .now();
        // With no clients, waking alone doesn't keep the tick fast, so the next tick would only undo it.
        if (self.persistent.roster.clients.items.len == 0) return;
        const fast_ms = self.store.saved.timer.scan_interval_ms;
        if (self.tick_interval_ms == fast_ms) return;
        self.setTickInterval(fast_ms) catch |err| {
            slog.warn("Failed to speed the tick up to {} ms, keeping {} ms: {}", .{ fast_ms, self.tick_interval_ms, err });
        };
    }

    /// The cursor moved, entered or left `over`; wakes like `wake` unless it's a panel's.
    pub fn wakeForPointerMove(self: *App, over: ?window_id.OwnWindow) void {
        // The panels follow the cursor in their own window procedures, unlike thumbnails, whose hover zoom waits on the tick.
        if (over) |target| {
            if (self.isPanelWindow(target)) return;
        }
        self.wake();
    }

    /// Mirrors `windows` into the roster, and takes the foreground window as its active one.
    pub fn syncRoster(self: *App, windows: []const scout_mod.EveWindow) void {
        self.persistent.roster.sync(windows);
        character_list.addTo(&self.store, self.persistent.roster.clients.items, .newly_named);
        self.persistent.roster.refreshConfig(&self.store.live, &self.persistent.auto_colors, .stale);
        self.persistent.roster.setActive(.foreground());
    }

    /// Replaces the running timer in place.
    pub fn setTickInterval(self: *App, interval_ms: u32) !void {
        try events.Timer.tick.start(self.mailbox(), interval_ms);
        self.tick_interval_ms = interval_ms;
    }

    pub fn destroyThumbnailSet(self: *App) void {
        if (self.rebuilt.list_window) |*list_window| list_window.deinit();
        self.rebuilt.list_window = null;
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
            .update_checked => {
                self.persistent.update_checker.takeResult();
                if (self.dialog) |dialog| dialog.run_command(.update_checked);
            },
            .chatlog_findings => self.showChatlogFindings(),
            .knots_command => |command| if (self.dialog) |dialog| dialog.run_command(command),
            .timer => |timer| switch (timer) {
                .tick => self.tick(),
                .hide_debounce => focus_mod.onHideTimer(self),
                .list_hide_debounce => focus_mod.onListHideTimer(self),
            },
            .hotkey => |press| if (self.rebuilt.hotkey_manager) |manager| self.runHotkeyOutcome(manager.handleHotkeyPress(press, &self.commands(), self.rebuilt.thumbnail_set)),
            .key_captured => |combo| if (self.dialog) |dialog| dialog.use_captured_key(combo),
            .hotkeys_state_changed => if (self.rebuilt.hotkey_manager) |manager| manager.announceSuspendState(&self.notifier()),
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
                .toggle_auto_minimize => self.persistent.auto_minimizer.toggle(&self.store.live, &self.notifier()),
                .toggle_notification_history => self.togglePanel(.history),
                .toggle_map_panel => self.togglePanel(.map),
                .toggle_intel_panel => self.togglePanel(.intel),
                .toggle_panel_click_through => self.persistent.panels.toggleClickThrough(self.panelContext()),
                .return_to_last_app => launch.returnToLastApp(&self.focus.last_non_eve_foreground),
                .previous_client => {
                    const window = focus_mod.previousClient(self) orelse return slog.debug("Previous client requested, but no other open client has had focus", .{});
                    slog.info("Previous client requested", .{});
                    activation.activate(self, window);
                },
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

    /// The configuration window's Save; see dialog_host.Host.save.
    fn saveSettings(self: *App, save: dialog_host.Save) !void {
        if (save.is_profile_dirty) try self.store.commit();
        const global_draft = save.global_draft orelse {
            if (save.is_profile_dirty) try restart.run(self, null, null);
            return;
        };
        // Adopting swaps in the replaced values, which a restart failing after it would otherwise leave in the window's draft.
        var draft_copy = try global_draft.clone(self.allocator);
        defer draft_copy.deinit();
        try self.adoptGlobalDraft(&draft_copy);
        external_settings.apply(self.allocator, self.io, &self.global_settings);
    }

    /// Restarts on `draft` and saves it; adopting leaves the replaced values in `draft`.
    fn adoptGlobalDraft(self: *App, draft: *config.Global) !void {
        try restart.run(self, null, draft);
        try self.global_settings.save(self.io);
    }

    /// The chatlog worker reads the prices, so it's paused meanwhile.
    fn saveOrePrices(self: *App, fetched: *const ore_prices_mod.Fetched) bool {
        const paused = if (self.rebuilt.chatlog_monitor) |monitor| monitor.pauseWorker() else null;
        defer if (paused) |worker| worker.resumeWorker();
        return fetched.save(&self.global_settings, self.io);
    }

    /// After a dialog edit to the live profile.
    fn onLiveProfileEdited(self: *App, layout: dialog_host.LiveLayout) void {
        self.persistent.roster.refreshConfig(&self.store.live, &self.persistent.auto_colors, .all);
        self.syncPanels();
        self.followViewMode();
        self.restyleThumbnails(layout);
        const thumbnail_set = self.rebuilt.thumbnail_set orelse return;
        // Remakes the thumbnails followViewMode dropped, once a mode shows them again.
        thumbnail_set.populate(self.scout.eveWindows());
    }

    /// Waits while the settings window is open, whose Save would undo it.
    fn followClientLogFolders(self: *App, windows: []const scout_mod.EveWindow) void {
        if (self.dialog) |dialog| {
            if (dialog.is_open()) return;
        }
        var draft = log_folders.followClients(self.allocator, self.io, &self.global_settings, windows) orelse return;
        defer draft.deinit();
        self.adoptGlobalDraft(&draft) catch |err| {
            slog.err("Failed to switch to a client's log folders: {}", .{err});
        };
    }

    /// First, since every later phase reads the roster it syncs.
    fn discoverWindows(self: *App, scout_result: *const scout_mod.UpdateResult) void {
        self.syncRoster(scout_result.windows);
        const cpu_priority = self.global_settings.cpuPriorityInEffect();
        self.persistent.cpu_priority.update(&cpu_priority, &self.store.live, scout_result.windows, .now());
        const clients = self.persistent.roster.clients.items;
        self.persistent.auto_move.followSync(&self.store.live, clients);
        actions.minimizeJoined(&self.store.live, clients);
        self.taskbar_marks.sync(&self.store.live, clients);
        self.persistent.auto_colors.flushIfNoClients(clients.len);
        membership.clearDeparted(&self.commands(), scout_result);
        if (self.rebuilt.hotkey_manager) |manager| manager.syncFocusFilter(scout_result.windows);
        hooks.logFailedPosts();
        focus_mod.afterActiveRefresh(self, scout_result.name_changes.items);
    }

    /// After discoverWindows; the thumbnails, the open dialog and auto-minimize.
    fn updateThumbnails(self: *App, scout_result: *const scout_mod.UpdateResult) void {
        self.persistent.roster.expireAlerts(.now());
        const dragged = if (self.rebuilt.thumbnail_set) |thumbnail_set| thumbnail_set.draggedSource() else null;
        self.persistent.roster.refreshMinimized(dragged);
        if (self.rebuilt.thumbnail_set) |thumbnail_set| {
            thumbnail_set.update(scout_result.windows, scout_result.closed_windows.items, scout_result.name_changes.items);
            thumbnail_set.checkHover();
        }
        if (self.dialog) |dialog| dialog.follow_tick(scout_result);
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
        delivery.deliver(&findings, self.io, self.chatlogTargets());
    }

    fn renderListWindow(self: *App) void {
        const list_window = if (self.rebuilt.list_window) |*list_window| list_window else return;
        list_window.render(&self.persistent.roster, list_view.viewOf(self.rebuilt.thumbnail_set)) catch |err| {
            slog.err("Failed to render list window: {}", .{err});
        };
    }

    /// After ingestLogs, so the panels list its alerts this tick; also the trackers, Travel Mode and the client list.
    fn updatePanels(self: *App, windows: []const scout_mod.EveWindow, tick_start: clock.Ticks) void {
        self.persistent.panels.update(self.allocator, self.io, &self.store.live, self.panelPresence());
        self.numberEveStarsCharacters();

        self.trackers.tick(&self.store.live, windows, tick_start, self.tick_interval_ms, &self.notifier());
        // The trackers' pushed stats mark thumbnails dirty.
        if (self.rebuilt.thumbnail_set) |thumbnail_set| thumbnail_set.renderDirtyThumbnails(null);

        self.persistent.left_behind.checkIfDue(&self.notifier(), &self.persistent.exclusions, tick_start, self.tick_interval_ms);
        // Last, so it shows this tick's rates and alerts.
        self.renderListWindow();
    }

    /// A system's menu lists the Eve Stars account's characters, which needn't be running or in the profile.
    fn numberEveStarsCharacters(self: *App) void {
        const destinations = &self.persistent.panels.destinations;
        if (!destinations.has_unnumbered_targets) return;
        destinations.has_unnumbered_targets = false;
        for (destinations.targets.slice()) |*target| {
            if (target.kind == .character) self.persistent.roster.numberName(target.name.slice());
        }
    }

    /// Last in the tick, since the trackers read the interval this tick ran at.
    fn scheduleNextTick(self: *App, window_count: usize) void {
        const wanted_interval = self.tickIntervalFor(window_count);
        if (wanted_interval == self.tick_interval_ms) return;
        self.setTickInterval(wanted_interval) catch |err| {
            slog.warn("Failed to update the timer interval to {} ms, keeping {} ms: {}", .{ wanted_interval, self.tick_interval_ms, err });
            return;
        };
        slog.debug("Tick interval now {} ms", .{wanted_interval});
    }

    fn togglePanel(self: *App, kind: panels_mod.Kind) void {
        self.persistent.panels.toggle(kind, self.panelContext(), self.panelPresence());
    }

    fn chatlogTargets(self: *App) delivery.Targets {
        return .{
            .roster = &self.persistent.roster,
            .intel = &self.persistent.intel,
            .intel_settings = &self.store.live.intel,
            .notifier = self.notifier(),
            .scout = &self.scout,
        };
    }

    fn isPanelWindow(self: *const App, target: window_id.OwnWindow) bool {
        if (self.rebuilt.list_window) |*window| {
            if (window.panel.ownWindow() == target) return true;
        }
        return self.persistent.panels.ownsWindow(target);
    }

    /// Something on screen keeps changing that no event announces, so the tick mustn't idle.
    fn isBusy(self: *const App, now: clock.Ticks) bool {
        if (self.dialog) |dialog| {
            if (dialog.is_open()) return true;
        }
        const roster = &self.persistent.roster;
        if (roster.hasAlertChangeWithin(now, IDLE_TICK_INTERVAL_MS)) return true;
        if (self.persistent.auto_minimizer.isDueWithin(&self.store.live, roster.clients.items, roster.active, now, IDLE_TICK_INTERVAL_MS)) return true;
        if (self.persistent.auto_move.isVerifying()) return true;
        if (self.persistent.cpu_priority.isSettling(now)) return true;
        const thumbnail_set = self.rebuilt.thumbnail_set orelse return false;
        return thumbnail_set.draggedSource() != null or thumbnail_set.isHoverZoomShown();
    }

    fn createThumbnailSet(self: *App) !*ThumbnailSet {
        const new_set = try self.allocator.create(ThumbnailSet);
        errdefer self.allocator.destroy(new_set);
        new_set.* = try .init(self.allocator, .{
            .store = &self.store,
            .exclusions = &self.persistent.exclusions,
            .check_marks = &self.persistent.check_marks,
            .auto_colors = &self.persistent.auto_colors,
            .roster = &self.persistent.roster,
        }, thumbnail_input.HANDLER);
        self.rebuilt.thumbnail_set = new_set;
        self.followListWindow();
        return new_set;
    }

    fn followListWindow(self: *App) void {
        list_view.followViewMode(&self.rebuilt.list_window, self.panelContext(), PANEL_HOST, .{
            .press = thumbnail_input.press,
            .release = thumbnail_input.release,
            .apply_hover_cursor = thumbnail_input.applyHoverCursor,
        });
    }

    fn cycleProfile(self: *App, is_forward: bool) void {
        const target_profile = profile_switch.cycleTarget(self.allocator, self.io, self.store.saved.profile_name, is_forward) orelse return;
        defer self.allocator.free(target_profile);
        self.requestProfileSwitch(target_profile);
    }

    fn reloadWithProfile(self: *App, new_profile_name: []const u8) !void {
        slog.info("=== Starting profile reload: {s} ===", .{new_profile_name});

        // Strict, so a mistyped name from a link or hotkey is refused rather than switching to the default.
        const loaded = try config.loadExistingProfile(self.allocator, self.io, new_profile_name);
        // Built before anything is torn down, so a failure here leaves the running profile intact.
        const new_store: config.ProfileStore = try .init(loaded, self.io);

        const profile_changed = !std.mem.eql(u8, self.store.live.profile_name, new_store.live.profile_name);
        if (profile_changed) self.persistent.auto_minimizer.reset();
        try restart.run(self, new_store, null);

        // The clients already running logged in under another profile.
        character_list.addTo(&self.store, self.persistent.roster.clients.items, .running);
        if (profile_changed) {
            self.notifier().notifyAll(.{ .notification_type = .profile_switch, .target = config.profileDisplayName(self.store.live.profile_name) });
            self.persistent.auto_move.moveAllFor(.profile_switch, &self.store.live, &self.global_settings, self.scout.eveWindows());
        }

        slog.info("=== Profile reload complete: {s} ===", .{new_profile_name});
    }
};

/// For OS callbacks, which get no context of ours; null outside the run.
pub var g_app: ?*App = null;

/// Null outside the run and while a rebuild failed.
pub fn currentThumbnailSet() ?*ThumbnailSet {
    const app = g_app orelse return null;
    return app.rebuilt.thumbnail_set;
}

/// Quits the main loop, after the configuration window has closed if it's open.
pub fn requestExit() void {
    const app = g_app orelse return;
    if (app.dialog) |dialog| {
        if (dialog.close_for_exit()) return;
    }
    app.mailbox().requestQuit();
}

/// `profile_argument`: the --profile argument; without one, the last used profile loads.
pub fn loadFromDisk(allocator: std.mem.Allocator, io: std.Io, profile_argument: ?[]const u8) !Loaded {
    var global_settings: config.Global = try .load(allocator, io);
    errdefer global_settings.deinit();
    // First, so everything after it logs at the chosen level.
    external_settings.apply(allocator, io, &global_settings);
    // Before the dump, so it shows any Log Monitoring a profile brings along.
    global_settings.finishLoading(io);
    global_settings.logSettings();
    var character_ids: CharacterIds = .load(allocator, io);
    errdefer character_ids.deinit();

    const last_used = global_settings.last_used_profile;
    const profile_name = profile_argument orelse if (last_used.len > 0) last_used else config.DEFAULT_PROFILE;
    var store: config.ProfileStore = try .init(try config.loadProfile(allocator, io, profile_name), io);
    store.setSimpleMode(global_settings.simple_mode);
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

fn currentPanelRect(which: dialog_host.Panel) ?geometry.Rect {
    const app = g_app orelse return null;
    const panels = &app.persistent.panels;
    const panel = switch (which) {
        .client_list => if (app.rebuilt.list_window) |*list_window| &list_window.panel else null,
        .map => if (panels.map.window) |*window| &window.panel else null,
        .intel => if (panels.intel.window) |*window| &window.panel else null,
        .history => if (panels.history.window) |*window| &window.panel else null,
    } orelse return null;
    return panel.bounds();
}

/// For the configuration window.
fn currentPaused() dialog_host.Paused {
    const app = g_app orelse return .{};
    return .{
        .are_hotkeys_suspended = if (app.rebuilt.hotkey_manager) |manager| manager.areHotkeysSuspended() else false,
        .is_alert_audio_muted = app.persistent.notifications.alert_effects.is_muted,
    };
}

/// For the configuration window, which reaches App only through DIALOG_HOST.
fn runDialogRequest(request: dialog_host.Request) void {
    const app = g_app orelse return;
    switch (request) {
        .live_profile_edited => |layout| app.onLiveProfileEdited(layout),
        .suspend_hotkeys_for_recording => if (app.rebuilt.hotkey_manager) |manager| manager.dialogSuspendHotkeys(),
        .resume_hotkeys_for_recording => if (app.rebuilt.hotkey_manager) |manager| manager.dialogResumeHotkeys(),
        .resume_hotkeys => if (app.rebuilt.hotkey_manager) |manager| {
            if (manager.areHotkeysSuspended()) manager.toggleSuspend();
        },
        .unmute_alert_audio => {
            const effects = &app.persistent.notifications.alert_effects;
            if (effects.is_muted) effects.toggleMuted();
        },
        .window_closed => if (app.tray_icon) |*icon| notice.showOnce(icon, &app.global_settings, app.io),
        .quit => app.mailbox().requestQuit(),
    }
}

/// For panel windows, which reach App only through PANEL_HOST.
fn runPanelRequest(request: panel_host.Request) void {
    const app = g_app orelse return;
    switch (request) {
        .activate => |window| activation.activate(app, window),
        .show_system => |system| app.persistent.panels.map.showSystem(app.panelContext(), system),
        .peek_at => |system| app.persistent.panels.map.peekAt(system),
        .suspend_hotkeys => if (app.rebuilt.hotkey_manager) |manager| manager.typingSuspendHotkeys(),
        .resume_hotkeys => if (app.rebuilt.hotkey_manager) |manager| manager.typingResumeHotkeys(),
        .open_settings => |page| {
            const dialog = app.dialog orelse {
                slog.err("Failed to open the settings: the configuration window hasn't started", .{});
                return;
            };
            dialog.open_at(page);
        },
    }
}
