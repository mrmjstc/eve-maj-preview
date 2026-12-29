//! Per-character combat, mining and bounty rates over a sliding window.
const std = @import("std");
const clock = @import("../platform/clock.zig");
const activity = @import("../config/activity.zig");
const lasers_mod = @import("lasers.zig");
const stats = @import("stats.zig");
const fixed_text = @import("../util/fixed_text.zig");
const log = @import("../log.zig");

const Ticks = clock.Ticks;
const FixedText = fixed_text.FixedText;
const MiningTrend = stats.MiningTrend;
const Surface = activity.Surface;
const slog = log.Scoped("activity_tracker");

/// Ring-buffer capacity per character; a window holding more events is rated over the time the newest 512 span.
const RING_CAPACITY = 512;

/// Keeps several modules' simultaneous lines from spiking a warm-up rate over a near-zero span.
const MIN_RATE_SPAN_MS: u64 = 3 * std.time.ms_per_s;

/// Lines landing this soon after a streak's first one (lasers cycling in step, one volley) count as its first moment.
const FIRST_MOMENT_MS: u64 = 1 * std.time.ms_per_s;

/// How long shots must span before their stopping alerts, so a lone volley doesn't; the setting's hint says "15 seconds" too.
const SUSTAINED_FIRE_MS: u64 = 15 * std.time.ms_per_s;

/// How far over its average the full rate can be and still count as steady; any lower shows rises that aren't real.
const STEADY_SHARE: f32 = 0.2;

/// How long each surface averages a rate over.
pub const WindowSeconds = std.EnumArray(Surface, u32);

/// One surface's window over the events every surface shares.
const Span = struct {
    window_ms: u64,
    /// The first event after a whole window of quiet.
    streak_start: Ticks = .{},
};

const WindowSum = struct {
    total: f32 = 0,
    after_first_moment: f32 = 0,
    event_count: usize = 0,
    after_first_moment_count: usize = 0,
    newest: Ticks = .{},

    /// While a streak has only its first moment, `to_now` spreads the total over the whole window, and `to_newest` gives no rate yet.
    const WarmUp = enum { to_now, to_newest };

    fn add(self: *WindowSum, amount: f32, timestamp: Ticks, streak_start: Ticks) void {
        self.total += amount;
        self.event_count += 1;
        if (timestamp.ms > self.newest.ms) self.newest = timestamp;
        if (timestamp.elapsedSince(streak_start) >= FIRST_MOMENT_MS) {
            self.after_first_moment += amount;
            self.after_first_moment_count += 1;
        }
    }

    /// Per second over the full ring's span, else the window once the streak fills it, else the streak so far; null while too short to trust.
    fn rate(self: WindowSum, span: Span, now: Ticks, ring_full_from: ?Ticks, warm_up: WarmUp) ?f32 {
        if (self.event_count == 0) return 0.0;
        if (ring_full_from) |from| {
            const covered_ms = now.elapsedSince(from);
            if (covered_ms < MIN_RATE_SPAN_MS) return null;
            return self.total / seconds(covered_ms);
        }
        const streak_ms = now.elapsedSince(span.streak_start);
        if (streak_ms >= span.window_ms) return self.total / seconds(span.window_ms);
        if (self.after_first_moment_count == 0) {
            if (warm_up == .to_newest or streak_ms < MIN_RATE_SPAN_MS) return null;
            return self.total / seconds(span.window_ms);
        }
        const end = switch (warm_up) {
            .to_now => now,
            .to_newest => self.newest,
        };
        const elapsed_ms = end.elapsedSince(span.streak_start);
        if (elapsed_ms < MIN_RATE_SPAN_MS) return null;
        return self.after_first_moment / seconds(elapsed_ms);
    }

    fn seconds(ms: u64) f32 {
        return @as(f32, @floatFromInt(ms)) / std.time.ms_per_s;
    }
};

pub const CombatEvent = struct {
    timestamp: Ticks,
    amount: u32,
    is_incoming: bool,
};

pub const Dps = struct { incoming: ?f32, outgoing: ?f32 };

pub const CombatWindow = struct {
    ring: Ring(CombatEvent),
    last_incoming_hit: Ticks = .{},
    /// Zero = never fired.
    last_damage_alert: Ticks = .{},
    last_player_hit: Ticks = .{},
    /// Zero = never fired.
    last_player_alert: Ticks = .{},
    /// Who landed last_player_hit.
    player_attacker: FixedText = .{},
    /// The first of the current run of shots, or zero between runs.
    shooting_since: Ticks = .{},
    /// The current run's latest shot, hit or miss; meaningless between runs.
    last_shot: Ticks = .{},

    pub fn init(window_seconds: WindowSeconds) CombatWindow {
        return .{ .ring = .init(window_seconds) };
    }

    pub const Hit = struct {
        /// 0 for a miss.
        amount: u32,
        timestamp: Ticks,
        is_incoming: bool,
        /// Only gates checkDamageAlert and checkPlayerAlert; the hit always counts toward DPS.
        counts_for_alert: bool = true,
        /// The player who dealt an incoming hit, copied; null for an NPC or a miss.
        player_attacker: ?[]const u8 = null,
    };

    pub fn addEntry(self: *CombatWindow, hit: Hit) void {
        if (!hit.is_incoming) {
            if (self.shooting_since.isZero()) self.shooting_since = hit.timestamp;
            self.last_shot = hit.timestamp;
        }
        // In the ring, a miss would start or prolong the streak the DPS is averaged over.
        if (hit.amount > 0) self.ring.push(.{ .timestamp = hit.timestamp, .amount = hit.amount, .is_incoming = hit.is_incoming });
        if (!hit.is_incoming or !hit.counts_for_alert) return;
        if (hit.timestamp.ms > self.last_incoming_hit.ms) self.last_incoming_hit = hit.timestamp;
        const attacker = hit.player_attacker orelse return;
        if (hit.timestamp.ms < self.last_player_hit.ms) return;
        self.last_player_hit = hit.timestamp;
        self.player_attacker = .print("{s}", .{attacker});
    }

    /// True whenever a counted hit has landed since the last check; the alert's Cooldown limits how often it repeats.
    pub fn checkDamageAlert(self: *CombatWindow) bool {
        if (self.last_incoming_hit.isZero()) return false;
        if (self.last_incoming_hit.ms <= self.last_damage_alert.ms) return false;
        self.last_damage_alert = self.last_incoming_hit;
        return true;
    }

    /// Like checkDamageAlert, but only for players' hits; returns who landed the newest.
    pub fn checkPlayerAlert(self: *CombatWindow) ?FixedText {
        if (self.last_player_hit.ms <= self.last_player_alert.ms) return null;
        self.last_player_alert = self.last_player_hit;
        return self.player_attacker;
    }

    /// True once when sustained fire has been followed by no shot for `stopped_window_ms`; only sustained fire re-arms it.
    pub fn checkStoppedAlert(self: *CombatWindow, now: Ticks, stopped_window_ms: u64) bool {
        if (self.shooting_since.isZero()) return false;
        if (now.elapsedSince(self.last_shot) < stopped_window_ms) return false;
        const was_sustained = self.last_shot.elapsedSince(self.shooting_since) >= SUSTAINED_FIRE_MS;
        self.forgetShots();
        return was_sustained;
    }

    /// Ends the run of shots without an alert, as after undocking or changing system.
    pub fn forgetShots(self: *CombatWindow) void {
        self.shooting_since = .{};
    }

    /// Per second, or null while the span is too short to trust (see WindowSum.rate); warm-up runs to now, since hits arrive irregularly.
    pub fn computeDps(self: *const CombatWindow, now: Ticks, surface: Surface) Dps {
        const ring = &self.ring;
        const span = ring.spans.get(surface);
        if (ring.isQuiet(now, span)) return .{ .incoming = 0.0, .outgoing = 0.0 };
        var incoming: WindowSum = .{};
        var outgoing: WindowSum = .{};
        var it = ring.recent(now, span);
        while (it.next()) |entry| {
            const sum = if (entry.is_incoming) &incoming else &outgoing;
            sum.add(@floatFromInt(entry.amount), entry.timestamp, span.streak_start);
        }
        return .{
            .incoming = incoming.rate(span, now, it.ringFullFrom(), .to_now),
            .outgoing = outgoing.rate(span, now, it.ringFullFrom(), .to_now),
        };
    }
};

