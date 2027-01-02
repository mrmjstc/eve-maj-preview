//! How many of a character's mining lasers are cycling, worked out from when their yields arrive; no I/O.
const std = @import("std");

/// More than any ship fits, so strays can't crowd out a real laser.
const MAX_LASERS = 8;
/// Yields kept for learning the cycle: several cycles of a full rack.
const STREAK_CAPACITY = 48;
/// Yields this close together are lasers cycling in step.
const SAME_BURST_MS: u64 = 1500;
/// Shorter than a fully boosted Miner II's, whose 15 s cycle is the shortest of any mining laser.
const MIN_CYCLE_MS: u64 = 4000;
/// Shorter than a strip miner's 45 s cycle gets; the fastest in real logs is 10 s.
const MIN_STRIP_CYCLE_MS: u64 = 7000;
/// A full cycle's yield of at least this is a strip miner's, as a small laser mines less.
const STRIP_MINER_M3 = 200;
/// Longer than any mining laser's cycle.
const MAX_CYCLE_MS: u64 = 400_000;
/// However short the cycle, yields this close together are still compared for learning it.
const MIN_STREAK_GAP_MS: u64 = 60_000;
/// The share of yields that another must follow a cycle later for a cycle to be learned; one laser's offset from another explains only half.
const LEARN_SHARE = 0.85;
/// The share under which a learned cycle is given up, lower so that lasers being switched off and on don't lose it.
const KEEP_SHARE = 0.75;
/// How many of its own lengths back a cycle is judged over, so a changed cycle is soon learned.
const JUDGED_CYCLES = 2;
/// The current cycle is judged over at least this many yields, or one far too short would never be seen to miss any.
const MIN_JUDGED_YIELDS = 6;
/// How far from exactly one cycle later a yield can land and still follow another; the game logs them up to a second off.
const TOLERANCE_MS: u64 = 1500;
/// Ores remembered for telling a cycle cut short from a full one.
const ORE_CAPACITY = 8;
/// Under this share of a full cycle, a yield is a mining drone's, or a laser's stopped too early to need re-timing.
const MIN_LASER_SHARE = 0.25;
/// Once fewer lasers than fitted have cycled for this long, or none has yielded, the fitted count falls to those cycling.
const FORGET_IDLE_MS: u64 = 5 * std.time.ms_per_min;

/// One mining line's yield; criticals are left out, as they come with a normal one, never alone.
pub const Yield = struct {
    /// A volume, not units, so a drone's yield reads as small even on another ore than the lasers'.
    m3: f32,
    /// A hash of the ore's name, so a yield is compared with that ore's full one.
    ore_hash: u64,
};

/// Both 0 until the cycle is learned.
pub const Counts = struct {
    active_count: u8,
    /// The most lasers seen cycling together for two cycles, or as the game stopped one; never below `active_count`.
    fitted_count: u8,
};

const Laser = struct {
    last_ms: u64,
    /// Matched a yield one cycle after another, so it isn't a stray.
    is_confirmed: bool = false,
};

const Ore = struct { hash: u64, full_m3: f32 };

/// A yield's time, kept for learning the cycle.
const Stamp = struct { ms: u64, is_partial: bool };

/// How well a cycle explains the newest yields.
const Fit = struct {
    /// The average gap between a yield and the one that follows it.
    cycle_ms: u64,
    /// Runs of yields each a cycle after the last: one a laser, or more where one stopped and started.
    run_count: usize,
    /// Yields another follows a cycle later.
    followed_count: usize,
    /// Yields none follows, though one is due and no cut-short yield accounts for it.
    missing_count: usize,

    /// A run must average two yields, or a cycle spanning a pause would fit with many lasers.
    fn isLearnable(self: Fit) bool {
        return self.followed_count >= @max(2, self.run_count) and self.followedShare() >= LEARN_SHARE;
    }

    /// False while there's nothing to judge by, as after a pause.
    fn isContradicted(self: Fit) bool {
        return self.missing_count > 0 and self.followedShare() < KEEP_SHARE;
    }

    fn followedShare(self: Fit) f32 {
        const followed: f32 = @floatFromInt(self.followed_count);
        const due: f32 = @floatFromInt(self.followed_count + self.missing_count);
        return if (due == 0) 0 else followed / due;
    }
};

