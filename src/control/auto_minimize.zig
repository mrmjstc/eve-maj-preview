//! Minimizing EVE clients left inactive, and the hotkey and tray toggle for it.
const std = @import("std");
const monitor_id = @import("../platform/monitor_id.zig");
const clock = @import("../platform/clock.zig");
const window_id = @import("../platform/window_id.zig");
const config_mod = @import("../config.zig");
const animation = @import("../clients/animation.zig");
const roster = @import("../clients/roster.zig");
const notifier_mod = @import("../notifications/notifier.zig");
const minimize_rules = @import("minimize_rules.zig");
const log = @import("../log.zig");

const Config = config_mod.Config;
const Notifier = notifier_mod.Notifier;
const WindowId = window_id.WindowId;
const MonitorId = monitor_id.MonitorId;
const slog = log.Scoped("auto_minimize");

/// How long a client gets to act on a minimize request before it's asked again; a busy one can take several ticks.
const MINIMIZE_RETRY_MS = 1000;

/// App owns it, so a thumbnail set rebuild keeps it.
pub const AutoMinimizer = struct {
    allocator: std.mem.Allocator,
    last_focused_by_monitor: std.AutoHashMapUnmanaged(MonitorId, WindowId),
    /// The client last switched to, until an EVE client has focus; a frozen one doesn't take it until it recovers.
    awaited: ?WindowId = null,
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
        self.awaited = null;
        self.enabled_override = null;
    }

    /// Temporary, not saved to the profile (hotkey and tray action); announced on every client.
    pub fn toggle(self: *AutoMinimizer, config: *const Config, notifier: *const Notifier) void {
        const is_enabled = !self.isEnabled(config);
        self.enabled_override = .{ .is_enabled = is_enabled, .was_setting_enabled = config.auto_minimize.enabled };
        slog.info("Auto-minimize toggled: {s}", .{if (is_enabled) "enabled" else "disabled"});
        notifier.notifyAll(.{ .notification_type = .auto_minimize_toggle, .state = if (is_enabled) .on else .off });
    }

    pub fn isEnabled(self: *const AutoMinimizer, config: *const Config) bool {
        if (!config.allowsAutoMinimize()) return false;
        const setting = config.auto_minimize.enabled;
        const override = self.enabled_override orelse return setting;
        return if (override.was_setting_enabled == setting) override.is_enabled else setting;
    }

    /// `source` took focus; pass only an EVE client, since focusing a window filter's app counts as EVE losing focus.
    pub fn recordFocus(self: *AutoMinimizer, source: WindowId) void {
        const monitor = MonitorId.forWindow(source) orelse return;

        // A window that moved monitors must not stay recorded under its old one.
        var stale: ?MonitorId = null;
        var it = self.last_focused_by_monitor.iterator();
        while (it.next()) |entry| {
            if (entry.value_ptr.* == source and entry.key_ptr.* != monitor) {
                stale = entry.key_ptr.*;
                break;
            }
        }
        if (stale) |old_monitor| _ = self.last_focused_by_monitor.remove(old_monitor);

        self.last_focused_by_monitor.put(self.allocator, monitor, source) catch |err| {
            slog.err("Failed to record last-focused client for monitor: {}", .{err});
        };
    }

    /// `source` was just switched to, so it's spared until an EVE client has focus.
    pub fn awaitFocus(self: *AutoMinimizer, source: WindowId) void {
        self.awaited = source;
    }

    /// Whether a client's delay runs out within `window_ms`, or did lately enough that a retry may still be due.
    pub fn isDueWithin(self: *const AutoMinimizer, config: *const Config, clients: []const roster.Client, active_source: ?WindowId, now: clock.Ticks, window_ms: u64) bool {
        if (!self.isEnabled(config)) return false;
        const delay_ms = config.auto_minimize.delay_ms;
        for (clients) |client| {
            if (!client.is_eve_client or client.was_minimized or client.is_excluded_from_minimize or client.window == active_source or client.window == self.awaited) continue;
            const inactive_ms = now.elapsedSince(client.inactive_since);
            if (inactive_ms + window_ms >= delay_ms and inactive_ms < delay_ms + MINIMIZE_RETRY_MS + window_ms) return true;
        }
        return false;
    }

    /// Call once per tick, after Roster.refreshMinimized and setActive; `dragged`'s client is never minimized or timed.
    pub fn check(self: *AutoMinimizer, config: *const Config, clients: []roster.Client, active_source: ?WindowId, dragged: ?WindowId) void {
        const now: clock.Ticks = .now();
        // active_source is the literal foreground window, so it's non-null even on a non-EVE app.
        const focused_eve: ?WindowId = if (active_source) |focused| (if (isEveClient(clients, focused)) focused else null) else null;
        if (focused_eve != null) self.awaited = null;
        // Refreshed even while disabled, so re-enabling doesn't count the disabled stretch as inactivity.
        for (clients) |*client| {
            if (client.window == dragged) continue;
            if (client.window == active_source or client.window == self.awaited or client.was_minimized) {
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
        // Looked up for the first candidate only, as most ticks have none and each lookup asks the X server on Linux.
        var focused_monitor: ??MonitorId = null;

        for (clients) |*client| {
            const facts: minimize_rules.Client = .{
                .is_eve_client = client.is_eve_client,
                .is_dragging = client.window == dragged,
                .is_focused = client.window == active_source or client.window == self.awaited,
                .was_minimized = client.was_minimized,
                .is_minimize_pending = if (client.minimize_requested_at) |requested_at| now.elapsedSince(requested_at) < MINIMIZE_RETRY_MS else false,
                .is_excluded = client.is_excluded_from_minimize,
                .inactive_ms = now.elapsedSince(client.inactive_since),
            };
            // Ruled out first, without monitor lookups; a minimized window is parked off-screen and reports the wrong monitor.
            if (!minimize_rules.isCandidate(settings, facts)) continue;
            const monitor = focused_monitor orelse looked_up: {
                const found = if (focused_eve) |focused| MonitorId.forWindow(focused) else null;
                focused_monitor = found;
                break :looked_up found;
            };
            const placement: minimize_rules.Placement = .{
                .is_on_other_monitor = if (monitor) |active_monitor| MonitorId.forWindow(client.window) != active_monitor else false,
                .is_last_active_on_its_monitor = self.isLastActiveOnItsMonitor(clients, client.window),
            };
            if (minimize_rules.isSpared(settings, placement, focused_eve != null)) continue;
            if (!client.window.exists()) continue;

            // No refocus afterwards: the focused client is the tick's snapshot, which after a bounce is the wrong one.
            animation.minimizeClient(config, client.window);
            client.minimize_requested_at = now;
            slog.info("Auto-minimized {s} (inactive {}ms)", .{ client.character_name, facts.inactive_ms });
        }
    }

    /// Also true when the monitor has no live recorded client, sparing everyone there.
    fn isLastActiveOnItsMonitor(self: *const AutoMinimizer, clients: []const roster.Client, source: WindowId) bool {
        const monitor = MonitorId.forWindow(source) orelse return true;
        const last_active = self.last_focused_by_monitor.get(monitor) orelse return true;
        if (find(clients, last_active) == null) return true;
        return last_active == source;
    }

    fn dropStaleOverride(self: *AutoMinimizer, config: *const Config) void {
        const override = self.enabled_override orelse return;
        if (override.was_setting_enabled != config.auto_minimize.enabled) self.enabled_override = null;
    }
};

fn find(clients: []const roster.Client, window: WindowId) ?*const roster.Client {
    for (clients) |*client| {
        if (client.window == window) return client;
    }
    return null;
}

/// Whether `window` is a tracked EVE client, not a window filter's window.
fn isEveClient(clients: []const roster.Client, window: WindowId) bool {
    const client = find(clients, window) orelse return false;
    return client.is_eve_client;
}
