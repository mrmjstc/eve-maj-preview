//! How many of a character's mining lasers are cycling, worked out from when their yields arrive; no I/O.
const std = @import("std");

/// More than any ship fits, so strays can't crowd out a real laser.
const MAX_LASERS = 8;
/// Yields kept for learning the cycle: several cycles of a full rack.
const STREAK_CAPACITY = 48;
/// Yields this close together are lasers cycling in step.
const SAME_BURST_MS: u64 = 1500;
const MIN_CYCLE_MS: u64 = 4000;
const MAX_CYCLE_MS: u64 = 400_000;
/// The cycle vote's resolution.
const VOTE_BUCKET_MS: u64 = 500;
/// Before the cycle is known, this long without a yield means mining stopped.
const BOOTSTRAP_IDLE_MS: u64 = 60_000;
/// After this many yields in a row that match no known laser, the cycle is learned again.
const MISSES_BEFORE_RELEARN = 3;
/// Ores remembered for telling a cycle cut short from a full one.
const ORE_CAPACITY = 8;
/// Once fewer lasers than fitted have cycled for this long, or none has yielded, the fitted count falls to those cycling.
const FORGET_IDLE_MS: u64 = 5 * std.time.ms_per_min;

/// One mining line's yield; criticals are left out, as they come with a normal one, never alone.
pub const Yield = struct {
    amount: u32,
    /// A hash of the ore's name, so a yield is compared with that ore's full one.
    ore_hash: u64,
};

pub const Counts = struct {
    active_count: u8,
    /// The most lasers seen cycling together for two cycles; never below `active_count`.
    fitted_count: u8,
};

const Laser = struct {
    last_ms: u64,
    /// Matched a yield one cycle after another, so it isn't a stray.
    is_confirmed: bool = false,
};

const Ore = struct { hash: u64, full_amount: u32 };

/// One gap length in the cycle vote, and how many pairs of yields it separates.
const Vote = struct { bucket: u32, pair_count: u32 };

/// The votes near one gap: the pairs they count, and those pairs' gaps added up.
const Nearby = struct { pair_count: u32, weighted_ms: u64 };