pub const Lasers = struct {
    /// Null until a streak has run long enough to learn it.
    cycle_ms: ?u64 = null,
    lasers: [MAX_LASERS]Laser = undefined,
    laser_count: u8 = 0,
    /// The current streak's yields, oldest first.
    streak: [STREAK_CAPACITY]Stamp = undefined,
    streak_count: u8 = 0,
    ores: [ORE_CAPACITY]Ore = undefined,
    ore_count: u8 = 0,
    /// Which remembered ore a new one replaces once all are taken.
    next_ore_index: u8 = 0,
    fitted_count: u8 = 0,
    /// The confirmed lasers at the last count, which `fitted_count` rises to once they've held for two cycles.
    held_count: u8 = 0,
    /// When `held_count` last changed.
    held_since_ms: u64 = 0,
    /// Zero until the first yield.
    last_yield_ms: u64 = 0,
    /// Since when fewer lasers have cycled than are fitted, or null.
    short_since_ms: ?u64 = null,
    /// The last yield too small to count, or null.
    last_small_ms: ?u64 = null,
    /// When a cycle was last cut short, or null; its laser may have started again since.
    last_cut_ms: ?u64 = null,
    /// When a laser last yielded a cycle after its previous yield, or null.
    last_on_time_ms: ?u64 = null,
    /// When a yield last counted as a new laser's, or 0 before any has.
    last_added_ms: u64 = 0,

    pub fn addYield(self: *Lasers, now_ms: u64, yield: Yield) void {
        const largest_m3 = self.largestFullM3();
        if (yield.m3 < largest_m3 * MIN_LASER_SHARE) {
            self.last_small_ms = now_ms;
            return;
        }
        // The yields so far were drones', sent out before the first laser's cycle ended.
        if (largest_m3 < yield.m3 * MIN_LASER_SHARE) self.* = .{};
        self.expire(now_ms);
        self.last_yield_ms = now_ms;
        const is_partial = self.noteYield(yield);
        self.pushStreak(.{ .ms = now_ms, .is_partial = is_partial });
        self.placeYield(now_ms, is_partial);
        self.learn();
    }

    /// A stop the game logs, such as a full hold's, ends the laser whose yield is nearest it.
    pub fn stop(self: *Lasers, now_ms: u64) void {
        self.last_cut_ms = now_ms;
        const cycle_ms = self.cycle_ms orelse return;
        if (self.laser_count == 0) return;
        // A small yield just before the stop line was this laser's last, not a drone's.
        if (self.last_small_ms) |small_ms| {
            if (now_ms -| small_ms <= SAME_BURST_MS) self.retimeMostProgressed(small_ms);
        }
        // One that stops within its first cycles would otherwise never count as fitted.
        self.fitted_count = @max(self.fitted_count, self.confirmedCount());
        var nearest_index: usize = 0;
        var nearest_ms: u64 = std.math.maxInt(u64);
        for (self.lasers[0..self.laser_count], 0..) |laser, index| {
            const distance_ms = @min(absDiff(now_ms, laser.last_ms), absDiff(now_ms, laser.last_ms + cycle_ms));
            if (distance_ms < nearest_ms) {
                nearest_ms = distance_ms;
                nearest_index = index;
            }
        }
        self.removeLaser(nearest_index);
    }

    /// Also works out which lasers stopped and how many are fitted, so it's called as time passes.
    pub fn counts(self: *Lasers, now_ms: u64) Counts {
        const cycle_ms = self.cycle_ms orelse return .{ .active_count = 0, .fitted_count = 0 };
        self.expire(now_ms);
        if (now_ms -| self.last_yield_ms >= FORGET_IDLE_MS) self.fitted_count = 0;
        const active_count = self.laser_count;
        self.forgetIdle(now_ms, active_count);
        const confirmed_count = self.confirmedCount();
        if (confirmed_count != self.held_count) {
            self.held_count = confirmed_count;
            self.held_since_ms = now_ms;
        } else if (now_ms -| self.held_since_ms >= 2 * cycle_ms) {
            self.fitted_count = @max(self.fitted_count, confirmed_count);
        }
        return .{ .active_count = active_count, .fitted_count = @max(self.fitted_count, active_count) };
    }

    /// Whether fewer lasers than fitted since `short_since_ms` can only mean one has sat idle for `idle_ms`.
    pub fn isProvenIdle(self: *const Lasers, short_since_ms: u64, now_ms: u64, idle_ms: u64) bool {
        // A lost boost makes every laser late, so another must have kept to the cycle.
        if (self.last_on_time_ms orelse 0 <= short_since_ms) return false;
        return now_ms -| @max(short_since_ms, self.settledMs()) >= idle_ms;
    }

    /// Whether every laser stopped after its last yield and has sat idle for `idle_ms`; call `counts` first.
    pub fn areAllIdle(self: *const Lasers, now_ms: u64, idle_ms: u64) bool {
        const cycle_ms = self.cycle_ms orelse return false;
        if (self.laser_count > 0 or self.fitted_count == 0) return false;
        // Drones' yields seldom keep to a cycle, so without this every pause between them would look like a stop.
        const steady_ms = self.last_yield_ms -| self.last_added_ms;
        if (self.last_on_time_ms != self.last_yield_ms or steady_ms + slackMs(cycle_ms) < 2 * cycle_ms) return false;
        return now_ms -| self.last_yield_ms >= cycle_ms + @max(slackMs(cycle_ms), idle_ms);
    }

    /// By when a laser restarted right after the last cut-short cycle would have yielded, or 0 if none was cut short.
    pub fn settledMs(self: *const Lasers) u64 {
        const cut_ms = self.last_cut_ms orelse return 0;
        return cut_ms + self.overdueAfterMs();
    }

    /// The m3 per second `laser_count` lasers mine with every cycle full, or null until the cycle is learned.
    pub fn fullRate(self: *const Lasers, laser_count: u8) ?f32 {
        const cycle_ms = self.cycle_ms orelse return null;
        return @as(f32, @floatFromInt(laser_count)) * self.largestFullM3() * std.time.ms_per_s / @as(f32, @floatFromInt(cycle_ms));
    }

    /// How long after one yield its laser's next is overdue; only the least slack until the cycle is learned.
    pub fn overdueAfterMs(self: *const Lasers) u64 {
        const cycle_ms = self.cycle_ms orelse 0;
        return cycle_ms + slackMs(cycle_ms);
    }

    /// Counts the yield as the laser's that was due, else as a new laser's.
    fn placeYield(self: *Lasers, now_ms: u64, is_partial: bool) void {
        const cycle_ms = self.cycle_ms orelse return;
        if (self.matchingLaser(now_ms, cycle_ms)) |laser| {
            const interval_ms = now_ms -| laser.last_ms;
            laser.* = .{ .last_ms = now_ms, .is_confirmed = true };
            // Leans on the old cycle, so one odd gap barely moves it.
            self.cycle_ms = (cycle_ms * 85 + interval_ms * 15) / 100;
            self.last_on_time_ms = now_ms;
            return;
        }
        if (!is_partial) return self.addLaser(now_ms);
        // A cycle cut short, by a stop or a target change, is a laser already counted.
        self.last_cut_ms = now_ms;
        self.retimeMostProgressed(now_ms);
    }

    fn forgetIdle(self: *Lasers, now_ms: u64, active_count: u8) void {
        if (active_count >= self.fitted_count) {
            self.short_since_ms = null;
            return;
        }
        const since_ms = self.short_since_ms orelse now_ms;
        self.short_since_ms = since_ms;
        if (now_ms -| since_ms < FORGET_IDLE_MS) return;
        self.fitted_count = active_count;
        self.short_since_ms = null;
    }

    /// How far a yield can stray from its cycle and still count as that laser's.
    fn slackMs(cycle_ms: u64) u64 {
        return @max(2000, cycle_ms / 4);
    }

    fn expire(self: *Lasers, now_ms: u64) void {
        if (self.cycle_ms != null) {
            const deadline_ms = self.overdueAfterMs();
            var index: usize = 0;
            while (index < self.laser_count) {
                if (now_ms -| self.lasers[index].last_ms > deadline_ms) self.removeLaser(index) else index += 1;
            }
        }
        // Long enough to compare yields from before and after a boost is lost; until a cycle is known, any gap could be one.
        const streak_gap_ms = if (self.cycle_ms) |cycle_ms| @max(MIN_STREAK_GAP_MS, 3 * cycle_ms) else FORGET_IDLE_MS;
        if (now_ms -| self.last_yield_ms > streak_gap_ms) self.streak_count = 0;
    }

    /// The laser due now, one cycle after its last yield give or take the slack, so each matches at most once a cycle.
    fn matchingLaser(self: *Lasers, now_ms: u64, cycle_ms: u64) ?*Laser {
        const slack_ms = slackMs(cycle_ms);
        var best: ?*Laser = null;
        var best_deviation_ms: u64 = 0;
        for (self.lasers[0..self.laser_count]) |*laser| {
            const since_ms = now_ms -| laser.last_ms;
            if (since_ms + slack_ms < cycle_ms) continue;
            const deviation_ms = absDiff(since_ms, cycle_ms);
            if (deviation_ms > slack_ms) continue;
            if (best == null or deviation_ms < best_deviation_ms) {
                best = laser;
                best_deviation_ms = deviation_ms;
            }
        }
        return best;
    }

    /// The most a full cycle yields of any ore, or 0 before the first yield.
    fn largestFullM3(self: *const Lasers) f32 {
        var largest_m3: f32 = 0;
        for (self.ores[0..self.ore_count]) |ore| largest_m3 = @max(largest_m3, ore.full_m3);
        return largest_m3;
    }

    /// Remembers what a full cycle yields of the ore; true for a yield under 90% of it.
    fn noteYield(self: *Lasers, yield: Yield) bool {
        for (self.ores[0..self.ore_count]) |*ore| {
            if (ore.hash != yield.ore_hash) continue;
            if (yield.m3 < ore.full_m3 * 0.9) return true;
            // Eases down slowly, so a skill or boost change is followed without one short yield resetting it.
            ore.full_m3 = @max(ore.full_m3 * 0.98, yield.m3);
            return false;
        }
        var slot: usize = self.ore_count;
        if (self.ore_count < ORE_CAPACITY) {
            self.ore_count += 1;
        } else {
            slot = self.next_ore_index;
            self.next_ore_index = (self.next_ore_index + 1) % ORE_CAPACITY;
        }
        self.ores[slot] = .{ .hash = yield.ore_hash, .full_m3 = yield.m3 };
        return false;
    }

    fn pushStreak(self: *Lasers, stamp: Stamp) void {
        if (self.streak_count == STREAK_CAPACITY) {
            @memmove(self.streak[0 .. STREAK_CAPACITY - 1], self.streak[1..]);
            self.streak_count -= 1;
        }
        self.streak[self.streak_count] = stamp;
        self.streak_count += 1;
    }

    /// Once full, the stalest laser makes way.
    fn addLaser(self: *Lasers, now_ms: u64) void {
        self.last_added_ms = now_ms;
        if (self.laser_count == MAX_LASERS) {
            var stalest_index: usize = 0;
            for (self.lasers[1..], 1..) |laser, index| {
                if (laser.last_ms < self.lasers[stalest_index].last_ms) stalest_index = index;
            }
            self.lasers[stalest_index] = .{ .last_ms = now_ms };
            return;
        }
        self.lasers[self.laser_count] = .{ .last_ms = now_ms };
        self.laser_count += 1;
    }

    fn removeLaser(self: *Lasers, index: usize) void {
        self.lasers[index] = self.lasers[self.laser_count - 1];
        self.laser_count -= 1;
    }

    /// The laser furthest into its cycle, skipping any that yielded in this burst.
    fn retimeMostProgressed(self: *Lasers, now_ms: u64) void {
        var oldest_index: ?usize = null;
        for (self.lasers[0..self.laser_count], 0..) |laser, index| {
            if (now_ms -| laser.last_ms < SAME_BURST_MS) continue;
            const is_older = if (oldest_index) |oldest| laser.last_ms < self.lasers[oldest].last_ms else true;
            if (is_older) oldest_index = index;
        }
        if (oldest_index) |index| self.lasers[index].last_ms = now_ms;
    }

    fn confirmedCount(self: *const Lasers) u8 {
        var confirmed_count: u8 = 0;
        for (self.lasers[0..self.laser_count]) |laser| confirmed_count += @intFromBool(laser.is_confirmed);
        return confirmed_count;
    }

    /// Learns the cycle, or a new one once a boost changes it.
    fn learn(self: *Lasers) void {
        const stamps = self.streak[0..self.streak_count];
        const cycle_ms = self.newCycle(stamps) orelse return;
        self.cycle_ms = cycle_ms;
        self.laser_count = 0;
        self.last_on_time_ms = null;
        const newest_ms = stamps[stamps.len - 1].ms;
        for (stamps) |stamp| {
            if (newest_ms -| stamp.ms > judgedMs(cycle_ms)) continue;
            if (self.matchingLaser(stamp.ms, cycle_ms)) |laser| {
                laser.* = .{ .last_ms = stamp.ms, .is_confirmed = true };
            } else if (!stamp.is_partial) {
                self.addLaser(stamp.ms);
            }
        }
        self.expire(newest_ms);
    }

    /// The shortest cycle that explains the yields and suits the lasers fitted, or null to keep the current one.
    fn newCycle(self: *const Lasers, stamps: []const Stamp) ?u64 {
        const newest_ms = stamps[stamps.len - 1].ms;
        var is_contradicted = true;
        // While the current cycle still fits, a shorter one must explain as many yields as it does.
        var least_judged_ms: u64 = 0;
        if (self.cycle_ms) |cycle_ms| {
            const newest_yields_ms = newest_ms -| stamps[stamps.len -| MIN_JUDGED_YIELDS].ms;
            is_contradicted = fitOf(stamps, cycle_ms, @max(judgedMs(cycle_ms), newest_yields_ms)).isContradicted();
            if (!is_contradicted and !self.isCrowded(stamps, cycle_ms)) least_judged_ms = judgedMs(cycle_ms);
        }
        // Rules out most readings of two lasers half a cycle apart as one twice as fast.
        const min_cycle_ms = if (self.largestFullM3() >= STRIP_MINER_M3) MIN_STRIP_CYCLE_MS else MIN_CYCLE_MS;
        var index = stamps.len;
        while (index > 0) {
            index -= 1;
            // Measured over two cycles, which halves the error of a yield logged late.
            const cycle_ms = (newest_ms -| stamps[index].ms) / JUDGED_CYCLES;
            if (cycle_ms < min_cycle_ms) continue;
            if (cycle_ms > MAX_CYCLE_MS) return null;
            const has_middle = for (stamps) |stamp| {
                if (absDiff(newest_ms -| stamp.ms, cycle_ms) <= TOLERANCE_MS) break true;
            } else false;
            if (!has_middle) continue;
            const fit = fitOf(stamps, cycle_ms, @max(judgedMs(cycle_ms), least_judged_ms));
            if (fit.isLearnable() and self.suits(stamps, fit, is_contradicted)) return fit.cycle_ms;
        }
        return null;
    }

    /// More full yields within one cycle than there are lasers, so the cycle has become shorter.
    fn isCrowded(self: *const Lasers, stamps: []const Stamp, cycle_ms: u64) bool {
        const newest_ms = stamps[stamps.len - 1].ms;
        var full_count: usize = 0;
        for (stamps) |stamp| full_count += @intFromBool(!stamp.is_partial and newest_ms -| stamp.ms + TOLERANCE_MS < cycle_ms);
        return full_count > @max(2, self.fitted_count);
    }

    /// Whether the fitted lasers could be on this cycle rather than the current one.
    fn suits(self: *const Lasers, stamps: []const Stamp, fit: Fit, is_contradicted: bool) bool {
        const cycle_ms = self.cycle_ms orelse return true;
        if (absDiff(fit.cycle_ms, cycle_ms) <= TOLERANCE_MS) return false;
        const needed_count = lasersNeeded(stamps, fit.cycle_ms);
        // Two is always possible, as two lasers half a cycle apart look like one at twice the speed.
        if (fit.cycle_ms > cycle_ms) return is_contradicted and (self.fitted_count == 0 or needed_count <= @max(2, self.fitted_count));
        // Yields that still suit the current cycle suit a different one only if it goes into that evenly.
        if (!is_contradicted and fit.cycle_ms * 4 > cycle_ms * 3) return false;
        return self.fitted_count < 2 or @min(needed_count, fit.run_count) >= 2;
    }
};

