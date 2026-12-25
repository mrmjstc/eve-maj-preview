//! Brings App's subsystems up at startup and rebuilds them on a reload, by running restart_plan.zig's steps.
const mailbox_mod = @import("../platform/mailbox.zig");
const app_mod = @import("../app.zig");
const config = @import("../config.zig");
const scout = @import("../clients/scout.zig");
const manager_mod = @import("../hotkeys/manager.zig");
const hooks = @import("../hotkeys/hooks.zig");
const chatlog = @import("../chatlog.zig");
const exclusions = @import("../clients/exclusions.zig");
const restart_plan = @import("restart_plan.zig");
const focus = @import("focus.zig");
const log = @import("../log.zig");

const App = app_mod.App;
const HotkeyManager = manager_mod.HotkeyManager;
const Mailbox = mailbox_mod.Mailbox;
const slog = log.Scoped("restart");

/// What run's earlier steps hand to its later ones.
const Restart = struct {
    mailbox: Mailbox,
    /// The replacement store until install_profile takes it.
    pending: *?config.ProfileStore,
    global_draft: ?*config.Global,
    /// Borrows Scout's windows, from rescan_windows on.
    eve_windows: []const scout.EveWindow = &.{},
    /// Whether the replaced hotkey manager was paused for the dialog recording a hotkey.
    is_recording_hotkey: bool = false,
    /// Whether the user had suspended hotkeys, which only they resume.
    are_hotkeys_suspended: bool = false,
};

/// Takes ownership of `replacement`, which becomes the running store.
pub fn run(app: *App, replacement: ?config.ProfileStore, global_draft: ?*config.Global) !void {
    var pending = replacement;
    errdefer if (pending) |*store| store.deinit();
    const main_mailbox = app.mailbox();
    // Shared by every profile, so a Save's global draft holds what comes next.
    const next_global = global_draft orelse &app.global_settings;
    const reads_game_logs = next_global.readsGameLogs();

    const plan: restart_plan.Plan = .init(.{
        .is_profile_replaced = pending != null,
        .has_thumbnail_set = app.rebuilt.thumbnail_set != null,
        .has_monitor = app.rebuilt.chatlog_monitor != null,
        .is_monitor_on_next_folders = if (app.rebuilt.chatlog_monitor) |monitor| reads_game_logs and monitor.runsWith(&next_global.chatlog) else false,
        .is_chatlog_enabled_next = reads_game_logs,
        .has_global_draft = global_draft != null,
    });
    if (!reads_game_logs) slog.info("Chatlog monitoring disabled", .{});

    var restart: Restart = .{ .mailbox = main_mailbox, .pending = &pending, .global_draft = global_draft };
    // Between the old hotkey manager going and the new one coming, so a key held through a Save keeps its verdict.
    hooks.hold();
    defer hooks.releaseHold();

    for (plan.steps(), 0..) |step, index| {
        runStep(app, step, &restart) catch |err| {
            const recovery = plan.recovery(index);
            for (recovery.steps()) |recovery_step| {
                runStep(app, recovery_step, &restart) catch |recovery_err| {
                    slog.err("Failed to recover from the failed reload ({s}): {}", .{ @tagName(recovery_step), recovery_err });
                };
            }
            return err;
        };
    }
}

