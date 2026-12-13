//! Follows which window has focus for the roster, the thumbnails, auto-minimize and cycling; hides the thumbnails once EVE has been out of focus a while.
const builtin = @import("builtin");
const win32 = @import("../platform/win32.zig");
const clock = @import("../platform/clock.zig");
const window_id = @import("../platform/window_id.zig");
const mailbox = @import("../platform/mailbox.zig");
const focus_grant = @import("../platform/windows/focus_grant.zig");
const keyboard_hook = @import("../hotkeys/keyboard_hook.zig");
const app_mod = @import("../app.zig");
const scout = @import("../clients/scout.zig");
const arrange = @import("../thumbnail/arrange.zig");
const events = @import("../events.zig");
const log = @import("../log.zig");

const App = app_mod.App;
const Mailbox = mailbox.Mailbox;
const WindowId = window_id.WindowId;
const slog = log.Scoped("focus");

/// App owns it, so a thumbnail set or hotkey manager rebuild keeps it; main thread only.
pub const Tracker = struct {
    foreground_hook: ?win32.HWINEVENTHOOK = null,
    is_hide_timer_pending: bool = false,
    /// The client hotkey cycling was last synced to; null while focus is outside EVE, so a client focused before its thumbnail exists is synced once it does.
    synced: ?WindowId = null,
    /// For the return-to-last-app hotkey: the last focused window that isn't a client, ours or the desktop shell.
    last_non_eve_foreground: ?WindowId = null,

    pub fn start(self: *Tracker) void {
        self.foreground_hook = win32.setWinEventHook(win32.EVENT_SYSTEM_FOREGROUND, foregroundProc);
        if (self.foreground_hook == null) slog.err("Failed to set up focus event hook", .{});
    }

    /// Before the main loop's window is destroyed.
    pub fn deinit(self: *Tracker, main_mailbox: ?Mailbox) void {
        if (builtin.os.tag == .windows) {
            if (self.foreground_hook) |hook| _ = win32.UnhookWinEvent(hook);
        }
        self.foreground_hook = null;
        self.cancelHideTimer(main_mailbox);
    }

    fn startHideTimer(self: *Tracker, main_mailbox: ?Mailbox, delay_ms: u32) void {
        const target = main_mailbox orelse return;
        events.Timer.hide_debounce.start(target, delay_ms) catch |err| {
            slog.err("Failed to start hide debounce timer: {}", .{err});
            return;
        };
        self.is_hide_timer_pending = true;
    }

    fn cancelHideTimer(self: *Tracker, main_mailbox: ?Mailbox) void {
        if (!self.is_hide_timer_pending) return;
        if (main_mailbox) |target| events.Timer.hide_debounce.stop(target);
        self.is_hide_timer_pending = false;
    }
};

/// `window`, a tracked client, took focus; false if focus has already moved on, since focus events can arrive late during rapid cycling.
pub fn onClientFocused(app: *App, window: WindowId) bool {
    app.focus.cancelHideTimer(app.mailbox());

    const current_foreground = WindowId.foreground();
    if (current_foreground != window) {
        slog.debug("Ignoring stale focus change (target={x}, current foreground={?x})", .{ window.toInt(), if (current_foreground) |foreground| foreground.toInt() else null });
        return false;
    }

    app.persistent.roster.setActive(window);
    if (builtin.os.tag == .windows) app.persistent.cpu_priority.focusClient(&app.global_settings.cpu_priority, app.scout.getWindows(), window, clock.Ticks.now());
    if (app.rebuilt.thumbnail_set) |thumbnail_set| thumbnail_set.reconcileThumbnailStates();
    if (app.persistent.roster.isEveClient(window)) app.persistent.auto_minimizer.recordFocus(window);
    syncCycles(app, window);
    return true;
}

/// Before `window` is brought forward, so a slowed client draws its first frame at full speed.
pub fn beforeActivate(app: *App, window: WindowId) void {
    if (builtin.os.tag == .windows) app.persistent.cpu_priority.focusClient(&app.global_settings.cpu_priority, app.scout.getWindows(), window, clock.Ticks.now());
}

/// Per tick, after App.syncRoster: records the active client for auto-minimize, and takes up a focus or rename the focus hook missed.
pub fn afterActiveRefresh(app: *App, name_changes: []const scout.NameChange) void {
    const active = app.persistent.roster.active orelse return;
    if (app.persistent.roster.isEveClient(active)) app.persistent.auto_minimizer.recordFocus(active);
    if (!app.persistent.roster.contains(active)) {
        app.focus.synced = null;
        return;
    }

    if (app.focus.synced != active) {
        _ = onClientFocused(app, active);
        return;
    }
    // Cycle cursors are keyed by name and a rename fires no focus event, so the focused window must re-sync under its new one.
    const was_renamed = for (name_changes) |change| {
        if (change.window == active) break true;
    } else false;
    if (was_renamed) syncCycles(app, active);
}

