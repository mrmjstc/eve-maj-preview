//! The profile's live activity trackers, and the throttled push of their values onto the roster.
const std = @import("std");
const clock = @import("../platform/clock.zig");
const config_mod = @import("../config.zig");
const activity = @import("../config/activity.zig");
const stats_mod = @import("stats.zig");
const roster_mod = @import("../clients/roster.zig");
const scout = @import("../clients/scout.zig");
const chatlog = @import("../chatlog.zig");
const notifier_mod = @import("../notifications/notifier.zig");
const tracker_mod = @import("tracker.zig");
const resources_mod = @import("resources.zig");
const ping_mod = @import("ping.zig");
const schedule = @import("../util/schedule.zig");
const log = @import("../log.zig");

const ActivityStats = stats_mod.ActivityStats;
const Rates = stats_mod.Rates;
const Surface = activity.Surface;
const Roster = roster_mod.Roster;
const Config = config_mod.Config;
const Notifier = notifier_mod.Notifier;
const WindowSeconds = tracker_mod.WindowSeconds;
const slog = log.Scoped("activity");

/// Independent of the overlays' refresh; even an alert with no throttle repeats no faster than this.
const ALERT_CHECK_INTERVAL_MS: u64 = 1000;

/// What each throttled push in one tick shares.
const TickContext = struct {
    roster: *Roster,
    windows: []const scout.EveWindow,
    /// The tick's start.
    now: clock.Ticks,
    tick_interval_ms: u64,
};