/// Logs its own failures.
fn runStep(app: *App, step: restart_plan.Step, restart: *Restart) !void {
    switch (step) {
        .pause_monitor => {
            const monitor = app.rebuilt.chatlog_monitor orelse return;
            monitor.stopWorkerThread();
            slog.debug("Paused chatlog monitor for reload (scan state preserved)", .{});
        },
        .destroy_monitor => {
            app.destroyChatlogMonitor();
            slog.debug("Cleaned up chatlog monitor", .{});
        },
        .adopt_global_draft => if (restart.global_draft) |draft| {
            app.global_settings.adopt(draft);
            syncSimpleMode(app);
            app.syncPanels();
        },
        .destroy_hotkey_manager => {
            const manager = app.rebuilt.hotkey_manager orelse return;
            restart.is_recording_hotkey = manager.is_dialog_suspended;
            restart.are_hotkeys_suspended = manager.are_hotkeys_suspended;
            app.destroyHotkeyManager();
            slog.debug("Cleaned up hotkey manager", .{});
        },
        .install_profile => {
            const store = restart.pending.* orelse return;
            app.store.deinit();
            app.store = store;
            restart.pending.* = null;
            syncSimpleMode(app);
            // At once, as a kept set's caches borrow from the store just freed.
            if (app.rebuilt.thumbnail_set) |thumbnail_set| thumbnail_set.refreshAllThumbnailConfigCaches();
            app.persistent.roster.clearAlerts();
            app.persistent.roster.restartMinimizeDelays(.now());
            // Not dumped in full as at startup: that stalled profile switches while the debug console was open.
            slog.info("Loaded new config: {s}", .{app.store.saved.profile_name});
            app.syncPanels();
        },
        .record_last_used_profile => app.global_settings.updateLastUsed(app.io, app.store.saved.profile_name) catch |err| {
            slog.warn("Failed to update global settings: {}", .{err});
        },
        .rescan_windows => restart.eve_windows = rescanWindows(app),
        .refresh_roster_config => {
            const is_hiding_changed = syncNameHiding(app);
            app.persistent.roster.refreshConfig(&app.store.live, &app.persistent.auto_colors, .all);
            // A Save doesn't restyle the thumbnails, and their names are cached.
            if (is_hiding_changed) app.restyleThumbnails(.none);
        },
        .build_thumbnail_set => {
            app.buildThumbnailSet(restart.eve_windows) catch |err| {
                slog.err("Failed to create thumbnail set: {}", .{err});
                return err;
            };
            slog.debug("Built {} thumbnail(s)", .{restart.eve_windows.len});
        },
        .restyle_thumbnail_set => {
            const thumbnail_set = app.rebuilt.thumbnail_set orelse return;
            // Reset as a new set would start: no hover zoom on a thumbnail about to move, and no hand-hidden state left from the last profile.
            thumbnail_set.hideHoverZoom();
            thumbnail_set.resetVisibility();
            app.followViewMode();
            app.restyleThumbnails(.all);
            slog.debug("Restyled {} thumbnail(s)", .{thumbnail_set.thumbnails.items.len});
        },
        .populate_thumbnail_set => if (app.rebuilt.thumbnail_set) |thumbnail_set| thumbnail_set.populate(restart.eve_windows),
        .clear_log_readings => {
            app.persistent.roster.clearLogReadings();
            slog.debug("Cleared what the logs last showed", .{});
        },
        .apply_monitor_settings => if (app.rebuilt.chatlog_monitor) |monitor| {
            monitor.applySettings(&app.global_settings.chatlog);
            slog.info("Kept chatlog monitoring without rescanning logs", .{});
        },
        // Created with its worker thread stopped, so the trackers can be wired in before it runs.
        .create_monitor => app.rebuilt.chatlog_monitor = chatlog.Monitor.create(app.allocator, app.io, &app.global_settings.chatlog, &app.global_settings, &app.character_ids, app.mailbox()) catch |err| blk: {
            slog.err("Failed to create chatlog monitor: {}", .{err});
            break :blk null;
        },
        .setup_trackers => app.trackers.setup(&app.store.saved, app.rebuilt.chatlog_monitor),
        .apply_monitor_profile => if (app.rebuilt.chatlog_monitor) |monitor| monitor.applyProfile(&app.store.saved),
        .start_monitor => if (app.rebuilt.chatlog_monitor) |monitor| startChatlogWorker(monitor),
        .add_monitor_characters => if (app.rebuilt.chatlog_monitor) |monitor| {
            addChatlogCharacters(monitor, restart.eve_windows);
            slog.info("Started chatlog monitoring", .{});
        },
        .create_hotkey_manager => {
            createHotkeyManager(app, restart) catch |err| {
                slog.err("Failed to create hotkey manager: {}", .{err});
                return err;
            };
            slog.debug("Created hotkey manager", .{});
        },
        .set_tick_interval => {
            const new_interval = app.tickIntervalFor(restart.eve_windows.len);
            app.setTickInterval(new_interval) catch |err| {
                // At startup there's no timer to keep, and without one nothing runs.
                if (app.tick_interval_ms == 0) {
                    slog.err("Failed to create the tick timer: {}", .{err});
                    return err;
                }
                slog.warn("Failed to update the timer interval to {} ms, keeping {} ms: {}", .{ new_interval, app.tick_interval_ms, err });
                return;
            };
            slog.debug("Updated timer interval to {} ms", .{new_interval});
        },
    }
}