/// The hide debounce timer fired, so no EVE window has had focus for hide_debounce_ms.
pub fn onHideTimer(app: *App) void {
    app.focus.cancelHideTimer(app.mailbox());
    const thumbnail_set = app.rebuilt.thumbnail_set orelse return;
    thumbnail_set.autoHideAfterFocusLoss();
}

/// X11's active window changed, as _NET_ACTIVE_WINDOW reports it; Windows' hook runs foregroundProc instead.
pub fn onForegroundChanged(app: *App) void {
    app.wake();
    // Now rather than at the next tick, so keys reach an app brought forward at once.
    if (app.rebuilt.hotkey_manager) |manager| manager.syncFocusFilter(app.scout.getWindows());
    const window = WindowId.foreground() orelse return;
    noteOtherApp(app, window);
    followForeground(app, window);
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
        _ = onClientFocused(app, window);
        return;
    }
    app.focus.synced = null;
    // A new client can take focus before a scan finds it: that's neither another app nor a reason to hide, and afterActiveRefresh picks it up.
    if (scout.matchesFilters(app.store.saved.window_filters.items, window)) {
        slog.debug("Client window focused before a scan found it ({x})", .{window.toInt()});
        app.focus.cancelHideTimer(app.mailbox());
        return;
    }
    const auto_hide = app.store.live.shownAutoHide();
    if (auto_hide.is_enabled) {
        slog.debug("Untracked window focused ({x}), starting {}ms debounce timer (auto-hide on)", .{ window.toInt(), auto_hide.delay_ms });
        app.focus.startHideTimer(app.mailbox(), auto_hide.delay_ms);
    } else {
        slog.debug("Untracked window focused ({x}), ignoring (auto-hide off)", .{window.toInt()});
    }
}

/// Keeps cycle positions in step with the focused client.
fn syncCycles(app: *App, window: WindowId) void {
    const client = app.persistent.roster.byWindow(window) orelse return;
    app.focus.synced = window;
    slog.debug("Tracked window focused: {s}", .{client.character_name});
    app.syncCyclesToFocused(client.character_name, window);
}

fn foregroundProc(_: win32.HWINEVENTHOOK, _: win32.DWORD, event_hwnd: ?win32.HWND, _: win32.LONG, _: win32.LONG, _: win32.DWORD, _: win32.DWORD) callconv(.c) void {
    const app = app_mod.g_app orelse return;
    app.wake();
    const hwnd = event_hwnd orelse return slog.debug("Foreground moved to no window", .{});
    logForegroundEvent(hwnd);

    if (app.rebuilt.thumbnail_set) |thumbnail_set| {
        if (thumbnail_set.getThumbnailByWindow(.fromHwnd(hwnd)) != null) {
            slog.debug("Thumbnail window got focus (ignoring): {*}", .{hwnd});
            return;
        }
        // A newly-foregrounded topmost window gets inserted above ours in the z-order band; push back unless it's shell UI allowed to stay on top.
        const ex_style = win32.GetWindowLongPtrA(hwnd, win32.GWL_EXSTYLE);
        if (ex_style & win32.WS_EX_TOPMOST != 0 and !win32.isExplorerOwned(hwnd)) {
            arrange.reassertTopmost(thumbnail_set);
        }
    }

    // Windows lifts the lock on a click or an Alt press, but not when focus leaves EVE another way.
    const window: WindowId = .fromHwnd(hwnd);
    if (!app.persistent.roster.isEveClient(window)) focus_grant.unlock();

    noteOtherApp(app, window);
    followForeground(app, window);
}

/// Diagnostics for switch-backs: what took the foreground, and how long since a key press reached a window.
fn logForegroundEvent(hwnd: win32.HWND) void {
    const last_press_ms = keyboard_hook.lastPassedPressMs();
    const now_ms: u32 = @truncate(win32.GetTickCount64());
    const since_press_ms: ?u32 = if (last_press_ms == 0) null else now_ms -% last_press_ms;
    slog.debug("Foreground event for {*} (foreground now {?*}), last key press to a window {?d} ms ago", .{ hwnd, win32.GetForegroundWindow(), since_press_ms });
}