pub const Trackers = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    /// Owned; the chatlog worker feeds it under its own lock.
    combat: ?*tracker_mod.CombatTracker = null,
    /// Owned; the chatlog worker feeds it under its own lock.
    mining: ?*tracker_mod.MiningTracker = null,
    /// Owned; the chatlog worker feeds it under its own lock.
    bounty: ?*tracker_mod.BountyTracker = null,
    /// Owned; main thread only.
    resources: ?*resources_mod.ResourceTracker = null,
    /// Owned; main thread only.
    ping: ?*ping_mod.Tracker = null,
    last_dps_updates: std.EnumArray(Surface, clock.Ticks) = .initFill(.{}),
    last_mining_updates: std.EnumArray(Surface, clock.Ticks) = .initFill(.{}),
    last_bounty_updates: std.EnumArray(Surface, clock.Ticks) = .initFill(.{}),
    last_resource_update: clock.Ticks = .{},
    last_ping_update: clock.Ticks = .{},
    last_alert_check: clock.Ticks = .{},

    pub fn init(allocator: std.mem.Allocator, io: std.Io) Trackers {
        return .{ .allocator = allocator, .io = io };
    }

    /// Keeps enabled trackers' history; without `monitor`, the log-fed trackers are dropped.
    pub fn setup(self: *Trackers, config: *const Config, monitor: ?*chatlog.Monitor) void {
        // Checked before reconcile, which can free a tracker the worker still reads.
        if (monitor) |active_monitor| {
            if (!active_monitor.isWorkerStopped("trackers")) return;
        }
        const has_monitor = monitor != null;
        const list_view = &config.list_view;
        const dps_windows: WindowSeconds = .init(.{ .thumbnails = config.combat.window_seconds, .client_list = list_view.dps_window_seconds });
        const mining_windows: WindowSeconds = .init(.{ .thumbnails = config.mining.window_seconds, .client_list = list_view.mining_window_seconds });
        const bounty_windows: WindowSeconds = .init(.{ .thumbnails = config.bounty.window_seconds, .client_list = list_view.bounty_window_seconds });
        self.reconcile(tracker_mod.CombatTracker, &self.combat, has_monitor and config.tracksCombat(), dps_windows, "Combat DPS");
        self.reconcile(tracker_mod.MiningTracker, &self.mining, has_monitor and config.tracksMining(), mining_windows, "Mining rate");
        self.reconcile(tracker_mod.BountyTracker, &self.bounty, has_monitor and config.tracksBounty(), bounty_windows, "Bounty rate");
        self.setupSampler(resources_mod.ResourceTracker, &self.resources, config.tracksResources(), "Resource usage");
        self.setupSampler(ping_mod.Tracker, &self.ping, config.tracksPing(), "Ping");

        if (monitor) |active_monitor| active_monitor.setTrackers(self.combat, self.mining, self.bounty);
    }

    /// Doesn't log, since it runs in shutdown defers that may race process exit.
    pub fn deinit(self: *Trackers) void {
        self.destroy(tracker_mod.CombatTracker, &self.combat, null);
        self.destroy(tracker_mod.MiningTracker, &self.mining, null);
        self.destroy(tracker_mod.BountyTracker, &self.bounty, null);
        self.destroy(resources_mod.ResourceTracker, &self.resources, null);
        self.destroy(ping_mod.Tracker, &self.ping, null);
    }

    fn reconcile(self: *Trackers, comptime T: type, slot: *?*T, is_enabled: bool, window_seconds: WindowSeconds, label: []const u8) void {
        if (!is_enabled) {
            self.destroy(T, slot, label);
            slog.debug("{s} tracking disabled", .{label});
            return;
        }
        if (slot.*) |tracker| {
            tracker.setWindowSeconds(window_seconds);
            slog.debug("{s} tracking kept ({d}s window, {d}s in the client list)", .{ label, window_seconds.get(.thumbnails), window_seconds.get(.client_list) });
            return;
        }
        const tracker = self.allocator.create(T) catch |err| {
            slog.err("Failed to create {s} tracker: {}", .{ label, err });
            return;
        };
        tracker.* = .init(self.allocator, self.io, window_seconds);
        slot.* = tracker;
        slog.debug("{s} tracking enabled ({d}s window, {d}s in the client list)", .{ label, window_seconds.get(.thumbnails), window_seconds.get(.client_list) });
    }

    /// For the trackers that sample the OS rather than read the logs.
    fn setupSampler(self: *Trackers, comptime T: type, slot: *?*T, is_enabled: bool, label: []const u8) void {
        if (!is_enabled) {
            self.destroy(T, slot, null);
            return;
        }
        if (slot.* != null) return;
        const tracker = self.allocator.create(T) catch |err| {
            slog.err("Failed to create {s} tracker: {}", .{ label, err });
            return;
        };
        tracker.* = .init(self.allocator);
        slot.* = tracker;
        slog.debug("{s} tracking enabled", .{label});
    }

    fn destroy(self: *Trackers, comptime T: type, slot: *?*T, label: ?[]const u8) void {
        const tracker = slot.* orelse return;
        slot.* = null;
        tracker.deinit();
        self.allocator.destroy(tracker);
        if (label) |name| slog.debug("Cleaned up {s} tracker", .{name});
    }

    /// `now` is the tick's start, so the schedule holds however long the work takes.
    pub fn tick(self: *Trackers, config: *const Config, windows: []const scout.EveWindow, now: clock.Ticks, tick_interval_ms: u64, notifier: *const Notifier) void {
        const context: TickContext = .{ .roster = notifier.roster, .windows = windows, .now = now, .tick_interval_ms = tick_interval_ms };
        for (std.enums.values(Surface)) |surface| self.pushRates(config, surface, context);

        if (schedule.isDue(now.elapsedSince(self.last_alert_check), ALERT_CHECK_INTERVAL_MS, tick_interval_ms)) {
            self.last_alert_check = now;
            self.checkAlerts(notifier, config, windows, now);
        }

        self.setupSampler(resources_mod.ResourceTracker, &self.resources, config.tracksResources(), "Resource usage");
        if (self.resources) |tracker| {
            if (schedule.isDue(now.elapsedSince(self.last_resource_update), config.resources.update_interval_ms, tick_interval_ms)) {
                self.last_resource_update = now;
                pushResources(tracker, notifier.roster, windows, now);
            }
        }

        self.setupSampler(ping_mod.Tracker, &self.ping, config.tracksPing(), "Ping");
        if (self.ping) |tracker| {
            var has_changed = tracker.poll();
            if (schedule.isDue(now.elapsedSince(self.last_ping_update), config.ping.update_interval_ms, tick_interval_ms)) {
                self.last_ping_update = now;
                tracker.sample(windows);
                has_changed = true;
            }
            if (has_changed) pushPing(tracker, notifier.roster, windows);
        }
    }

    /// A tracker can be running for its alerts or the other surface alone, when a pushed rate would only cause redraws.
    fn pushRates(self: *Trackers, config: *const Config, surface: Surface, context: TickContext) void {
        const list_view = &config.list_view;
        if (self.combat) |tracker| {
            const interval_ms = switch (surface) {
                .thumbnails => config.combat.update_interval_ms,
                .client_list => list_view.dps_update_interval_ms,
            };
            if (config.showsDps(surface)) pushThrottled(tracker_mod.CombatTracker, pushDps, tracker, surface, context, self.last_dps_updates.getPtr(surface), interval_ms);
        }
        if (self.mining) |tracker| {
            const interval_ms = switch (surface) {
                .thumbnails => config.mining.update_interval_ms,
                .client_list => list_view.mining_update_interval_ms,
            };
            if (config.showsMiningRate(surface)) pushThrottled(tracker_mod.MiningTracker, pushMining, tracker, surface, context, self.last_mining_updates.getPtr(surface), interval_ms);
        }
        if (self.bounty) |tracker| {
            const interval_ms = switch (surface) {
                .thumbnails => config.bounty.update_interval_ms,
                .client_list => list_view.bounty_update_interval_ms,
            };
            if (config.showsBountyRate(surface)) pushThrottled(tracker_mod.BountyTracker, pushBounty, tracker, surface, context, self.last_bounty_updates.getPtr(surface), interval_ms);
        }
    }

    fn checkAlerts(self: *const Trackers, notifier: *const Notifier, config: *const Config, windows: []const scout.EveWindow, now: clock.Ticks) void {
        const idle_ms: u64 = @as(u64, config.mining.idle_alert_window_seconds) * std.time.ms_per_s;
        const mining_stopped_ms: u64 = @as(u64, config.mining.stopped_alert_window_seconds) * std.time.ms_per_s;
        const shooting_stopped_ms: u64 = @as(u64, config.combat.stopped_alert_window_seconds) * std.time.ms_per_s;
        for (windows) |eve_window| {
            if (self.combat) |combat| {
                if (combat.query(eve_window.character_name, tracker_mod.CombatWindow.checkDamageAlert, .{}, false)) notifier.notify(eve_window.window, .{ .notification_type = .taking_damage });
                if (combat.query(eve_window.character_name, tracker_mod.CombatWindow.checkPlayerAlert, .{}, null)) |attacker| {
                    notifier.notify(eve_window.window, .{ .notification_type = .attacked_by_player, .source = attacker.slice() });
                }
                if (combat.query(eve_window.character_name, tracker_mod.CombatWindow.checkStoppedAlert, .{ now, shooting_stopped_ms }, false)) {
                    notifier.notify(eve_window.window, .{ .notification_type = .stopped_shooting });
                }
            }
            if (self.mining) |mining| {
                if (mining.query(eve_window.character_name, tracker_mod.MiningWindow.checkIdleAlert, .{ now, idle_ms }, false)) {
                    notifier.notify(eve_window.window, .{ .notification_type = .mining_idle });
                }
                if (mining.query(eve_window.character_name, tracker_mod.MiningWindow.checkStoppedAlert, .{ now, mining_stopped_ms }, false)) {
                    notifier.notify(eve_window.window, .{ .notification_type = .mining_stopped });
                }
            }
        }
    }
};