/// How many lasers on this cycle log yields this often: the average number within half a cycle of each.
fn lasersNeeded(stamps: []const Stamp, cycle_ms: u64) usize {
    const newest_ms = stamps[stamps.len - 1].ms;
    var center_count: usize = 0;
    var near_count: usize = 0;
    for (stamps) |center| {
        if (newest_ms -| center.ms > judgedMs(cycle_ms) or newest_ms -| center.ms < cycle_ms / 2) continue;
        center_count += 1;
        for (stamps) |stamp| near_count += @intFromBool(absDiff(stamp.ms, center.ms) < cycle_ms / 2);
    }
    return if (center_count == 0) 0 else (near_count + center_count / 2) / center_count;
}

/// Judges only the newest `judged_ms` of `stamps`, which are oldest first.
fn fitOf(stamps: []const Stamp, cycle_ms: u64, judged_ms: u64) Fit {
    const newest_ms = stamps[stamps.len - 1].ms;
    var yield_count: usize = 0;
    var cut_count: usize = 0;
    var followed_count: usize = 0;
    var unfollowed_count: usize = 0;
    var gap_total_ms: u64 = 0;
    var next_index: usize = 0;
    for (stamps, 0..) |stamp, index| {
        if (newest_ms -| stamp.ms > judged_ms) continue;
        next_index = @max(next_index, index + 1);
        while (next_index < stamps.len and stamps[next_index].ms - stamp.ms + TOLERANCE_MS < cycle_ms) next_index += 1;
        if (next_index < stamps.len and stamps[next_index].ms - stamp.ms <= cycle_ms + TOLERANCE_MS) {
            gap_total_ms += stamps[next_index].ms - stamp.ms;
            followed_count += 1;
            next_index += 1;
        } else if (stamp.is_partial) {
            cut_count += 1;
            continue;
        } else if (newest_ms -| stamp.ms > cycle_ms + TOLERANCE_MS) {
            unfollowed_count += 1;
        }
        yield_count += 1;
    }
    return .{
        .cycle_ms = if (followed_count == 0) cycle_ms else gap_total_ms / followed_count,
        .run_count = yield_count - followed_count,
        .followed_count = followed_count,
        // A cycle cut short is why the yield before it has none after it.
        .missing_count = unfollowed_count -| cut_count,
    };
}