/// Points the profile at the roster's stand-ins while Hide Character Names is on, hiding names already shown as it turns on; true if it turned.
fn syncNameHiding(app: *App) bool {
    const roster = &app.persistent.roster;
    const is_hiding = app.global_settings.hide_character_names;
    app.store.setNameBook(if (is_hiding) &roster.names else null);
    if (is_hiding == roster.is_hiding_names) return false;
    roster.is_hiding_names = is_hiding;
    slog.info("Hide Character Names turned {s}", .{if (is_hiding) "on" else "off"});
    if (!is_hiding) return true;
    roster.clearAlerts();
    app.persistent.notifications.history.hideNames(&app.store.live);
    app.persistent.intel.history.hideNames(&app.store.live);
    return true;
}

/// Copies Simple Mode into the running profile; turning it on drops the cycle exclusions and check marks it can neither show nor undo.
fn syncSimpleMode(app: *App) void {
    const is_simple_mode = app.global_settings.simple_mode;
    app.store.setSimpleMode(is_simple_mode);
    if (!is_simple_mode) return;
    for ([_]*exclusions.Exclusions{ &app.persistent.exclusions, &app.persistent.check_marks }) |marks| {
        for (marks.names.items) |name| app.persistent.roster.bumpByName(name);
        marks.clear();
    }
}

/// Applies the new profile's window filters; a failed scan keeps the tracked windows.
fn rescanWindows(app: *App) []const scout.EveWindow {
    app.scout.scanForEveWindows(app.store.saved.window_filters.items) catch |err| {
        slog.err("Failed to scan for EVE windows: {}", .{err});
    };
    app.scout.pruneNonMatchingWindows(app.store.saved.window_filters.items);
    // Before the thumbnail set takes up these windows, since it reads their clients.
    app.syncRoster(app.scout.eveWindows());
    return app.scout.eveWindows();
}

/// A hotkey registration failure is logged, not fatal.
fn createHotkeyManager(app: *App, restart: *const Restart) !void {
    // Before anything can fail, so group cycling always matches the saved groups.
    app.cycle.reset(app.allocator, app.store.saved.hotkey_groups.items.len);
    const manager = try app.allocator.create(HotkeyManager);
    manager.* = .init(app.allocator, .{
        .store = &app.store,
        .global_settings = &app.global_settings,
        .mailbox = restart.mailbox,
    });
    manager.are_hotkeys_suspended = restart.are_hotkeys_suspended;
    // Stays paused, so the dialog's resume releases the Win key capture it armed and registers the hotkeys.
    manager.is_dialog_suspended = restart.is_recording_hotkey;
    app.rebuilt.hotkey_manager = manager;

    if (!restart.is_recording_hotkey) manager.registerHotkeys() catch |err| {
        slog.warn("Failed to register hotkeys, continuing without hotkey support: {}", .{err});
    };
    manager.syncFocusFilter(app.scout.eveWindows());
    // No focus event follows a reload while the same client stays in front.
    focus.resyncCycles(app);
}

fn addChatlogCharacters(monitor: *chatlog.Monitor, windows: []const scout.EveWindow) void {
    for (windows) |eve_window| {
        if (!eve_window.is_eve_client) continue;
        monitor.addCharacter(eve_window.character_name) catch |err| {
            slog.err("Failed to add '{s}' to the chatlog monitor: {}", .{ eve_window.character_name, err });
        };
    }
}

fn startChatlogWorker(monitor: *chatlog.Monitor) void {
    monitor.startWorkerThread() catch |err| {
        slog.warn("Failed to start chatlog worker thread: {}", .{err});
    };
}