pub const MiningEvent = struct {
    timestamp: Ticks,
    m3: f32,
    isk: f32,
};

/// Per second, or null while the span is too short to trust (see WindowSum.rate).
pub const MiningRates = struct { m3: ?f32, isk: ?f32 };

/// What follows a stop the game logs while the laser stays idle.
pub const LoggedStop = enum { raises_idle_alert, stays_quiet };

/// The lasers' full rate, averaged for one surface's trend.
const FullRateAverage = struct {
    /// Per second, over about the surface's window; null until there's a rate to average.
    m3: ?f32 = null,
    /// When it was last brought up to date.
    updated: Ticks = .{},
};

pub const MiningWindow = struct {
    ring: Ring(MiningEvent),
    lasers: lasers_mod.Lasers = .{},
    /// Since when some lasers have sat idle while another mines, or zero.
    idle_since: Ticks = .{},
    /// Set when the idle alert fires; cleared once every laser mines again.
    is_idle_alerted: bool = false,
    /// Why the game says a laser stopped, `stays_quiet` winning over `raises_idle_alert`; cleared once every laser mines again.
    logged_stop: ?LoggedStop = null,
    /// Set when a laser missed a cycle another kept to; cleared once every laser mines again, not when the rest stop too.
    is_miss_proven: bool = false,
    /// When the stopped alert fired, or zero; cleared by the next yield.
    last_stopped_alert: Ticks = .{},
    full_rate_averages: std.EnumArray(Surface, FullRateAverage) = .initFill(.{}),

    pub fn init(window_seconds: WindowSeconds) MiningWindow {
        return .{ .ring = .init(window_seconds) };
    }

    /// `laser_yield` is null for a yield no laser cycle of its own produced, such as a critical success's extra.
    pub fn addEntry(self: *MiningWindow, m3: f32, isk: f32, timestamp: Ticks, laser_yield: ?lasers_mod.Yield) void {
        self.ring.push(.{ .timestamp = timestamp, .m3 = m3, .isk = isk });
        self.last_stopped_alert = .{};
        if (laser_yield) |yield| self.lasers.addYield(timestamp.ms, yield);
    }

    /// A laser shut off by the game, e.g. for a full hold or a depleted asteroid.
    pub fn stopLaser(self: *MiningWindow, now: Ticks, stop: LoggedStop) void {
        self.lasers.stop(now.ms);
        if (self.logged_stop != .stays_quiet) self.logged_stop = stop;
    }

    /// Forgets the ship's lasers, as after undocking, maybe in another ship, or changing system.
    pub fn resetLasers(self: *MiningWindow) void {
        self.lasers = .{};
        self.idle_since = .{};
        self.forgetStops();
    }

    /// Goes by full cycles, so a critical success or a cut-short yield can't move it; null without a learned cycle or a recent yield, unless a laser stopped.
    pub fn trend(self: *MiningWindow, now: Ticks, surface: Surface) ?MiningTrend {
        const has_idle_laser = self.hasIdleLaser(now);
        const laser_counts = self.lasers.counts(now.ms);
        // Fewer cycling than fitted can also mean one is only late.
        const is_down = has_idle_laser or laser_counts.active_count == 0;
        const mining_count = if (is_down) laser_counts.active_count else laser_counts.fitted_count;
        const average = self.full_rate_averages.getPtr(surface);
        const elapsed_ms = now.elapsedSince(average.updated);
        average.updated = now;
        const span = self.ring.spans.get(surface);
        const full_rate = if (self.ring.isQuiet(now, span)) null else self.lasers.fullRate(mining_count);
        const rate = full_rate orelse {
            average.m3 = null;
            return if (has_idle_laser) .down else null;
        };
        const previous_m3 = average.m3 orelse rate;
        const elapsed_share = @as(f32, @floatFromInt(elapsed_ms)) / @as(f32, @floatFromInt(span.window_ms));
        const average_m3 = previous_m3 + (rate - previous_m3) * (1 - @exp(-elapsed_share));
        average.m3 = average_m3;
        if (is_down) return .down;
        return if (rate > average_m3 * (1 + STEADY_SHARE)) .up else .steady;
    }

    /// From when the game logs why a laser stopped, or another keeps to a cycle it missed, until every laser mines again.
    fn hasIdleLaser(self: *MiningWindow, now: Ticks) bool {
        self.updateIdle(now);
        return self.logged_stop != null or self.is_miss_proven;
    }

    /// Warm-up runs to the newest yield, since yields come in cycles.
    fn computeRate(self: *const MiningWindow, now: Ticks, surface: Surface) ?f32 {
        return self.ring.rate("m3", now, surface, .to_newest);
    }

    pub fn computeIskRate(self: *const MiningWindow, now: Ticks, surface: Surface) ?f32 {
        return self.ring.rate("isk", now, surface, .to_newest);
    }

    pub fn computeRates(self: *const MiningWindow, now: Ticks, surface: Surface) MiningRates {
        return .{ .m3 = self.computeRate(now, surface), .isk = self.computeIskRate(now, surface) };
    }

    /// True once when a laser has sat idle for `idle_ms`, unless the game logged a stop that keeps the alert quiet.
    pub fn checkIdleAlert(self: *MiningWindow, now: Ticks, idle_ms: u64) bool {
        self.updateIdle(now);
        if (self.is_idle_alerted or !self.hasSatIdle(now, idle_ms)) return false;
        self.is_idle_alerted = true;
        return true;
    }

    fn hasSatIdle(self: *const MiningWindow, now: Ticks, idle_ms: u64) bool {
        const stop = self.logged_stop orelse return self.isProvenIdle(now, idle_ms) or self.lasers.areAllIdle(now.ms, idle_ms);
        return switch (stop) {
            .stays_quiet => false,
            // The game logged the stop, so no other laser is needed as proof, only time for a restarted one to yield.
            .raises_idle_alert => now.ms -| self.lasers.settledMs() >= idle_ms,
        };
    }

    fn isProvenIdle(self: *const MiningWindow, now: Ticks, idle_ms: u64) bool {
        return !self.idle_since.isZero() and self.lasers.isProvenIdle(self.idle_since.ms, now.ms, idle_ms);
    }

    fn updateIdle(self: *MiningWindow, now: Ticks) void {
        const laser_counts = self.lasers.counts(now.ms);
        if (laser_counts.active_count > 0 and laser_counts.active_count < laser_counts.fitted_count) {
            if (self.idle_since.isZero()) self.idle_since = now;
            if (self.isProvenIdle(now, 0)) self.is_miss_proven = true;
            return;
        }
        self.idle_since = .{};
        // A count of zero, or one not yet settled since the stop, doesn't show that the stopped laser is back.
        if (laser_counts.active_count < laser_counts.fitted_count or now.ms < self.lasers.settledMs()) return;
        self.forgetStops();
    }

    fn forgetStops(self: *MiningWindow) void {
        self.is_idle_alerted = false;
        self.logged_stop = null;
        self.is_miss_proven = false;
    }

    /// True once when nothing has been mined for `stopped_window_ms`, or for a whole cycle if that's longer; the next yield re-arms it.
    pub fn checkStoppedAlert(self: *MiningWindow, now: Ticks, stopped_window_ms: u64) bool {
        if (self.ring.last_hit.isZero()) return false;
        if (now.elapsedSince(self.ring.last_hit) < @max(stopped_window_ms, self.lasers.overdueAfterMs())) return false;
        if (!self.last_stopped_alert.isZero()) return false;
        self.last_stopped_alert = now;
        return true;
    }
};

