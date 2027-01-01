//! Follows which window has focus for the roster, the thumbnails, auto-minimize and cycling; hides the thumbnails and client list once EVE has been out of focus a while.
const std = @import("std");
const clock = @import("../platform/clock.zig");
const foreground_watch = @import("../platform/foreground_watch.zig");
const window_id = @import("../platform/window_id.zig");
const mailbox = @import("../platform/mailbox.zig");
const hooks = @import("../hotkeys/hooks.zig");
const app_mod = @import("../app.zig");
const scout = @import("../clients/scout.zig");
const client_history_mod = @import("client_history.zig");
const arrange = @import("../thumbnail/arrange.zig");
const events = @import("../events.zig");
const log = @import("../log.zig");

const App = app_mod.App;
const ClientHistory = client_history_mod.ClientHistory;
const ForegroundWatch = foreground_watch.ForegroundWatch;
const Mailbox = mailbox.Mailbox;
const WindowId = window_id.WindowId;
const slog = log.Scoped("focus");

const HIDE_TIMERS = [_]events.Timer{ .hide_debounce, .list_hide_debounce };

/// App owns it, so a thumbnail set or hotkey manager rebuild keeps it; main thread only.
pub const Tracker = struct {
    /// Null before start, and if it failed.
    watch: ?ForegroundWatch = null,
    /// Which of HIDE_TIMERS are running.
    pending_hides: std.EnumSet(events.Timer) = .empty,
    /// Whether focus leaving EVE has started the hides, so a tick doesn't start them again over what the user has since shown by hand.
    has_left_eve: bool = false,
    /// The client hotkey cycling was last synced to; null while focus is outside EVE, so a client focused before its thumbnail exists is synced once it does.
    synced: ?WindowId = null,
    /// For the return-to-last-app hotkey: the last focused window that isn't a client, ours or the desktop shell.
    last_non_eve_foreground: ?WindowId = null,
    client_history: ClientHistory = .{},

    pub fn start(self: *Tracker) void {
        self.watch = ForegroundWatch.open(onForeground) catch |err| {
            slog.err("Failed to start following the foreground window: {}", .{err});
            return;
        };
    }

    /// Before the main loop's window is destroyed.
    pub fn deinit(self: *Tracker, main_mailbox: ?Mailbox) void {
        if (self.watch) |*watch| watch.close();
        self.watch = null;
        window_id.restoreTaskbar();
        self.cancelHideTimers(main_mailbox);
    }

    fn startHideTimer(self: *Tracker, main_mailbox: ?Mailbox, timer: events.Timer, delay_ms: u32) void {
        const target = main_mailbox orelse return;
        timer.start(target, delay_ms) catch |err| {
            slog.err("Failed to start the {s} timer: {}", .{ @tagName(timer), err });
            return;
        };
        self.pending_hides.insert(timer);
    }

    fn cancelHideTimer(self: *Tracker, main_mailbox: ?Mailbox, timer: events.Timer) void {
        if (!self.pending_hides.contains(timer)) return;
        if (main_mailbox) |target| timer.stop(target);
        self.pending_hides.remove(timer);
    }

    fn cancelHideTimers(self: *Tracker, main_mailbox: ?Mailbox) void {
        self.has_left_eve = false;
        for (HIDE_TIMERS) |timer| self.cancelHideTimer(main_mailbox, timer);
    }
};

/// `window`, a tracked client, took focus; ignored if focus has already moved on, since focus events can arrive late during rapid cycling.
pub fn onClientFocused(app: *App, window: WindowId) void {
    app.focus.cancelHideTimers(app.mailbox());

    const current_foreground: ?WindowId = .foreground();
    if (current_foreground != window) {
        slog.debug("Ignoring stale focus change (target={x}, current foreground={?x})", .{ window.toInt(), if (current_foreground) |foreground| foreground.toInt() else null });
        return;
    }

    app.persistent.roster.setActive(window);
    const cpu_priority = app.global_settings.cpuPriorityInEffect();
    app.persistent.cpu_priority.focusClient(&cpu_priority, app.scout.eveWindows(), window, .now());
    if (app.rebuilt.thumbnail_set) |thumbnail_set| thumbnail_set.reconcileThumbnailStates();
    if (app.persistent.roster.isEveClient(window)) {
        app.persistent.auto_minimizer.recordFocus(window);
        app.focus.client_history.noteFocused(window);
    }
    syncCycles(app, window);
}

/// For the previous-client hotkey: the open EVE client focused most recently, other than the focused window.
pub fn previousClient(app: *const App) ?WindowId {
    const foreground: ?WindowId = .foreground();
    for (app.focus.client_history.recent()) |window| {
        if (window != foreground and app.persistent.roster.isEveClient(window)) return window;
    }
    return null;
}

/// Before `window` is brought forward, so a slowed client draws its first frame at full speed.
pub fn beforeActivate(app: *App, window: WindowId) void {
    const cpu_priority = app.global_settings.cpuPriorityInEffect();
    app.persistent.cpu_priority.focusClient(&cpu_priority, app.scout.eveWindows(), window, .now());
}