fn judgedMs(cycle_ms: u64) u64 {
    return JUDGED_CYCLES * cycle_ms + TOLERANCE_MS;
}

fn absDiff(first: u64, second: u64) u64 {
    return if (first > second) first - second else second - first;
}

const testing = std.testing;
const VELDSPAR: u64 = 1;
const SCORDITE: u64 = 2;
const FULL: Yield = .{ .m3 = 110, .ore_hash = VELDSPAR };
const CYCLE_MS: u64 = 12_000;

/// `laser_count` lasers yielding together each cycle from `start_ms`, checked mid-cycle as the app does; returns when the next cycle is due.
fn mineInStep(lasers: *Lasers, start_ms: u64, cycle_count: usize, laser_count: usize) u64 {
    var now_ms = start_ms;
    for (0..cycle_count) |_| {
        for (0..laser_count) |index| lasers.addYield(now_ms + index * 200, FULL);
        _ = lasers.counts(now_ms + CYCLE_MS / 2);
        now_ms += CYCLE_MS;
    }
    return now_ms;
}

/// Two lasers yielding `offset_ms` apart each cycle from `start_ms`; returns when the next cycle is due.
fn mineApart(lasers: *Lasers, start_ms: u64, cycle_count: usize, cycle_ms: u64, offset_ms: u64) u64 {
    for (0..cycle_count) |index| {
        const now_ms = start_ms + index * cycle_ms;
        lasers.addYield(now_ms, FULL);
        _ = lasers.counts(now_ms + offset_ms);
        lasers.addYield(now_ms + offset_ms, FULL);
        _ = lasers.counts(now_ms + cycle_ms - 1_000);
    }
    return start_ms + cycle_count * cycle_ms;
}