pub const BountyEvent = struct {
    timestamp: Ticks,
    isk: f32,
};

/// MiningWindow's ISK half, as payouts already arrive in ISK.
pub const BountyWindow = struct {
    ring: Ring(BountyEvent),

    pub fn init(window_seconds: WindowSeconds) BountyWindow {
        return .{ .ring = .init(window_seconds) };
    }

    pub fn addEntry(self: *BountyWindow, isk: f32, timestamp: Ticks) void {
        self.ring.push(.{ .timestamp = timestamp, .isk = isk });
    }

    /// ISK per second; see MiningWindow.computeRate.
    pub fn computeIskRate(self: *const BountyWindow, now: Ticks, surface: Surface) ?f32 {
        return self.ring.rate("isk", now, surface, .to_newest);
    }
};

pub const CombatTracker = Tracker(CombatWindow);
pub const MiningTracker = Tracker(MiningWindow);
pub const BountyTracker = Tracker(BountyWindow);

/// One locked Window per character, read by the main thread and fed by the chatlog worker.
/// `Window`: `init(window_seconds: WindowSeconds)`, `addEntry` and a `ring` field.
fn Tracker(comptime Window: type) type {
    return struct {
        /// Thread-safe, as both threads allocate from it.
        allocator: std.mem.Allocator,
        /// Set by init and never changed, so both threads read it unlocked.
        io: std.Io,
        mutex: std.Io.Mutex = .init,
        /// Guarded by mutex.
        windows: std.StringHashMapUnmanaged(Window),
        /// Changed only while the worker is stopped.
        window_seconds: WindowSeconds,

        const Self = @This();

        pub fn init(allocator: std.mem.Allocator, io: std.Io, window_seconds: WindowSeconds) Self {
            return .{
                .allocator = allocator,
                .io = io,
                .windows = .empty,
                .window_seconds = window_seconds,
            };
        }

        /// Must only be called after the worker thread has stopped.
        pub fn deinit(self: *Self) void {
            var it = self.windows.keyIterator();
            while (it.next()) |key| self.allocator.free(key.*);
            self.windows.deinit(self.allocator);
        }

        /// Worker thread stopped only; existing history is kept and rated over the new lengths.
        pub fn setWindowSeconds(self: *Self, window_seconds: WindowSeconds) void {
            self.window_seconds = window_seconds;
            var it = self.windows.valueIterator();
            while (it.next()) |window| {
                for (&window.ring.spans.values, window_seconds.values) |*span, seconds| span.window_ms = @as(u64, seconds) * std.time.ms_per_s;
            }
        }

        pub fn removeCharacter(self: *Self, character_name: []const u8) void {
            self.mutex.lock(self.io) catch |err| {
                slog.warn("Failed to lock tracker mutex removing '{s}': {}", .{ character_name, err });
                return;
            };
            defer self.mutex.unlock(self.io);
            if (self.windows.fetchRemove(character_name)) |entry| self.allocator.free(entry.key);
        }

        /// `args` are Window.addEntry's, after the window itself; the character's window is created on its first event.
        pub fn addEntry(self: *Self, character_name: []const u8, args: anytype) !void {
            try self.mutex.lock(self.io);
            defer self.mutex.unlock(self.io);
            const window = try self.findOrCreate(character_name);
            @call(.auto, Window.addEntry, .{window} ++ args);
        }

        /// Runs `method` (a Window method) with `args` on the character's window under the lock; `fallback` when it has no window yet or the lock fails.
        pub fn query(
            self: *Self,
            character_name: []const u8,
            comptime method: anytype,
            args: anytype,
            fallback: @typeInfo(@TypeOf(method)).@"fn".return_type.?,
        ) @typeInfo(@TypeOf(method)).@"fn".return_type.? {
            self.mutex.lock(self.io) catch |err| {
                slog.warn("Failed to lock tracker mutex for '{s}': {}", .{ character_name, err });
                return fallback;
            };
            defer self.mutex.unlock(self.io);
            const window = self.windows.getPtr(character_name) orelse return fallback;
            return @call(.auto, method, .{window} ++ args);
        }

        /// Caller holds mutex.
        fn findOrCreate(self: *Self, character_name: []const u8) !*Window {
            const slot = try self.windows.getOrPut(self.allocator, character_name);
            if (slot.found_existing) return slot.value_ptr;
            // A new entry's key borrows character_name until it's swapped for an owned copy.
            slot.key_ptr.* = self.allocator.dupe(u8, character_name) catch |err| {
                self.windows.removeByPtr(slot.key_ptr);
                return err;
            };
            slot.value_ptr.* = .init(self.window_seconds);
            return slot.value_ptr;
        }
    };
}