pub const Lasers = struct {
    /// Null until a streak has run long enough to learn it.
    cycle_ms: ?u64 = null,
    lasers: [MAX_LASERS]Laser = undefined,
    laser_count: u8 = 0,
    /// The current streak's yield times, oldest first.
    streak: [STREAK_CAPACITY]u64 = undefined,
    streak_count: u8 = 0,
    ores: [ORE_CAPACITY]Ore = undefined,
    ore_count: u8 = 0,
    /// Which remembered ore a new one replaces once all are taken.
    next_ore_index: u8 = 0,
    miss_count: u8 = 0,
    fitted_count: u8 = 0,
    /// The confirmed lasers, and since when that number has held, for `fitted_count`.
    held_count: u8 = 0,
    held_since_ms: u64 = 0,
    /// Zero until the first yield.
    last_yield_ms: u64 = 0,
    /// Since when fewer lasers have cycled than are fitted, or null.
    short_since_ms: ?u64 = null,

    pub fn addYield(self: *Lasers, now_ms: u64, yield: Yield) void {
        self.expire(now_ms);
        self.last_yield_ms = now_ms;
        const is_partial = self.noteAmount(yield);
        self.pushStreak(now_ms);
        const cycle_ms = self.cycle_ms orelse {
            self.addLaser(now_ms);
            self.learn();
            return;
        };
        if (self.matchingLaser(now_ms, cycle_ms)) |laser| {
            const interval_ms = now_ms -| laser.last_ms;
            laser.* = .{ .last_ms = now_ms, .is_confirmed = true };
            // Leans on the old cycle, so one odd gap barely moves it.
            self.cycle_ms = (cycle_ms * 85 + interval_ms * 15) / 100;
            self.miss_count = 0;
            return;
        }
        // A cycle cut short, by a stop or a target change, is a laser already counted.
        if (is_partial) {
            self.retimeMostProgressed(now_ms);
            return;
        }
        self.addLaser(now_ms);
        if (self.confirmedCount() == 0) return;
        self.miss_count += 1;
        if (self.miss_count >= MISSES_BEFORE_RELEARN) self.learn();
    }

    /// A laser's own stop line (cargo full, crystal broken, asteroid gone) ends the one nearest it at once.
    pub fn stop(self: *Lasers, now_ms: u64) void {
        if (self.laser_count == 0) return;
        const cycle_ms = self.cycle_ms orelse 0;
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
        self.expire(now_ms);
        if (self.last_yield_ms == 0 or now_ms -| self.last_yield_ms >= FORGET_IDLE_MS) self.fitted_count = 0;
        const active_count: u8 = if (self.cycle_ms == null) self.burstSize(now_ms) else self.laser_count;
        self.forgetIdle(now_ms, active_count);
        const confirmed_count = self.confirmedCount();
        if (confirmed_count != self.held_count) {
            self.held_count = confirmed_count;
            self.held_since_ms = now_ms;
        } else if (self.cycle_ms) |cycle_ms| {
            if (now_ms -| self.held_since_ms >= 2 * cycle_ms) self.fitted_count = @max(self.fitted_count, confirmed_count);
        }
        return .{ .active_count = active_count, .fitted_count = @max(self.fitted_count, active_count) };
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
        if (self.cycle_ms) |cycle_ms| {
            const deadline_ms = cycle_ms + slackMs(cycle_ms);
            var index: usize = 0;
            while (index < self.laser_count) {
                if (now_ms -| self.lasers[index].last_ms > deadline_ms) self.removeLaser(index) else index += 1;
            }
        } else if (self.laser_count > 0 and now_ms -| self.newestLaserMs() > BOOTSTRAP_IDLE_MS) {
            self.laser_count = 0;
        }
        if (self.laser_count == 0) self.streak_count = 0;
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

    /// Remembers what the ore's full amount is; true for a yield under 90% of it.
    fn noteAmount(self: *Lasers, yield: Yield) bool {
        for (self.ores[0..self.ore_count]) |*ore| {
            if (ore.hash != yield.ore_hash) continue;
            if (@as(u64, yield.amount) * 10 < @as(u64, ore.full_amount) * 9) return true;
            // Eases down slowly, so a skill or boost change is followed without one short yield resetting it.
            ore.full_amount = @max(ore.full_amount - ore.full_amount / 50, yield.amount);
            return false;
        }
        var slot: usize = self.ore_count;
        if (self.ore_count < ORE_CAPACITY) {
            self.ore_count += 1;
        } else {
            slot = self.next_ore_index;
            self.next_ore_index = (self.next_ore_index + 1) % ORE_CAPACITY;
        }
        self.ores[slot] = .{ .hash = yield.ore_hash, .full_amount = yield.amount };
        return false;
    }

    fn pushStreak(self: *Lasers, now_ms: u64) void {
        if (self.streak_count == STREAK_CAPACITY) {
            @memmove(self.streak[0 .. STREAK_CAPACITY - 1], self.streak[1..]);
            self.streak_count -= 1;
        }
        self.streak[self.streak_count] = now_ms;
        self.streak_count += 1;
    }

    /// Once full, the stalest laser makes way.
    fn addLaser(self: *Lasers, now_ms: u64) void {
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

    fn newestLaserMs(self: *const Lasers) u64 {
        var newest_ms: u64 = 0;
        for (self.lasers[0..self.laser_count]) |laser| newest_ms = @max(newest_ms, laser.last_ms);
        return newest_ms;
    }

    /// Yields in the newest burst: the count shown until the cycle is learned.
    fn burstSize(self: *const Lasers, now_ms: u64) u8 {
        if (self.streak_count == 0) return 0;
        const newest_ms = self.streak[self.streak_count - 1];
        if (now_ms -| newest_ms > BOOTSTRAP_IDLE_MS) return 0;
        var size: u8 = 0;
        for (self.streak[0..self.streak_count]) |stamp_ms| size += @intFromBool(newest_ms -| stamp_ms <= SAME_BURST_MS);
        return @min(size, MAX_LASERS);
    }

    /// Waits for nearly two whole cycles, so a burst's own spread or a second laser's offset isn't taken for one.
    fn learn(self: *Lasers) void {
        const stamps = self.streak[0..self.streak_count];
        const estimate_ms = estimateCycle(stamps) orelse return;
        if ((stamps[stamps.len - 1] -| stamps[0]) * 10 < estimate_ms * 18) return;
        self.cycle_ms = estimate_ms;
        self.miss_count = 0;
        self.laser_count = 0;
        for (stamps) |stamp_ms| {
            if (self.matchingLaser(stamp_ms, estimate_ms)) |laser| {
                laser.* = .{ .last_ms = stamp_ms, .is_confirmed = true };
            } else {
                self.addLaser(stamp_ms);
            }
        }
    }
};

/// The smallest gap between yields that recurs strongly, or null; `stamps` oldest first.
fn estimateCycle(stamps: []const u64) ?u64 {
    var vote_buffer: [STREAK_CAPACITY * (STREAK_CAPACITY - 1) / 2]Vote = undefined;
    var vote_count: usize = 0;
    for (stamps, 0..) |first_ms, index| {
        for (stamps[index + 1 ..]) |second_ms| {
            const gap_ms = second_ms -| first_ms;
            if (gap_ms < MIN_CYCLE_MS) continue;
            if (gap_ms > MAX_CYCLE_MS) break;
            const bucket: u32 = @intCast((gap_ms + VOTE_BUCKET_MS / 2) / VOTE_BUCKET_MS);
            for (vote_buffer[0..vote_count]) |*vote| {
                if (vote.bucket == bucket) {
                    vote.pair_count += 1;
                    break;
                }
            } else {
                vote_buffer[vote_count] = .{ .bucket = bucket, .pair_count = 1 };
                vote_count += 1;
            }
        }
    }
    const votes = vote_buffer[0..vote_count];

    var best_pair_count: u32 = 0;
    for (votes) |vote| best_pair_count = @max(best_pair_count, nearbyVotes(votes, vote.bucket).pair_count);
    if (best_pair_count < 2) return null;

    var chosen: ?u32 = null;
    for (votes) |vote| {
        if (nearbyVotes(votes, vote.bucket).pair_count * 10 < best_pair_count * 6) continue;
        if (chosen == null or vote.bucket < chosen.?) chosen = vote.bucket;
    }
    const nearby = nearbyVotes(votes, chosen orelse return null);
    return nearby.weighted_ms / nearby.pair_count;
}

/// Within max(1 s, 6%) of `bucket`, as cycles jitter by a second or so.
fn nearbyVotes(votes: []const Vote, bucket: u32) Nearby {
    const gap_ms = @as(u64, bucket) * VOTE_BUCKET_MS;
    const tolerance_ms = @max(1000, gap_ms * 6 / 100);
    var nearby: Nearby = .{ .pair_count = 0, .weighted_ms = 0 };
    for (votes) |vote| {
        const vote_ms = @as(u64, vote.bucket) * VOTE_BUCKET_MS;
        if (absDiff(vote_ms, gap_ms) > tolerance_ms) continue;
        nearby.pair_count += vote.pair_count;
        nearby.weighted_ms += vote_ms * vote.pair_count;
    }
    return nearby;
}

fn absDiff(first: u64, second: u64) u64 {
    return if (first > second) first - second else second - first;
}

const testing = std.testing;
const VELDSPAR: u64 = 1;
const FULL: Yield = .{ .amount = 110, .ore_hash = VELDSPAR };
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

test "two lasers in step read two of two once the cycle is learned" {
    var lasers: Lasers = .{};
    const next_ms = mineInStep(&lasers, 1_000, 8, 2);
    try testing.expectApproxEqAbs(@as(f64, CYCLE_MS), @as(f64, @floatFromInt(lasers.cycle_ms.?)), 300);
    const counted = lasers.counts(next_ms - CYCLE_MS / 2);
    try testing.expectEqual(2, counted.active_count);
    try testing.expectEqual(2, counted.fitted_count);
}

test "before the cycle is known, the newest burst's size is the count" {
    var lasers: Lasers = .{};
    lasers.addYield(1_000, FULL);
    lasers.addYield(1_200, FULL);
    try testing.expectEqual(2, lasers.counts(2_000).active_count);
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

test "a cycle cut short re-times its laser instead of adding one" {
    var lasers: Lasers = .{};
    const next_ms = mineInStep(&lasers, 1_000, 8, 2);
    lasers.addYield(next_ms - CYCLE_MS / 2, .{ .amount = 50, .ore_hash = VELDSPAR });
    try testing.expectEqual(2, lasers.counts(next_ms - CYCLE_MS / 2 + 1_000).active_count);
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

test "estimateCycle picks the recurring gap, not the offset between two lasers" {
    const stamps = [_]u64{ 0, 3_000, 10_000, 13_000, 20_000, 23_000, 30_000, 33_000 };
    try testing.expectEqual(10_000, estimateCycle(&stamps));
    try testing.expectEqual(null, estimateCycle(&.{ 0, 10_000 }));
}