test "two lasers in step read two of two once the cycle is learned" {
    var lasers: Lasers = .{};
    const next_ms = mineInStep(&lasers, 1_000, 8, 2);
    try testing.expectApproxEqAbs(@as(f64, CYCLE_MS), @as(f64, @floatFromInt(lasers.cycle_ms.?)), 300);
    const counted = lasers.counts(next_ms - CYCLE_MS / 2);
    try testing.expectEqual(2, counted.active_count);
    try testing.expectEqual(2, counted.fitted_count);
}

test "two lasers firing apart read two of two" {
    for ([_]u64{ 1_000, 4_000, 8_500 }) |offset_ms| {
        var lasers: Lasers = .{};
        const next_ms = mineApart(&lasers, 1_000, 8, CYCLE_MS, offset_ms);
        try testing.expectEqual(Counts{ .active_count = 2, .fitted_count = 2 }, lasers.counts(next_ms - 1_000));
    }
}

test "two lasers drifting half a cycle apart aren't read as one twice as fast" {
    var lasers: Lasers = .{};
    var next_ms = mineInStep(&lasers, 1_000, 8, 2);
    next_ms = mineApart(&lasers, next_ms, 8, CYCLE_MS, CYCLE_MS / 2);
    try testing.expectEqual(Counts{ .active_count = 2, .fitted_count = 2 }, lasers.counts(next_ms - 1_000));
}