/// Fixed-size so recording never allocates; `Event` needs a `timestamp: Ticks` field.
fn Ring(comptime Event: type) type {
    return struct {
        entries: [RING_CAPACITY]Event = undefined,
        /// Next write slot.
        head: usize = 0,
        entry_count: usize = 0,
        last_hit: Ticks = .{},
        spans: std.EnumArray(Surface, Span),

        const Self = @This();

        fn init(window_seconds: WindowSeconds) Self {
            var spans: std.EnumArray(Surface, Span) = .initUndefined();
            for (&spans.values, window_seconds.values) |*span, seconds| span.* = .{ .window_ms = @as(u64, seconds) * std.time.ms_per_s };
            return .{ .spans = spans };
        }

        /// Overwrites the oldest event once full.
        fn push(self: *Self, event: Event) void {
            self.entries[self.head] = event;
            self.head = (self.head + 1) % RING_CAPACITY;
            if (self.entry_count < RING_CAPACITY) self.entry_count += 1;
            for (&self.spans.values) |*span| {
                if (self.isQuiet(event.timestamp, span.*)) span.streak_start = event.timestamp;
            }
            if (event.timestamp.ms > self.last_hit.ms) self.last_hit = event.timestamp;
        }

        fn isQuiet(self: *const Self, now: Ticks, span: Span) bool {
            return self.last_hit.isZero() or now.elapsedSince(self.last_hit) >= span.window_ms;
        }

        /// The events in the window before `now`, newest first.
        fn recent(self: *const Self, now: Ticks, span: Span) Recent {
            return .{ .ring = self, .cutoff = .{ .ms = now.ms -| span.window_ms }, .oldest = now };
        }

        const Recent = struct {
            ring: *const Self,
            cutoff: Ticks,
            index: usize = 0,
            oldest: Ticks,

            fn next(self: *Recent) ?*const Event {
                if (self.index == self.ring.entry_count) return null;
                const entry = &self.ring.entries[(self.ring.head + RING_CAPACITY - 1 - self.index) % RING_CAPACITY];
                // The ring is in time order, so every older entry has expired too.
                if (entry.timestamp.ms < self.cutoff.ms) return null;
                self.index += 1;
                self.oldest = entry.timestamp;
                return entry;
            }

            /// Once iterated: the oldest event kept, if the ring filled up inside the window; see WindowSum.rate.
            fn ringFullFrom(self: *const Recent) ?Ticks {
                return if (self.index == RING_CAPACITY) self.oldest else null;
            }
        };

        /// `field` per second over the surface's window ending at `now`; see WindowSum.rate.
        fn rate(self: *const Self, comptime field: []const u8, now: Ticks, surface: Surface, warm_up: WindowSum.WarmUp) ?f32 {
            const span = self.spans.get(surface);
            if (self.isQuiet(now, span)) return 0.0;
            var sum: WindowSum = .{};
            var it = self.recent(now, span);
            while (it.next()) |entry| sum.add(@field(entry, field), entry.timestamp, span.streak_start);
            return sum.rate(span, now, it.ringFullFrom(), warm_up);
        }
    };
}

const testing = std.testing;

const MINING_CYCLE_MS: u64 = 12_000;
const EIGHT_CYCLES_MS = 8 * MINING_CYCLE_MS;
const IDLE_MS: u64 = 30_000;
const STOPPED_MS: u64 = 45_000;

fn ticksAt(ms: u64) Ticks {
    return .{ .ms = ms };
}

/// A shot every five seconds from `start_ms` to `end_ms`, each dealing `amount`.
fn shootFor(window: *CombatWindow, start_ms: u64, end_ms: u64, amount: u32) void {
    var now_ms = start_ms;
    while (now_ms <= end_ms) : (now_ms += 5_000) window.addEntry(.{ .amount = amount, .timestamp = ticksAt(now_ms), .is_incoming = false });
}

/// Eight cycles from `start_ms`, `laser_count` lasers yielding in step, the idle alert checked each second; returns how often it fired.
fn mineSecondBySecond(window: *MiningWindow, start_ms: u64, laser_count: u64) usize {
    var alert_count: usize = 0;
    var now_ms = start_ms;
    while (now_ms < start_ms + EIGHT_CYCLES_MS) : (now_ms += 1_000) {
        if ((now_ms - start_ms) % MINING_CYCLE_MS == 0) {
            for (0..laser_count) |index| window.addEntry(100, 0, ticksAt(now_ms + index * 200), .{ .m3 = 100, .ore_hash = 1 });
        }
        if (window.checkIdleAlert(ticksAt(now_ms + 500), IDLE_MS)) alert_count += 1;
    }
    return alert_count;
}

/// Eight cycles from `start_ms`, `laser_count` lasers yielding in step; returns how many seconds each trend showed.
fn readTrends(window: *MiningWindow, start_ms: u64, cycle_ms: u64, laser_count: u64) std.EnumArray(MiningTrend, usize) {
    var trends: std.EnumArray(MiningTrend, usize) = .initFill(0);
    var now_ms = start_ms;
    while (now_ms < start_ms + 8 * cycle_ms) : (now_ms += std.time.ms_per_s) {
        if ((now_ms - start_ms) % cycle_ms == 0) {
            for (0..laser_count) |index| window.addEntry(100, 0, ticksAt(now_ms + index * 200), .{ .m3 = 100, .ore_hash = 1 });
        }
        if (window.trend(ticksAt(now_ms + 500), .thumbnails)) |trend| trends.getPtr(trend).* += 1;
    }
    return trends;
}

test "CombatWindow withholds a rate until hits span three seconds, only for a direction with hits" {
    var window: CombatWindow = .init(.initFill(10));
    window.addEntry(.{ .amount = 100, .timestamp = ticksAt(1_000), .is_incoming = true });
    window.addEntry(.{ .amount = 100, .timestamp = ticksAt(2_000), .is_incoming = true });
    const dps = window.computeDps(ticksAt(2_000), .thumbnails);
    try testing.expect(dps.incoming == null);
    try testing.expectEqual(0.0, dps.outgoing.?);
}

test "CombatWindow warms up on the hits after the first moment, over the time since" {
    var window: CombatWindow = .init(.initFill(10));
    window.addEntry(.{ .amount = 100, .timestamp = ticksAt(1_000), .is_incoming = true });
    window.addEntry(.{ .amount = 50, .timestamp = ticksAt(3_000), .is_incoming = false });
    window.addEntry(.{ .amount = 100, .timestamp = ticksAt(5_000), .is_incoming = true });
    const dps = window.computeDps(ticksAt(5_000), .thumbnails);
    try testing.expectEqual(25.0, dps.incoming.?);
    try testing.expectEqual(12.5, dps.outgoing.?);
}

test "CombatWindow shows a lone first-second volley over the window after 3 seconds" {
    var window: CombatWindow = .init(.initFill(10));
    window.addEntry(.{ .amount = 100, .timestamp = ticksAt(1_000), .is_incoming = true });
    try testing.expect(window.computeDps(ticksAt(2_000), .thumbnails).incoming == null);
    try testing.expectEqual(10.0, window.computeDps(ticksAt(4_500), .thumbnails).incoming.?);
}

test "CombatWindow withholds a rate rather than misreading a hit logged after now" {
    var window: CombatWindow = .init(.initFill(10));
    window.addEntry(.{ .amount = 100, .timestamp = ticksAt(5_000), .is_incoming = true });
    try testing.expect(window.computeDps(ticksAt(4_000), .thumbnails).incoming == null);
}

test "MiningWindow waits for a second cycle after a lone first one" {
    var window: MiningWindow = .init(.initFill(60));
    window.addEntry(30, 3_000, ticksAt(1_000), null);
    try testing.expect(window.computeRate(ticksAt(10_000), .thumbnails) == null);
}

