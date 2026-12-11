//! Minimizing EVE clients left inactive, and the hotkey and tray toggle for it.
const std = @import("std");
const win32 = @import("../platform/win32.zig");
const clock = @import("../platform/clock.zig");
const config_mod = @import("../config.zig");
const animation = @import("../clients/animation.zig");
const roster = @import("../clients/roster.zig");
const minimize_rules = @import("minimize_rules.zig");
const log = @import("../log.zig");

const Config = config_mod.Config;
const slog = log.Scoped("auto_minimize");

/// How long a client gets to act on a minimize request before it's asked again; a busy one can take several ticks.
const MINIMIZE_RETRY_MS = 1000;

/// App owns it, so a thumbnail set rebuild keeps it.
pub const AutoMinimizer = struct {
    allocator: std.mem.Allocator,
    last_focused_by_monitor: std.AutoHashMapUnmanaged(win32.HMONITOR, win32.HWND),
    /// From the hotkey or tray, never saved; dropped once the setting it overrode changes.
    enabled_override: ?Override = null,

    const Override = struct { is_enabled: bool, was_setting_enabled: bool };

    pub fn init(allocator: std.mem.Allocator) AutoMinimizer {
        return .{ .allocator = allocator, .last_focused_by_monitor = .empty };
    }

    pub fn deinit(self: *AutoMinimizer) void {
        self.last_focused_by_monitor.deinit(self.allocator);
    }

    /// For another profile, which starts from its own setting with no focus history.
    pub fn reset(self: *AutoMinimizer) void {
        self.last_focused_by_monitor.clearRetainingCapacity();
        self.enabled_override = null;
    }

    /// Temporary, not saved to the profile (hotkey and tray action); returns whether it's now on.
    pub fn toggle(self: *AutoMinimizer, config: *const Config) bool {
        const is_enabled = !self.isEnabled(config);
        self.enabled_override = .{ .is_enabled = is_enabled, .was_setting_enabled = config.auto_minimize.enabled };
        slog.info("Auto-minimize toggled: {s}", .{if (is_enabled) "enabled" else "disabled"});
        return is_enabled;
    }

    /// Also true when the monitor has no live recorded client, sparing everyone there.
    fn isLastActiveOnItsMonitor(self: *const AutoMinimizer, clients: []const roster.Client, source_hwnd: win32.HWND) bool {
        const monitor = win32.MonitorFromWindow(source_hwnd, win32.MONITOR_DEFAULTTONEAREST) orelse return true;
        const last_active = self.last_focused_by_monitor.get(monitor) orelse return true;
        if (find(clients, last_active) == null) return true;
        return last_active == source_hwnd;
    }

    pub fn isEnabled(self: *const AutoMinimizer, config: *const Config) bool {
        const setting = config.auto_minimize.enabled;
        const override = self.enabled_override orelse return setting;
        return if (override.was_setting_enabled == setting) override.is_enabled else setting;
    }

    fn dropStaleOverride(self: *AutoMinimizer, config: *const Config) void {
        const override = self.enabled_override orelse return;
        if (override.was_setting_enabled != config.auto_minimize.enabled) self.enabled_override = null;
    }

    /// `source_hwnd` took focus; pass only an EVE client, since focusing a window filter's app counts as EVE losing focus.
    pub fn recordFocus(self: *AutoMinimizer, source_hwnd: win32.HWND) void {
        const monitor = win32.MonitorFromWindow(source_hwnd, win32.MONITOR_DEFAULTTONEAREST) orelse return;

        // A window that moved monitors must not stay recorded under its old one.
        var stale: ?win32.HMONITOR = null;
        var it = self.last_focused_by_monitor.iterator();
        while (it.next()) |entry| {
            if (entry.value_ptr.* == source_hwnd and entry.key_ptr.* != monitor) {
                stale = entry.key_ptr.*;
                break;
            }
        }
        if (stale) |old_monitor| _ = self.last_focused_by_monitor.remove(old_monitor);

        self.last_focused_by_monitor.put(self.allocator, monitor, source_hwnd) catch |err| {
            slog.err("Failed to record last-focused client for monitor: {}", .{err});
        };
    }

    /// Whether a client's delay runs out within `window_ms`, or did lately enough that a retry may still be due.
    pub fn isDueWithin(self: *const AutoMinimizer, config: *const Config, clients: []const roster.Client, active_source_hwnd: ?win32.HWND, now: clock.Ticks, window_ms: u64) bool {
        if (!self.isEnabled(config)) return false;
        const delay_ms = config.auto_minimize.delay_ms;
        for (clients) |client| {
            if (!client.is_eve_client or client.was_minimized or client.is_excluded_from_minimize or client.window.toHwnd() == active_source_hwnd) continue;
            const inactive_ms = now.elapsedSince(client.inactive_since);
            if (inactive_ms + window_ms >= delay_ms and inactive_ms < delay_ms + MINIMIZE_RETRY_MS + window_ms) return true;
        }
        return false;
    }

    /// Call once per tick, after Roster.refreshMinimized and setActive; `dragged_hwnd`'s client is never minimized or timed.
    pub fn check(self: *AutoMinimizer, config: *const Config, clients: []roster.Client, active_source_hwnd: ?win32.HWND, dragged_hwnd: ?win32.HWND) void {
        const now = clock.Ticks.now();
        // Refreshed even while disabled, so re-enabling doesn't count the disabled stretch as inactivity.
        for (clients) |*client| {
            if (client.window.toHwnd() == dragged_hwnd) continue;
            if (client.window.toHwnd() == active_source_hwnd or client.was_minimized) {
                client.inactive_since = now;
                client.minimize_requested_at = null;
            }
        }

        self.dropStaleOverride(config);
        if (!self.isEnabled(config)) return;
        if (clients.len == 0) return;

        const settings: minimize_rules.Settings = .{
            .delay_ms = config.auto_minimize.delay_ms,
            .exempts_last_active_on_focus_loss = config.auto_minimize.exempt_last_active_on_focus_loss,
        };
        // active_source_hwnd is the literal foreground window, so it's non-null even on a non-EVE app.
        const focused_eve_hwnd: ?win32.HWND = if (active_source_hwnd) |hwnd| (if (isEveClient(clients, hwnd)) hwnd else null) else null;
        const focused_monitor = if (focused_eve_hwnd) |hwnd| win32.MonitorFromWindow(hwnd, win32.MONITOR_DEFAULTTONEAREST) else null;

        for (clients) |*client| {
            // A minimized window is parked off-screen and reports the wrong monitor, but the rules skip it before reading that.
            const is_on_other_monitor = if (focused_monitor) |monitor|
                win32.MonitorFromWindow(client.window.toHwnd(), win32.MONITOR_DEFAULTTONEAREST) != monitor
            else
                false;
            const facts: minimize_rules.Client = .{
                .is_eve_client = client.is_eve_client,
                .is_dragging = client.window.toHwnd() == dragged_hwnd,
                .is_focused = client.window.toHwnd() == active_source_hwnd,
                .was_minimized = client.was_minimized,
                .is_minimize_pending = if (client.minimize_requested_at) |requested_at| now.elapsedSince(requested_at) < MINIMIZE_RETRY_MS else false,
                .is_excluded = client.is_excluded_from_minimize,
                .inactive_ms = now.elapsedSince(client.inactive_since),
                .is_on_other_monitor = is_on_other_monitor,
                .is_last_active_on_its_monitor = self.isLastActiveOnItsMonitor(clients, client.window.toHwnd()),
            };
            if (!minimize_rules.shouldMinimize(settings, facts, focused_eve_hwnd != null)) continue;
            if (!win32.isWindow(client.window.toHwnd())) continue;

            // No refocus afterwards: the focused client is the tick's snapshot, which after a bounce is the wrong one.
            animation.showClient(config, client.window.toHwnd(), win32.SW_FORCEMINIMIZE);
            client.minimize_requested_at = now;
            slog.info("Auto-minimized {s} (inactive {}ms)", .{ client.character_name, facts.inactive_ms });
        }
    }
};

fn find(clients: []const roster.Client, hwnd: win32.HWND) ?*const roster.Client {
    for (clients) |*client| {
        if (client.window.toHwnd() == hwnd) return client;
    }
    return null;
}

/// Whether `hwnd` is a tracked EVE client, not a window filter's window.
fn isEveClient(clients: []const roster.Client, hwnd: win32.HWND) bool {
    const client = find(clients, hwnd) orelse return false;
    return client.is_eve_client;
}