test "boosted strip miners half a cycle apart from the start read as two, but a small laser that fast as one" {
    var strip_miners: Lasers = .{};
    var small_laser: Lasers = .{};
    for (0..12) |index| {
        const now_ms = 1_000 + index * 6_250;
        strip_miners.addYield(now_ms, .{ .m3 = 600, .ore_hash = VELDSPAR });
        small_laser.addYield(now_ms, .{ .m3 = 60, .ore_hash = VELDSPAR });
        _ = strip_miners.counts(now_ms + 3_000);
        _ = small_laser.counts(now_ms + 3_000);
    }
    const end_ms = 1_000 + 12 * 6_250 - 1_000;
    try testing.expectEqual(Counts{ .active_count = 2, .fitted_count = 2 }, strip_miners.counts(end_ms));
    try testing.expectEqual(Counts{ .active_count = 1, .fitted_count = 1 }, small_laser.counts(end_ms));
}

test "boosts starting or ending change the cycle, not how many lasers there are" {
    const boosted_ms = 12_500;
    const unboosted_ms = 32_500;
    for ([_][2]u64{ .{ unboosted_ms, boosted_ms }, .{ boosted_ms, unboosted_ms } }) |cycles| {
        for ([_]u64{ 200, 4_000 }) |offset_ms| {
            var lasers: Lasers = .{};
            var next_ms = mineApart(&lasers, 1_000, 8, cycles[0], offset_ms);
            // The cycle under way when a boost changes keeps its length.
            next_ms = mineApart(&lasers, next_ms, 5, cycles[1], offset_ms);
            try testing.expectApproxEqAbs(@as(f64, @floatFromInt(cycles[1])), @as(f64, @floatFromInt(lasers.cycle_ms.?)), 500);
            try testing.expectEqual(Counts{ .active_count = 2, .fitted_count = 2 }, lasers.counts(next_ms - 1_000));
        }
    }
}