test "CombatWindow rates a streak a window old as its total over the window" {
    var window: CombatWindow = .init(.initFill(10));
    var timestamp_ms: u64 = 1_000;
    while (timestamp_ms <= 20_000) : (timestamp_ms += 1_000) window.addEntry(.{ .amount = 100, .timestamp = ticksAt(timestamp_ms), .is_incoming = true });
    try testing.expectEqual(100.0, window.computeDps(ticksAt(20_500), .thumbnails).incoming.?);
}

test "CombatWindow reports zero once the last hit leaves the window" {
    var window: CombatWindow = .init(.initFill(10));
    window.addEntry(.{ .amount = 100, .timestamp = ticksAt(1_000), .is_incoming = true });
    window.addEntry(.{ .amount = 100, .timestamp = ticksAt(5_000), .is_incoming = true });
    const dps = window.computeDps(ticksAt(15_000), .thumbnails);
    try testing.expectEqual(0.0, dps.incoming.?);
    try testing.expectEqual(0.0, dps.outgoing.?);
}

test "CombatWindow keeps only the newest hits once the ring wraps" {
    var window: CombatWindow = .init(.initFill(10));
    for (0..RING_CAPACITY + 88) |i| {
        window.addEntry(.{ .amount = 1, .timestamp = ticksAt(1_000 + @as(u64, i) * 10), .is_incoming = true });
    }
    try testing.expectEqual(RING_CAPACITY, window.ring.entry_count);
    const newest_ms = 1_000 + @as(u64, RING_CAPACITY + 87) * 10;
    const oldest_ms = 1_000 + @as(u64, 88) * 10;
    const span_seconds = @as(f32, @floatFromInt(newest_ms - oldest_ms)) / std.time.ms_per_s;
    try testing.expectApproxEqAbs(@as(f32, RING_CAPACITY) / span_seconds, window.computeDps(ticksAt(newest_ms), .thumbnails).incoming.?, 0.01);
}

test "CombatWindow alerts once per burst of incoming damage" {
    var window: CombatWindow = .init(.initFill(10));
    try testing.expect(!window.checkDamageAlert());

    window.addEntry(.{ .amount = 100, .timestamp = ticksAt(1_000), .is_incoming = true });
    try testing.expect(window.checkDamageAlert());
    try testing.expect(!window.checkDamageAlert());

    window.addEntry(.{ .amount = 100, .timestamp = ticksAt(2_000), .is_incoming = true, .counts_for_alert = false });
    try testing.expect(!window.checkDamageAlert());

    window.addEntry(.{ .amount = 100, .timestamp = ticksAt(3_000), .is_incoming = true });
    try testing.expect(window.checkDamageAlert());
}

test "CombatWindow player alert names the newest player to hit, while an NPC's or excluded hit raises none" {
    var window: CombatWindow = .init(.initFill(10));
    window.addEntry(.{ .amount = 100, .timestamp = ticksAt(1_000), .is_incoming = true });
    window.addEntry(.{ .amount = 100, .timestamp = ticksAt(2_000), .is_incoming = true, .counts_for_alert = false, .player_attacker = "Some Pilot" });
    try testing.expectEqual(null, window.checkPlayerAlert());

    window.addEntry(.{ .amount = 100, .timestamp = ticksAt(3_000), .is_incoming = true, .player_attacker = "Some Pilot" });
    window.addEntry(.{ .amount = 100, .timestamp = ticksAt(3_000), .is_incoming = true, .player_attacker = "Other Pilot" });
    const attacker = window.checkPlayerAlert() orelse return error.TestExpectedAlert;
    try testing.expectEqualStrings("Other Pilot", attacker.slice());
    try testing.expectEqual(null, window.checkPlayerAlert());
    try testing.expect(window.checkDamageAlert());
}

test "CombatWindow stopped alert fires once after sustained fire, and again after more" {
    var window: CombatWindow = .init(.initFill(10));
    shootFor(&window, 1_000, 16_000, 100);
    try testing.expect(!window.checkStoppedAlert(ticksAt(60_999), STOPPED_MS));
    try testing.expect(window.checkStoppedAlert(ticksAt(61_000), STOPPED_MS));
    try testing.expect(!window.checkStoppedAlert(ticksAt(62_000), STOPPED_MS));

    shootFor(&window, 100_000, 115_000, 100);
    try testing.expect(window.checkStoppedAlert(ticksAt(160_000), STOPPED_MS));
}

test "CombatWindow stopped alert ignores fire that never lasted, however many stray shots there are" {
    var window: CombatWindow = .init(.initFill(10));
    shootFor(&window, 1_000, 11_000, 100);
    try testing.expect(!window.checkStoppedAlert(ticksAt(56_000), STOPPED_MS));
    shootFor(&window, 60_000, 60_000, 100);
    try testing.expect(!window.checkStoppedAlert(ticksAt(105_000), STOPPED_MS));
}

test "CombatWindow counts a miss as a shot, without it touching the DPS" {
    var window: CombatWindow = .init(.initFill(10));
    shootFor(&window, 1_000, 16_000, 100);
    shootFor(&window, 21_000, 56_000, 0);
    try testing.expectEqual(4, window.ring.entry_count);
    try testing.expectEqual(16_000, window.ring.last_hit.ms);
    try testing.expect(!window.checkStoppedAlert(ticksAt(61_000), STOPPED_MS));
    try testing.expect(window.checkStoppedAlert(ticksAt(101_000), STOPPED_MS));
}

test "CombatWindow keeps showing a lone volley's DPS while only misses follow" {
    var window: CombatWindow = .init(.initFill(10));
    window.addEntry(.{ .amount = 100, .timestamp = ticksAt(1_000), .is_incoming = true });
    for ([_]u64{ 3_000, 5_000, 7_000 }) |miss_ms| window.addEntry(.{ .amount = 0, .timestamp = ticksAt(miss_ms), .is_incoming = true });
    try testing.expectEqual(10.0, window.computeDps(ticksAt(8_000), .thumbnails).incoming.?);
    try testing.expectEqual(0.0, window.computeDps(ticksAt(11_000), .thumbnails).incoming.?);
}

test "CombatWindow rates your damage from your first hit when enemies only missed before it" {
    var window: CombatWindow = .init(.initFill(10));
    for ([_]u64{ 1_000, 3_000, 5_000 }) |miss_ms| window.addEntry(.{ .amount = 0, .timestamp = ticksAt(miss_ms), .is_incoming = true });
    for ([_]u64{ 6_000, 8_000, 10_000 }) |hit_ms| window.addEntry(.{ .amount = 100, .timestamp = ticksAt(hit_ms), .is_incoming = false });
    try testing.expectEqual(50.0, window.computeDps(ticksAt(10_000), .thumbnails).outgoing.?);
}

test "CombatWindow damage alert fires for a miss" {
    var window: CombatWindow = .init(.initFill(10));
    window.addEntry(.{ .amount = 0, .timestamp = ticksAt(1_000), .is_incoming = true });
    try testing.expect(window.checkDamageAlert());
}