/// Per tick, after App.syncRoster: records the active client for auto-minimize, and takes up a rename or a change of focus the focus hook missed.
pub fn afterActiveRefresh(app: *App, name_changes: []const scout.NameChange) void {
    const active = app.persistent.roster.active orelse return;
    if (app.persistent.roster.isEveClient(active)) app.persistent.auto_minimizer.recordFocus(active);
    if (!app.persistent.roster.contains(active)) {
        app.focus.synced = null;
        // Windows can report another app's focus before that app has it, and the client still in front then cancels the hides.
        if (!app.focus.has_left_eve and !active.isOwn() and !scout.matchesFilters(app.store.saved.window_filters.items, active)) startAutoHides(app);
        return;
    }

    if (app.focus.synced != active) {
        onClientFocused(app, active);
        return;
    }
    // Cycle cursors are keyed by name and a rename fires no focus event, so the focused window must re-sync under its new one.
    const was_renamed = for (name_changes) |change| {
        if (change.window == active) break true;
    } else false;
    if (was_renamed) syncCycles(app, active);
}

/// After a reload reset every cycle position: they continue from the client in front.
pub fn resyncCycles(app: *App) void {
    const window = app.focus.synced orelse return;
    syncCycles(app, window);
}

/// No EVE window has had focus for the thumbnails' hide_debounce_ms.
pub fn onHideTimer(app: *App) void {
    app.focus.cancelHideTimer(app.mailbox(), .hide_debounce);
    const thumbnail_set = app.rebuilt.thumbnail_set orelse return;
    thumbnail_set.autoHideAfterFocusLoss();
}

/// No EVE window has had focus for the client list's hide_debounce_ms.
pub fn onListHideTimer(app: *App) void {
    app.focus.cancelHideTimer(app.mailbox(), .list_hide_debounce);
    const thumbnail_set = app.rebuilt.thumbnail_set orelse return;
    // Checked again, since the setting or focus may have changed while the timer ran.
    thumbnail_set.applyListAutoVisibility(thumbnail_set.isEveWindowForeground());
}

/// For the return-to-last-app hotkey: remembers `window` unless it's a client's, ours or the desktop shell's.
fn noteOtherApp(app: *App, window: WindowId) void {
    if (app.persistent.roster.contains(window) or scout.matchesFilters(app.store.saved.window_filters.items, window)) return;
    if (window.isOwn() or window.isDesktopShell()) return;
    app.focus.last_non_eve_foreground = window;
}

/// A client takes focus up; any other window starts the auto-hide, unless it's a client a scan hasn't found yet.
fn followForeground(app: *App, window: WindowId) void {
    if (app.persistent.roster.contains(window)) {
        onClientFocused(app, window);
        return;
    }
    app.focus.synced = null;
    // A new client can take focus before a scan finds it: that's neither another app nor a reason to hide, and afterActiveRefresh picks it up.
    if (scout.matchesFilters(app.store.saved.window_filters.items, window)) {
        slog.debug("Client window focused before a scan found it ({x})", .{window.toInt()});
        app.focus.cancelHideTimers(app.mailbox());
        return;
    }
    slog.debug("Untracked window focused ({x})", .{window.toInt()});
    startAutoHides(app);
}

fn startAutoHides(app: *App) void {
    app.focus.has_left_eve = true;
    const config = &app.store.live;
    startAutoHide(app, .hide_debounce, &config.thumbnail);
    startAutoHide(app, .list_hide_debounce, &config.list_view);
}

/// `settings`: the section with the hide_when_no_eve_focus and hide_debounce_ms `timer` follows.
fn startAutoHide(app: *App, timer: events.Timer, settings: anytype) void {
    if (!settings.hide_when_no_eve_focus) return;
    slog.debug("Starting the {s} timer for {} ms", .{ @tagName(timer), settings.hide_debounce_ms });
    app.focus.startHideTimer(app.mailbox(), timer, settings.hide_debounce_ms);
}

/// Keeps cycle positions in step with the focused client.
fn syncCycles(app: *App, window: WindowId) void {
    const client = app.persistent.roster.byWindow(window) orelse return;
    app.focus.synced = window;
    slog.debug("Tracked window focused: {s}", .{client.character_name});
    app.syncCyclesToFocused(client.character_name, window);
}

fn onForeground(foreground: ?WindowId) void {
    const app = app_mod.g_app orelse return;
    app.wake();
    // Now rather than at the next tick, so keys reach an app brought forward at once.
    if (app.rebuilt.hotkey_manager) |manager| manager.syncFocusFilter(app.scout.eveWindows());
    const window = foreground orelse return slog.debug("Foreground moved to no window", .{});
    logForegroundEvent(window);

    if (app.rebuilt.thumbnail_set) |thumbnail_set| {
        if (window.ownWindow()) |own| {
            if (thumbnail_set.thumbnailByWindow(own) != null) {
                slog.debug("Thumbnail window got focus (ignoring): {x}", .{window.toInt()});
                return;
            }
        }
        if (window.isTopmostApp()) arrange.reassertTopmost(thumbnail_set);
    }

    if (app.persistent.roster.isEveClient(window)) {
        window.putTaskbarBehind();
    } else {
        window.raiseTaskbar();
        window_id.unlockForeground();
    }
    noteOtherApp(app, window);
    followForeground(app, window);
}

/// Diagnostics for switch-backs: what took the foreground, and how long since a key press reached a window.
fn logForegroundEvent(window: WindowId) void {
    const last_press_ms = hooks.lastPassedPressMs();
    // The low-level hook stamps presses with the same 32-bit tick count.
    const now_ms: u32 = @truncate(clock.Ticks.now().ms);
    const since_press_ms: ?u32 = if (last_press_ms == 0) null else now_ms -% last_press_ms;
    const now_foreground: ?WindowId = .foreground();
    slog.debug("Foreground event for {x} (foreground now {?x}), last key press to a window {?d} ms ago", .{ window.toInt(), if (now_foreground) |current| current.toInt() else null, since_press_ms });
}