test "cycles of over a minute, as without boosts, are learned too" {
    for ([_]u64{ 68_000, 200_000 }) |cycle_ms| {
        var lasers: Lasers = .{};
        const next_ms = mineApart(&lasers, 1_000, 5, cycle_ms, 200);
        try testing.expectApproxEqAbs(@as(f64, @floatFromInt(cycle_ms)), @as(f64, @floatFromInt(lasers.cycle_ms.?)), 500);
        try testing.expectEqual(Counts{ .active_count = 2, .fitted_count = 2 }, lasers.counts(next_ms - 1_000));
    }
}

test "a pause to empty the hold doesn't change the cycle" {
    var lasers: Lasers = .{};
    const next_ms = mineInStep(&lasers, 1_000, 8, 2) + 45_000;
    for (0..2) |index| lasers.addYield(next_ms + index * 200, FULL);
    try testing.expectApproxEqAbs(@as(f64, CYCLE_MS), @as(f64, @floatFromInt(lasers.cycle_ms.?)), 300);
    try testing.expectEqual(Counts{ .active_count = 2, .fitted_count = 2 }, lasers.counts(next_ms + 1_000));
}

test "no lasers are counted until the cycle is known" {
    var lasers: Lasers = .{};
    lasers.addYield(1_000, FULL);
    lasers.addYield(1_200, FULL);
    try testing.expectEqual(Counts{ .active_count = 0, .fitted_count = 0 }, lasers.counts(2_000));
}

test "a laser that stops yielding drops out a cycle later, and the fitted count stays" {
    var lasers: Lasers = .{};
    const next_ms = mineInStep(&lasers, 1_000, 8, 2);
    const after_ms = mineInStep(&lasers, next_ms, 3, 1);
    const counted = lasers.counts(after_ms - CYCLE_MS / 2);
    try testing.expectEqual(1, counted.active_count);
    try testing.expectEqual(2, counted.fitted_count);
}

test "a broken crystal's stop line ends its laser at once" {
    var lasers: Lasers = .{};
    const next_ms = mineInStep(&lasers, 1_000, 8, 2);
    lasers.stop(next_ms - CYCLE_MS + 500);
    try testing.expectEqual(1, lasers.counts(next_ms - CYCLE_MS + 1_000).active_count);
}

test "a laser the game stops soon after its cycle is learned still counts as fitted" {
    var lasers: Lasers = .{};
    const end_ms = mineInStep(&lasers, 0, 3, 2);
    lasers.stop(end_ms - CYCLE_MS + 1_000);
    const next_ms = mineInStep(&lasers, end_ms, 3, 1);
    try testing.expectEqual(Counts{ .active_count = 1, .fitted_count = 2 }, lasers.counts(next_ms - CYCLE_MS));
}

test "a cycle cut short re-times its laser instead of adding one" {
    var lasers: Lasers = .{};
    const next_ms = mineInStep(&lasers, 1_000, 8, 2);
    lasers.addYield(next_ms - CYCLE_MS / 2, .{ .m3 = 50, .ore_hash = VELDSPAR });
    try testing.expectEqual(2, lasers.counts(next_ms - CYCLE_MS / 2 + 1_000).active_count);
}

test "mining drones never count as lasers, whether on the lasers' ore or another" {
    for ([_]u64{ VELDSPAR, SCORDITE }) |ore_hash| {
        var lasers: Lasers = .{};
        const drone_yield: Yield = .{ .m3 = 20, .ore_hash = ore_hash };
        for (0..40) |cycle_index| {
            const now_ms = 1_000 + cycle_index * CYCLE_MS;
            lasers.addYield(now_ms, FULL);
            lasers.addYield(now_ms + 200, FULL);
            lasers.addYield(now_ms + 5_000, drone_yield);
            // Two cycles have to pass before one is learned.
            if (cycle_index < 2) continue;
            try testing.expectEqual(Counts{ .active_count = 2, .fitted_count = 2 }, lasers.counts(now_ms + CYCLE_MS / 2));
        }
    }
}