test "CombatWindow stopped alert neither starts nor waits on incoming damage" {
    var window: CombatWindow = .init(.initFill(10));
    for (0..30) |second| window.addEntry(.{ .amount = 100, .timestamp = ticksAt(1_000 + @as(u64, second) * 1_000), .is_incoming = true });
    try testing.expect(!window.checkStoppedAlert(ticksAt(90_000), STOPPED_MS));

    shootFor(&window, 100_000, 115_000, 100);
    window.addEntry(.{ .amount = 100, .timestamp = ticksAt(159_000), .is_incoming = true });
    try testing.expect(window.checkStoppedAlert(ticksAt(160_000), STOPPED_MS));
}

test "CombatWindow stopped alert never fires for a character that hasn't shot, or once its shots are forgotten" {
    var window: CombatWindow = .init(.initFill(10));
    try testing.expect(!window.checkStoppedAlert(ticksAt(1_000_000), STOPPED_MS));
    shootFor(&window, 1_000_000, 1_015_000, 100);
    window.forgetShots();
    try testing.expect(!window.checkStoppedAlert(ticksAt(1_060_000), STOPPED_MS));
}

test "MiningWindow warms up on the yields after the first, to the newest" {
    var window: MiningWindow = .init(.initFill(60));
    window.addEntry(30, 3_000, ticksAt(1_000), null);
    window.addEntry(30, 3_000, ticksAt(4_000), null);
    try testing.expectEqual(10.0, window.computeRate(ticksAt(4_000), .thumbnails).?);
    try testing.expectEqual(1_000.0, window.computeIskRate(ticksAt(4_000), .thumbnails).?);
    try testing.expectEqual(10.0, window.computeRate(ticksAt(9_000), .thumbnails).?);
}

test "MiningWindow counts two lasers yielding together as one cycle" {
    var window: MiningWindow = .init(.initFill(60));
    var timestamp_ms: u64 = 1_000;
    while (timestamp_ms <= 37_000) : (timestamp_ms += 12_000) {
        window.addEntry(110, 0, ticksAt(timestamp_ms), null);
        window.addEntry(110, 0, ticksAt(timestamp_ms), null);
    }
    try testing.expectApproxEqAbs(@as(f32, 220.0 / 12.0), window.computeRate(ticksAt(40_000), .thumbnails).?, 0.001);
}

test "MiningWindow rates a streak a window old as its total over the window" {
    var window: MiningWindow = .init(.initFill(60));
    var timestamp_ms: u64 = 1_000;
    while (timestamp_ms <= 121_000) : (timestamp_ms += 12_000) window.addEntry(110, 0, ticksAt(timestamp_ms), null);
    try testing.expectApproxEqAbs(@as(f32, 550.0 / 60.0), window.computeRate(ticksAt(121_500), .thumbnails).?, 0.001);
}

test "MiningWindow starts a new streak after a whole window of quiet" {
    var window: MiningWindow = .init(.initFill(60));
    window.addEntry(110, 0, ticksAt(1_000), null);
    window.addEntry(110, 0, ticksAt(13_000), null);
    window.addEntry(110, 0, ticksAt(100_000), null);
    try testing.expect(window.computeRate(ticksAt(100_000), .thumbnails) == null);
}

test "BountyWindow reports zero before the first payout" {
    const window: BountyWindow = .init(.initFill(60));
    try testing.expectEqual(0.0, window.computeIskRate(ticksAt(1_000), .thumbnails).?);
}

test "MiningWindow idle alert fires once when one of two lasers stops, and again after it's back" {
    var window: MiningWindow = .init(.initFill(60));
    try testing.expectEqual(0, mineSecondBySecond(&window, 1_000, 2));
    try testing.expectEqual(1, mineSecondBySecond(&window, 1_000 + EIGHT_CYCLES_MS, 1));
    try testing.expectEqual(0, mineSecondBySecond(&window, 1_000 + 2 * EIGHT_CYCLES_MS, 2));
    try testing.expectEqual(1, mineSecondBySecond(&window, 1_000 + 3 * EIGHT_CYCLES_MS, 1));
}

test "MiningWindow idle alert fires once when every laser stops without a reason, and again after they're back" {
    var window: MiningWindow = .init(.initFill(60));
    for (0..2) |round| {
        const start_ms = 1_000 + round * 2 * EIGHT_CYCLES_MS;
        try testing.expectEqual(0, mineSecondBySecond(&window, start_ms, 2));
        try testing.expectEqual(1, mineSecondBySecond(&window, start_ms + EIGHT_CYCLES_MS, 0));
    }
}

test "MiningWindow marks a laser stopped by a full hold as idle at once, without the idle alert" {
    var window: MiningWindow = .init(.initFill(60));
    try testing.expectEqual(0, mineSecondBySecond(&window, 1_000, 2));
    const burst_ms = 1_000 + EIGHT_CYCLES_MS;
    for (0..2) |index| window.addEntry(100, 0, ticksAt(burst_ms + index * 200), .{ .m3 = 100, .ore_hash = 1 });
    window.stopLaser(ticksAt(burst_ms + 1_000), .stays_quiet);
    try testing.expect(window.hasIdleLaser(ticksAt(burst_ms + 1_500)));
    try testing.expectEqual(0, mineSecondBySecond(&window, burst_ms + MINING_CYCLE_MS, 1));
    try testing.expect(window.hasIdleLaser(ticksAt(burst_ms + EIGHT_CYCLES_MS)));
    try testing.expectEqual(0, mineSecondBySecond(&window, burst_ms + MINING_CYCLE_MS + EIGHT_CYCLES_MS, 2));
    try testing.expect(!window.hasIdleLaser(ticksAt(burst_ms + 2 * EIGHT_CYCLES_MS)));
}

test "MiningWindow marks a laser that stops without a reason once the other yields without it" {
    var window: MiningWindow = .init(.initFill(60));
    try testing.expectEqual(0, mineSecondBySecond(&window, 1_000, 2));
    const missed_ms = 1_000 + EIGHT_CYCLES_MS;
    window.addEntry(100, 0, ticksAt(missed_ms), .{ .m3 = 100, .ore_hash = 1 });
    try testing.expect(!window.hasIdleLaser(ticksAt(missed_ms + 5_000)));
    window.addEntry(100, 0, ticksAt(missed_ms + MINING_CYCLE_MS), .{ .m3 = 100, .ore_hash = 1 });
    try testing.expect(window.hasIdleLaser(ticksAt(missed_ms + MINING_CYCLE_MS + 1_000)));
}

test "MiningWindow keeps a laser that missed its cycle marked once the other stops too, until both mine again" {
    var window: MiningWindow = .init(.initFill(60));
    try testing.expectEqual(0, mineSecondBySecond(&window, 1_000, 2));
    const missed_ms = 1_000 + EIGHT_CYCLES_MS;
    _ = mineSecondBySecond(&window, missed_ms, 1);
    const all_stopped_ms = missed_ms + EIGHT_CYCLES_MS;
    try testing.expect(window.hasIdleLaser(ticksAt(all_stopped_ms + 60_000)));
    _ = mineSecondBySecond(&window, all_stopped_ms + 61_000, 2);
    try testing.expect(!window.hasIdleLaser(ticksAt(all_stopped_ms + 61_000 + EIGHT_CYCLES_MS)));
}