fn pushThrottled(comptime T: type, comptime per_window: fn (*T, *Roster, scout.EveWindow, clock.Ticks, Surface) void, tracker: *T, surface: Surface, context: TickContext, last_update: *clock.Ticks, interval_ms: u32) void {
    if (!schedule.isDue(context.now.elapsedSince(last_update.*), interval_ms, context.tick_interval_ms)) return;
    last_update.* = context.now;

    for (context.windows) |eve_window| {
        per_window(tracker, context.roster, eve_window, context.now, surface);
    }
}

fn pushDps(tracker: *tracker_mod.CombatTracker, roster: *Roster, eve_window: scout.EveWindow, now: clock.Ticks, surface: Surface) void {
    const dps = tracker.query(eve_window.character_name, tracker_mod.CombatWindow.computeDps, .{ now, surface }, .{ .incoming = 0.0, .outgoing = 0.0 });
    roster.updateRates(eve_window.window, surface, Rates.setDps, .{ dps.incoming, dps.outgoing });
}

fn pushMining(tracker: *tracker_mod.MiningTracker, roster: *Roster, eve_window: scout.EveWindow, now: clock.Ticks, surface: Surface) void {
    const rates = tracker.query(eve_window.character_name, tracker_mod.MiningWindow.computeRates, .{ now, surface }, .{ .m3 = 0.0, .isk = 0.0 });
    roster.updateRates(eve_window.window, surface, Rates.setMining, .{ rates.m3, rates.isk });
    const trend = tracker.query(eve_window.character_name, tracker_mod.MiningWindow.trend, .{ now, surface }, null);
    roster.updateRates(eve_window.window, surface, Rates.setMiningTrend, .{trend});
}

fn pushBounty(tracker: *tracker_mod.BountyTracker, roster: *Roster, eve_window: scout.EveWindow, now: clock.Ticks, surface: Surface) void {
    const isk_rate = tracker.query(eve_window.character_name, tracker_mod.BountyWindow.computeIskRate, .{ now, surface }, 0.0);
    roster.updateRates(eve_window.window, surface, Rates.setBounty, .{isk_rate});
}

fn pushResources(tracker: *resources_mod.ResourceTracker, roster: *Roster, windows: []const scout.EveWindow, now: clock.Ticks) void {
    tracker.sampleAll(windows, now);
    for (windows) |eve_window| {
        const stats = tracker.statsOf(eve_window.process_id);
        roster.updateStats(eve_window.window, ActivityStats.setResources, .{ stats.cpu_percent, stats.ram_mb, stats.vram_mb, stats.has_vram });
    }
}

fn pushPing(tracker: *const ping_mod.Tracker, roster: *Roster, windows: []const scout.EveWindow) void {
    for (windows) |eve_window| {
        const ping = tracker.pingOf(eve_window.process_id);
        roster.updateStats(eve_window.window, ActivityStats.setPing, .{ ping.is_connected, ping.round_trip_ms });
    }
}