test "a hold that fills partway through one laser's yield ends that laser and keeps the other" {
    var lasers: Lasers = .{};
    const next_ms = mineInStep(&lasers, 1_000, 8, 2);
    lasers.addYield(next_ms, FULL);
    lasers.addYield(next_ms, .{ .m3 = 10, .ore_hash = VELDSPAR });
    lasers.stop(next_ms);
    try testing.expectEqual(1, lasers.counts(next_ms + CYCLE_MS / 2).active_count);
}

test "drones that yield before the first laser are forgotten once it does" {
    var lasers: Lasers = .{};
    for (0..6) |index| {
        const now_ms = 1_000 + index * 50_000;
        for (0..5) |drone_index| lasers.addYield(now_ms + drone_index * 200, .{ .m3 = 20, .ore_hash = SCORDITE });
        _ = lasers.counts(now_ms + 25_000);
    }
    const next_ms = mineInStep(&lasers, 301_000, 4, 2);
    const counted = lasers.counts(next_ms - CYCLE_MS / 2);
    try testing.expectEqual(2, counted.active_count);
    try testing.expectEqual(2, counted.fitted_count);
}

test "a missing laser isn't proven idle until another has yielded on time since" {
    var lasers: Lasers = .{};
    const next_ms = mineInStep(&lasers, 1_000, 8, 2);
    lasers.addYield(next_ms, FULL);
    const short_since_ms = next_ms + 4_000;
    try testing.expectEqual(1, lasers.counts(short_since_ms).active_count);
    try testing.expect(!lasers.isProvenIdle(short_since_ms, next_ms + CYCLE_MS - 1_000, 5_000));
    lasers.addYield(next_ms + CYCLE_MS, FULL);
    try testing.expect(lasers.isProvenIdle(short_since_ms, next_ms + CYCLE_MS + 1_000, 5_000));
}

test "lasers that all go quiet count as idle after a cycle and the wait, but only once they've kept two steady cycles" {
    var lasers: Lasers = .{};
    const next_ms = mineInStep(&lasers, 1_000, 8, 2);
    _ = lasers.counts(next_ms + 30_000);
    try testing.expect(!lasers.areAllIdle(next_ms + 14_000, 15_000));
    try testing.expect(lasers.areAllIdle(next_ms + 16_000, 15_000));
    const back_ms = mineInStep(&lasers, next_ms + 40_000, 2, 2);
    _ = lasers.counts(back_ms + 30_000);
    try testing.expect(!lasers.areAllIdle(back_ms + 30_000, 15_000));
}

test "a laser cut short isn't proven idle until it has had time to mine another cycle" {
    var lasers: Lasers = .{};
    const next_ms = mineInStep(&lasers, 1_000, 8, 2);
    const cut_ms = next_ms - CYCLE_MS / 2;
    lasers.addYield(cut_ms, .{ .m3 = 50, .ore_hash = VELDSPAR });
    for (0..3) |index| lasers.addYield(next_ms + index * CYCLE_MS, FULL);
    try testing.expect(!lasers.isProvenIdle(next_ms, cut_ms + CYCLE_MS + 5_000, 5_000));
    try testing.expect(lasers.isProvenIdle(next_ms, cut_ms + CYCLE_MS + 9_000, 5_000));
}

test "a stray yield between cycles never counts as a fitted laser" {
    var lasers: Lasers = .{};
    const next_ms = mineInStep(&lasers, 1_000, 8, 2);
    lasers.addYield(next_ms - 5_000, FULL);
    const after_ms = mineInStep(&lasers, next_ms, 4, 2);
    try testing.expectEqual(2, lasers.counts(after_ms - CYCLE_MS / 2).fitted_count);
}

test "a laser idle for minutes beside a cycling one is forgotten" {
    var lasers: Lasers = .{};
    var next_ms = mineInStep(&lasers, 1_000, 8, 2);
    next_ms = mineInStep(&lasers, next_ms, 3, 1);
    try testing.expectEqual(2, lasers.counts(next_ms - CYCLE_MS / 2).fitted_count);
    next_ms = mineInStep(&lasers, next_ms, FORGET_IDLE_MS / CYCLE_MS + 1, 1);
    const counted = lasers.counts(next_ms - CYCLE_MS / 2);
    try testing.expectEqual(1, counted.active_count);
    try testing.expectEqual(1, counted.fitted_count);
}

test "the fitted count is forgotten after a long stop" {
    var lasers: Lasers = .{};
    const next_ms = mineInStep(&lasers, 1_000, 8, 2);
    const counted = lasers.counts(next_ms + FORGET_IDLE_MS);
    try testing.expectEqual(0, counted.active_count);
    try testing.expectEqual(0, counted.fitted_count);
}