test "MiningWindow forgets an idle laser after five minutes without mining" {
    var window: MiningWindow = .init(.initFill(60));
    _ = mineSecondBySecond(&window, 1_000, 2);
    const missed_ms = 1_000 + EIGHT_CYCLES_MS;
    _ = mineSecondBySecond(&window, missed_ms, 1);
    try testing.expect(window.hasIdleLaser(ticksAt(missed_ms + EIGHT_CYCLES_MS)));
    try testing.expect(!window.hasIdleLaser(ticksAt(missed_ms + EIGHT_CYCLES_MS + 5 * std.time.ms_per_min)));
}

test "MiningWindow stopped alert waits for a yield to be overdue on a cycle longer than its window" {
    var window: MiningWindow = .init(.initFill(60));
    const cycle_ms = 68_000;
    var now_ms: u64 = 1_000;
    for (0..4) |_| {
        for (0..2) |index| window.addEntry(1_000, 0, ticksAt(now_ms + index * 200), .{ .m3 = 1_000, .ore_hash = 1 });
        now_ms += cycle_ms;
    }
    try testing.expect(!window.checkStoppedAlert(ticksAt(now_ms), STOPPED_MS));
    try testing.expect(window.checkStoppedAlert(ticksAt(now_ms + 20_000), STOPPED_MS));
}

test "MiningWindow idle alert fires for an unexplained stop once every laser has mined again" {
    var window: MiningWindow = .init(.initFill(60));
    try testing.expectEqual(0, mineSecondBySecond(&window, 1_000, 2));
    const burst_ms = 1_000 + EIGHT_CYCLES_MS;
    for (0..2) |index| window.addEntry(100, 0, ticksAt(burst_ms + index * 200), .{ .m3 = 100, .ore_hash = 1 });
    window.stopLaser(ticksAt(burst_ms + 1_000), .stays_quiet);
    try testing.expectEqual(0, mineSecondBySecond(&window, burst_ms + MINING_CYCLE_MS, 1));
    try testing.expectEqual(0, mineSecondBySecond(&window, burst_ms + MINING_CYCLE_MS + EIGHT_CYCLES_MS, 2));
    try testing.expectEqual(1, mineSecondBySecond(&window, burst_ms + MINING_CYCLE_MS + 2 * EIGHT_CYCLES_MS, 1));
}

test "MiningWindow idle alert stays quiet when the game stops both lasers and one starts again" {
    var window: MiningWindow = .init(.initFill(60));
    try testing.expectEqual(0, mineSecondBySecond(&window, 1_000, 2));
    const burst_ms = 1_000 + EIGHT_CYCLES_MS;
    for (0..2) |index| window.addEntry(100, 0, ticksAt(burst_ms + index * 200), .{ .m3 = 100, .ore_hash = 1 });
    window.stopLaser(ticksAt(burst_ms + 1_000), .stays_quiet);
    window.stopLaser(ticksAt(burst_ms + 5_000), .stays_quiet);
    try testing.expect(!window.checkIdleAlert(ticksAt(burst_ms + 6_000), IDLE_MS));
    try testing.expectEqual(0, mineSecondBySecond(&window, burst_ms + 2 * MINING_CYCLE_MS, 1));
}

test "MiningWindow.trend is unknown at first, then steady through critical successes" {
    var window: MiningWindow = .init(.initFill(60));
    window.addEntry(100, 0, ticksAt(1_000), .{ .m3 = 100, .ore_hash = 1 });
    try testing.expectEqual(null, window.trend(ticksAt(2_000), .thumbnails));
    _ = readTrends(&window, 1_000 + MINING_CYCLE_MS, MINING_CYCLE_MS, 2);
    const start_ms = 1_000 + EIGHT_CYCLES_MS + MINING_CYCLE_MS;
    window.addEntry(300, 0, ticksAt(start_ms), null);
    try testing.expectEqual(EIGHT_CYCLES_MS / std.time.ms_per_s, readTrends(&window, start_ms, MINING_CYCLE_MS, 2).get(.steady));
}

test "MiningWindow.trend is down while a laser is idle, up as it mines again, then steady" {
    var window: MiningWindow = .init(.initFill(60));
    _ = readTrends(&window, 1_000, MINING_CYCLE_MS, 2);
    _ = readTrends(&window, 1_000 + EIGHT_CYCLES_MS, MINING_CYCLE_MS, 1);
    try testing.expectEqual(.down, window.trend(ticksAt(1_000 + 2 * EIGHT_CYCLES_MS), .thumbnails));
    const trends = readTrends(&window, 1_000 + 2 * EIGHT_CYCLES_MS, MINING_CYCLE_MS, 2);
    try testing.expect(trends.get(.up) > 10);
    try testing.expectEqual(.steady, window.trend(ticksAt(1_000 + 3 * EIGHT_CYCLES_MS), .thumbnails));
}

test "MiningWindow.trend is up for a while once a boost shortens the cycle" {
    var window: MiningWindow = .init(.initFill(60));
    _ = readTrends(&window, 1_000, 30_000, 2);
    const boosted_ms = 1_000 + 8 * 30_000;
    try testing.expect(readTrends(&window, boosted_ms, MINING_CYCLE_MS, 2).get(.up) > 10);
    _ = readTrends(&window, boosted_ms + EIGHT_CYCLES_MS, MINING_CYCLE_MS, 2);
    try testing.expectEqual(.steady, window.trend(ticksAt(boosted_ms + 2 * EIGHT_CYCLES_MS), .thumbnails));
}

test "MiningWindow.trend is down once every laser is overdue, and gone once the rate is" {
    var window: MiningWindow = .init(.initFill(60));
    _ = readTrends(&window, 1_000, MINING_CYCLE_MS, 2);
    const last_yield_ms = 1_000 + EIGHT_CYCLES_MS - MINING_CYCLE_MS + 200;
    try testing.expectEqual(.steady, window.trend(ticksAt(last_yield_ms + MINING_CYCLE_MS), .thumbnails));
    try testing.expectEqual(.down, window.trend(ticksAt(last_yield_ms + MINING_CYCLE_MS + 5_000), .thumbnails));
    try testing.expectEqual(null, window.trend(ticksAt(last_yield_ms + 60_000), .thumbnails));
}

test "MiningWindow idle alert fires once after the rock runs out under every laser, unless one stopped for another reason" {
    for ([_]struct { LoggedStop, usize }{ .{ .raises_idle_alert, 1 }, .{ .stays_quiet, 0 } }) |case| {
        const second_stop, const expected_count = case;
        var window: MiningWindow = .init(.initFill(60));
        try testing.expectEqual(0, mineSecondBySecond(&window, 1_000, 2));
        const burst_ms = 1_000 + EIGHT_CYCLES_MS;
        for (0..2) |index| window.addEntry(100, 0, ticksAt(burst_ms + index * 200), .{ .m3 = 100, .ore_hash = 1 });
        window.stopLaser(ticksAt(burst_ms + 1_000), .raises_idle_alert);
        window.stopLaser(ticksAt(burst_ms + 1_000), second_stop);
        try testing.expect(!window.checkIdleAlert(ticksAt(burst_ms + IDLE_MS), IDLE_MS));
        try testing.expectEqual(expected_count, mineSecondBySecond(&window, burst_ms + 2_000, 0));
    }
}

test "MiningWindow idle alert stays quiet when every laser mines again soon after its rock runs out" {
    var window: MiningWindow = .init(.initFill(60));
    try testing.expectEqual(0, mineSecondBySecond(&window, 1_000, 2));
    const burst_ms = 1_000 + EIGHT_CYCLES_MS;
    for (0..2) |index| {
        window.addEntry(100, 0, ticksAt(burst_ms + index * 200), .{ .m3 = 100, .ore_hash = 1 });
        window.stopLaser(ticksAt(burst_ms + 1_000), .raises_idle_alert);
    }
    try testing.expectEqual(0, mineSecondBySecond(&window, burst_ms + 2 * MINING_CYCLE_MS, 2));
}

test "MiningWindow idle alert stays quiet while a laser moved to a new rock mines its first cycle" {
    var window: MiningWindow = .init(.initFill(60));
    const cycle_seconds = 45;
    const offset_seconds = 18;
    const rock_gone_seconds = 8 * cycle_seconds + 40;
    const moved_seconds = rock_gone_seconds + 20;
    for (1..14 * cycle_seconds) |second| {
        const now = ticksAt(second * 1_000);
        const has_first_yielded = second % cycle_seconds == 0;
        const has_second_yielded = if (second < rock_gone_seconds)
            second > offset_seconds and (second - offset_seconds) % cycle_seconds == 0
        else
            second > moved_seconds and (second - moved_seconds) % cycle_seconds == 0;
        if (has_first_yielded) window.addEntry(100, 0, now, .{ .m3 = 100, .ore_hash = 1 });
        if (has_second_yielded) window.addEntry(100, 0, now, .{ .m3 = 100, .ore_hash = 1 });
        if (second == rock_gone_seconds) {
            window.addEntry(49, 0, now, .{ .m3 = 49, .ore_hash = 1 });
            window.stopLaser(now, .raises_idle_alert);
        }
        try testing.expect(!window.checkIdleAlert(now, IDLE_MS));
    }
}

test "MiningWindow forgets its fitted lasers on resetLasers" {
    var window: MiningWindow = .init(.initFill(60));
    try testing.expectEqual(0, mineSecondBySecond(&window, 1_000, 2));
    window.resetLasers();
    try testing.expectEqual(0, mineSecondBySecond(&window, 1_000 + EIGHT_CYCLES_MS, 1));
}

test "MiningTracker stopped alert fires once until mining resumes" {
    var tracker: MiningTracker = .init(testing.allocator, testing.io, .initFill(60));
    defer tracker.deinit();

    try tracker.addEntry("Some Pilot", .{ 10, 0, ticksAt(4_000), null });
    try testing.expect(!tracker.query("Some Pilot", MiningWindow.checkStoppedAlert, .{ ticksAt(5_000), 30_000 }, false));
    try testing.expect(tracker.query("Some Pilot", MiningWindow.checkStoppedAlert, .{ ticksAt(40_000), 30_000 }, false));
    try testing.expect(!tracker.query("Some Pilot", MiningWindow.checkStoppedAlert, .{ ticksAt(41_000), 30_000 }, false));

    try tracker.addEntry("Some Pilot", .{ 10, 0, ticksAt(42_000), null });
    try testing.expect(tracker.query("Some Pilot", MiningWindow.checkStoppedAlert, .{ ticksAt(80_000), 30_000 }, false));
}

test "CombatTracker reports zero for a character it hasn't seen" {
    var tracker: CombatTracker = .init(testing.allocator, testing.io, .initFill(10));
    defer tracker.deinit();
    const dps = tracker.query("Nobody", CombatWindow.computeDps, .{ ticksAt(1_000), .thumbnails }, .{ .incoming = 0.0, .outgoing = 0.0 });
    try testing.expectEqual(0.0, dps.incoming.?);
    try testing.expect(!tracker.query("Nobody", CombatWindow.checkDamageAlert, .{}, false));
}

test "MiningTracker keeps its history and rates it over a new window length" {
    var tracker: MiningTracker = .init(testing.allocator, testing.io, .initFill(60));
    defer tracker.deinit();
    var timestamp_ms: u64 = 1_000;
    while (timestamp_ms <= 121_000) : (timestamp_ms += 12_000) try tracker.addEntry("Some Pilot", .{ 110, 0, ticksAt(timestamp_ms), null });

    try testing.expectApproxEqAbs(@as(f32, 550.0 / 60.0), tracker.query("Some Pilot", MiningWindow.computeRates, .{ ticksAt(121_500), .thumbnails }, .{ .m3 = 0.0, .isk = 0.0 }).m3.?, 0.001);

    tracker.setWindowSeconds(.initFill(120));
    try testing.expectApproxEqAbs(@as(f32, 1_100.0 / 120.0), tracker.query("Some Pilot", MiningWindow.computeRates, .{ ticksAt(121_500), .thumbnails }, .{ .m3 = 0.0, .isk = 0.0 }).m3.?, 0.001);
}

test "each surface rates the same hits over its own window, and starts its own streaks" {
    var window: CombatWindow = .init(.init(.{ .thumbnails = 10, .client_list = 60 }));
    shootFor(&window, 1_000, 61_000, 100);
    try testing.expectEqual(20.0, window.computeDps(ticksAt(61_500), .thumbnails).outgoing.?);
    try testing.expectEqual(20.0, window.computeDps(ticksAt(61_500), .client_list).outgoing.?);

    // Quiet for the shorter window alone.
    try testing.expectEqual(0.0, window.computeDps(ticksAt(76_500), .thumbnails).outgoing.?);
    try testing.expectEqual(15.0, window.computeDps(ticksAt(76_500), .client_list).outgoing.?);
    window.addEntry(.{ .amount = 600, .timestamp = ticksAt(77_000), .is_incoming = false });
    try testing.expect(window.computeDps(ticksAt(78_000), .thumbnails).outgoing == null);
    try testing.expectEqual(25.0, window.computeDps(ticksAt(78_000), .client_list).outgoing.?);
}

test "MiningWindow.trend averages over each surface's own window" {
    var window: MiningWindow = .init(.init(.{ .thumbnails = 60, .client_list = 3600 }));
    _ = mineSecondBySecond(&window, 1_000, 1);
    const both_ms = 1_000 + EIGHT_CYCLES_MS;
    for (std.enums.values(Surface)) |surface| try testing.expectEqual(.steady, window.trend(ticksAt(both_ms), surface));
    for (0..3) |index| _ = mineSecondBySecond(&window, both_ms + index * EIGHT_CYCLES_MS, 2);
    const later_ms = both_ms + 3 * EIGHT_CYCLES_MS;
    try testing.expectEqual(.steady, window.trend(ticksAt(later_ms), .thumbnails));
    try testing.expectEqual(.up, window.trend(ticksAt(later_ms), .client_list));
}
