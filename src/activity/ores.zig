//! The ores, ice and gases mining yields are rated by: their volumes, a snapshot of their prices, and when it is refreshed; no I/O.
const std = @import("std");
const clock = @import("../platform/clock.zig");
const schedule = @import("../util/schedule.zig");

/// How often the saved prices' age is checked; also how soon a failed refresh is tried again.
const PRICE_CHECK_INTERVAL_MS: u64 = std.time.ms_per_hour;

/// In the order the General tab's price table lists them.
pub const Category = enum { ore, ice, moons, gas };

/// One mined material; built in, never saved.
pub const Ore = struct {
    name: []const u8,
    category: Category,
    volume_m3: f64,
    price: f64,
};

/// The prices are a Jita snapshot that drifts; a price fetch overrides them.
pub const CATALOG = [_]Ore{
    .{ .name = "Veldspar", .category = .ore, .volume_m3 = 0.10, .price = 11.53 },
    .{ .name = "Mordunium", .category = .ore, .volume_m3 = 0.10, .price = 12.83 },
    .{ .name = "Scordite", .category = .ore, .volume_m3 = 0.15, .price = 22.05 },
    .{ .name = "Pyroxeres", .category = .ore, .volume_m3 = 0.30, .price = 32 },
    .{ .name = "Plagioclase", .category = .ore, .volume_m3 = 0.35, .price = 33.4 },
    .{ .name = "Omber", .category = .ore, .volume_m3 = 0.60, .price = 112.5 },
    .{ .name = "Ytirium", .category = .ore, .volume_m3 = 0.60, .price = 350.9 },
    .{ .name = "Griemeer", .category = .ore, .volume_m3 = 0.80, .price = 111.1 },
    .{ .name = "Kernite", .category = .ore, .volume_m3 = 1.20, .price = 207 },
    .{ .name = "Kylixium", .category = .ore, .volume_m3 = 1.20, .price = 252.5 },
    .{ .name = "Jaspet", .category = .ore, .volume_m3 = 2.00, .price = 374.5 },
    .{ .name = "Hedbergite", .category = .ore, .volume_m3 = 3.00, .price = 627.6 },
    .{ .name = "Hemorphite", .category = .ore, .volume_m3 = 3.00, .price = 808.9 },
    .{ .name = "Talassonite", .category = .ore, .volume_m3 = 3.00, .price = 8421 },
    .{ .name = "Nocxite", .category = .ore, .volume_m3 = 4.00, .price = 605.3 },
    .{ .name = "Gneiss", .category = .ore, .volume_m3 = 5.00, .price = 2100 },
    .{ .name = "Hezorime", .category = .ore, .volume_m3 = 5.00, .price = 957.1 },
    .{ .name = "Rakovene", .category = .ore, .volume_m3 = 5.00, .price = 7520 },
    .{ .name = "Ueganite", .category = .ore, .volume_m3 = 5.00, .price = 900 },
    .{ .name = "Bezdnacine", .category = .ore, .volume_m3 = 8.00, .price = 9220 },
    .{ .name = "Dark Ochre", .category = .ore, .volume_m3 = 8.00, .price = 4200 },

    .{ .name = "Bitumens", .category = .moons, .volume_m3 = 10.00, .price = 1164 },
    .{ .name = "Coesite", .category = .moons, .volume_m3 = 10.00, .price = 0 },
    .{ .name = "Sylvite", .category = .moons, .volume_m3 = 10.00, .price = 801 },
    .{ .name = "Cobaltite", .category = .moons, .volume_m3 = 10.00, .price = 285.8 },
    .{ .name = "Euxenite", .category = .moons, .volume_m3 = 10.00, .price = 900.6 },
    .{ .name = "Scheelite", .category = .moons, .volume_m3 = 10.00, .price = 253.1 },
    .{ .name = "Titanite", .category = .moons, .volume_m3 = 10.00, .price = 211.1 },
    .{ .name = "Chromite", .category = .moons, .volume_m3 = 10.00, .price = 1611 },
    .{ .name = "Otavite", .category = .moons, .volume_m3 = 10.00, .price = 1439 },
    .{ .name = "Sperrylite", .category = .moons, .volume_m3 = 10.00, .price = 1548 },
    .{ .name = "Vanadinite", .category = .moons, .volume_m3 = 10.00, .price = 634.6 },
    .{ .name = "Carnotite", .category = .moons, .volume_m3 = 10.00, .price = 4706 },
    .{ .name = "Cinnabar", .category = .moons, .volume_m3 = 10.00, .price = 600.3 },
    .{ .name = "Pollucite", .category = .moons, .volume_m3 = 10.00, .price = 1644 },
    .{ .name = "Zircon", .category = .moons, .volume_m3 = 10.00, .price = 439.7 },
    .{ .name = "Monazite", .category = .moons, .volume_m3 = 10.00, .price = 9800 },
    .{ .name = "Loparite", .category = .moons, .volume_m3 = 10.00, .price = 8060 },
    .{ .name = "Xenotime", .category = .moons, .volume_m3 = 10.00, .price = 8166 },
    .{ .name = "Ytterbite", .category = .moons, .volume_m3 = 10.00, .price = 4728 },
    .{ .name = "Zeolites", .category = .moons, .volume_m3 = 10.00, .price = 1360 },
    .{ .name = "Arkonor", .category = .ore, .volume_m3 = 16.00, .price = 4264 },
    .{ .name = "Bistot", .category = .ore, .volume_m3 = 16.00, .price = 3613 },
    .{ .name = "Crokite", .category = .ore, .volume_m3 = 16.00, .price = 5300 },
    .{ .name = "Ducinium", .category = .ore, .volume_m3 = 16.00, .price = 3629 },
    .{ .name = "Eifyrium", .category = .ore, .volume_m3 = 16.00, .price = 2889 },
    .{ .name = "Spodumain", .category = .ore, .volume_m3 = 16.00, .price = 8507 },
    .{ .name = "Mercoxit", .category = .ore, .volume_m3 = 40.00, .price = 18460 },
    .{ .name = "Prismaticite", .category = .ore, .volume_m3 = 40.00, .price = 18740 },

    .{ .name = "Fullerite-C50", .category = .gas, .volume_m3 = 1.00, .price = 4707 },
    .{ .name = "Fullerite-C60", .category = .gas, .volume_m3 = 1.00, .price = 4683 },
    .{ .name = "Fullerite-C70", .category = .gas, .volume_m3 = 1.00, .price = 8211 },
    .{ .name = "Fullerite-C28", .category = .gas, .volume_m3 = 2.00, .price = 13100 },
    .{ .name = "Fullerite-C72", .category = .gas, .volume_m3 = 2.00, .price = 6990 },
    .{ .name = "Fullerite-C84", .category = .gas, .volume_m3 = 2.00, .price = 9896 },
    .{ .name = "Fullerite-C32", .category = .gas, .volume_m3 = 5.00, .price = 20000 },
    .{ .name = "Fullerite-C320", .category = .gas, .volume_m3 = 5.00, .price = 32400 },
    .{ .name = "Fullerite-C540", .category = .gas, .volume_m3 = 10.00, .price = 47410 },
    .{ .name = "Amber Cytoserocin", .category = .gas, .volume_m3 = 10.00, .price = 30600 },
    .{ .name = "Azure Cytoserocin", .category = .gas, .volume_m3 = 10.00, .price = 19150 },
    .{ .name = "Celadon Cytoserocin", .category = .gas, .volume_m3 = 10.00, .price = 26130 },
    .{ .name = "Golden Cytoserocin", .category = .gas, .volume_m3 = 10.00, .price = 36220 },
    .{ .name = "Lime Cytoserocin", .category = .gas, .volume_m3 = 10.00, .price = 31100 },
    .{ .name = "Malachite Cytoserocin", .category = .gas, .volume_m3 = 10.00, .price = 133300 },
    .{ .name = "Vermillion Cytoserocin", .category = .gas, .volume_m3 = 10.00, .price = 25120 },
    .{ .name = "Viridian Cytoserocin", .category = .gas, .volume_m3 = 10.00, .price = 51080 },
    .{ .name = "Amber Mykoserocin", .category = .gas, .volume_m3 = 10.00, .price = 95230 },
    .{ .name = "Azure Mykoserocin", .category = .gas, .volume_m3 = 10.00, .price = 48370 },
    .{ .name = "Celadon Mykoserocin", .category = .gas, .volume_m3 = 10.00, .price = 83500 },
    .{ .name = "Golden Mykoserocin", .category = .gas, .volume_m3 = 10.00, .price = 97940 },
    .{ .name = "Lime Mykoserocin", .category = .gas, .volume_m3 = 10.00, .price = 77980 },
    .{ .name = "Malachite Mykoserocin", .category = .gas, .volume_m3 = 10.00, .price = 88850 },
    .{ .name = "Vermillion Mykoserocin", .category = .gas, .volume_m3 = 10.00, .price = 77970 },
    .{ .name = "Viridian Mykoserocin", .category = .gas, .volume_m3 = 10.00, .price = 91090 },

    .{ .name = "Clear Icicle", .category = .ice, .volume_m3 = 1000.00, .price = 234300 },
    .{ .name = "Blue Ice", .category = .ice, .volume_m3 = 1000.00, .price = 187200 },
    .{ .name = "Glacial Mass", .category = .ice, .volume_m3 = 1000.00, .price = 170800 },
    .{ .name = "White Glaze", .category = .ice, .volume_m3 = 1000.00, .price = 196600 },
    .{ .name = "Dark Glitter", .category = .ice, .volume_m3 = 1000.00, .price = 332000 },
    .{ .name = "Gelidus", .category = .ice, .volume_m3 = 1000.00, .price = 350100 },
    .{ .name = "Krystallos", .category = .ice, .volume_m3 = 1000.00, .price = 592500 },
    .{ .name = "Glare Crust", .category = .ice, .volume_m3 = 1000.00, .price = 220200 },
};

/// Decides when stale prices are fetched: checked hourly, and only with no EVE client open, so a fetch never competes with the game.
pub const PriceCheck = struct {
    /// Null until the first check, so the first tick with no client open checks at once.
    last_check: ?clock.Ticks = null,

    pub const Inputs = struct {
        has_eve_client: bool,
        tick_start: clock.Ticks,
        tick_interval_ms: u32,
        /// Null when the prices are never refreshed.
        max_age_seconds: ?i64,
        fetched_at_seconds: i64,
        now_seconds: i64,
    };

    /// Whether to fetch now; a due check is used up whatever it finds.
    pub fn shouldFetch(self: *PriceCheck, inputs: Inputs) bool {
        // Before the hourly gate, so prices gone stale meanwhile are fetched as soon as the last client closes.
        if (inputs.has_eve_client) return false;
        if (self.last_check) |last_check| {
            if (!schedule.isDue(inputs.tick_start.elapsedSince(last_check), PRICE_CHECK_INTERVAL_MS, inputs.tick_interval_ms)) return false;
        }
        self.last_check = inputs.tick_start;
        const max_age_seconds = inputs.max_age_seconds orelse return false;
        return arePricesStale(inputs.fetched_at_seconds, inputs.now_seconds, max_age_seconds);
    }
};

/// Per unit; an exact name beats a grade variant.
pub fn volume(name: []const u8) ?f64 {
    for ([_]bool{ true, false }) |is_exact| {
        if (find(&CATALOG, name, is_exact)) |ore| return ore.volume_m3;
    }
    return null;
}

/// An exact name beats a grade variant; within each, a saved price beats the catalogue's snapshot.
/// `saved`: a slice of anything with `name` and `price`, e.g. Global.ore_table's items.
pub fn price(saved: anytype, name: []const u8) ?f64 {
    for ([_]bool{ true, false }) |is_exact| {
        if (find(saved, name, is_exact)) |entry| return entry.price;
        if (find(&CATALOG, name, is_exact)) |entry| return entry.price;
    }
    return null;
}

/// Never-fetched prices count as stale, since the catalogue's snapshot is older still, and so does a fetch dated in the future by a wrong clock.
pub fn arePricesStale(fetched_at_seconds: i64, now_seconds: i64, max_age_seconds: i64) bool {
    if (fetched_at_seconds <= 0 or fetched_at_seconds > now_seconds) return true;
    return now_seconds - fetched_at_seconds >= max_age_seconds;
}

/// `entries` is a slice of anything with a `name` field; unless `is_exact`, a grade variant of the name matches too.
pub fn find(entries: anytype, name: []const u8, is_exact: bool) ?@TypeOf(entries[0]) {
    for (entries) |entry| {
        const is_match = if (is_exact) std.mem.eql(u8, entry.name, name) else isGradeVariant(name, entry.name);
        if (is_match) return entry;
    }
    return null;
}

/// True if `name` is `base` with a quality word before or after it, e.g. "Shining Loparite" or "Nocxite II-Grade".
fn isGradeVariant(name: []const u8, base: []const u8) bool {
    if (base.len == 0 or base.len >= name.len) return false;
    var search_start: usize = 0;
    while (std.mem.findPos(u8, name, search_start, base)) |match_index| {
        const starts_word = match_index == 0 or name[match_index - 1] == ' ';
        const after_index = match_index + base.len;
        const ends_word = after_index == name.len or name[after_index] == ' ';
        if (starts_word and ends_word) return true;
        search_start = match_index + 1;
    }
    return false;
}

const testing = std.testing;

test "isGradeVariant matches the base ore name as a whole word" {
    try testing.expect(isGradeVariant("Shining Loparite", "Loparite"));
    try testing.expect(isGradeVariant("Nocxite II-Grade", "Nocxite"));
    try testing.expect(!isGradeVariant("Loparite", "Loparite"));
    try testing.expect(!isGradeVariant("Veldspars", "Veldspar"));
    try testing.expect(!isGradeVariant("Dense Veldspar", ""));
}

test "a grade variant has its base ore's volume, and an unknown name none" {
    try testing.expectEqual(0.10, volume("Veldspar"));
    try testing.expectEqual(0.10, volume("Veldspar II-Grade"));
    try testing.expectEqual(null, volume("Not An Ore"));
}

test "a saved price beats the catalogue's, and an exact name beats a grade variant" {
    const Saved = struct { name: []const u8, price: f64 };
    const saved = [_]Saved{.{ .name = "Veldspar", .price = 20 }};
    try testing.expectEqual(20, price(&saved, "Veldspar"));
    try testing.expectEqual(20, price(&saved, "Dense Veldspar"));
    const none: []const Saved = &.{};
    try testing.expectEqual(11.53, price(none, "Veldspar"));
    try testing.expectEqual(null, price(&saved, "Unobtainium"));
}

test "prices go stale at their max age, or at once if never fetched or dated in the future" {
    const fetched_at = 1_700_000_000;
    const max_age = std.time.s_per_week;
    try testing.expect(!arePricesStale(fetched_at, fetched_at + max_age - 1, max_age));
    try testing.expect(arePricesStale(fetched_at, fetched_at + max_age, max_age));
    try testing.expect(arePricesStale(0, fetched_at, max_age));
    try testing.expect(arePricesStale(fetched_at + 60, fetched_at, max_age));
}

test "an open client defers the price check without using it up" {
    var check: PriceCheck = .{};
    var inputs: PriceCheck.Inputs = .{ .has_eve_client = true, .tick_start = .{ .ms = 5000 }, .tick_interval_ms = 1000, .max_age_seconds = std.time.s_per_day, .fetched_at_seconds = 0, .now_seconds = 1_700_000_000 };
    try testing.expect(!check.shouldFetch(inputs));
    inputs.has_eve_client = false;
    inputs.tick_start.ms += 1000;
    try testing.expect(check.shouldFetch(inputs));
}

test "a check that finds fresh prices waits an hour before the next" {
    const fetched_at = 1_700_000_000;
    var check: PriceCheck = .{};
    var inputs: PriceCheck.Inputs = .{ .has_eve_client = false, .tick_start = .{ .ms = 5000 }, .tick_interval_ms = 1000, .max_age_seconds = std.time.s_per_day, .fetched_at_seconds = fetched_at, .now_seconds = fetched_at + 60 };
    try testing.expect(!check.shouldFetch(inputs));
    inputs.now_seconds = fetched_at + std.time.s_per_day;
    inputs.tick_start.ms += PRICE_CHECK_INTERVAL_MS - 1000;
    try testing.expect(!check.shouldFetch(inputs));
    inputs.tick_start.ms += 1000;
    try testing.expect(check.shouldFetch(inputs));
}

test "prices set never to refresh are never fetched" {
    var check: PriceCheck = .{};
    try testing.expect(!check.shouldFetch(.{ .has_eve_client = false, .tick_start = .{ .ms = 5000 }, .tick_interval_ms = 1000, .max_age_seconds = null, .fetched_at_seconds = 0, .now_seconds = 1_700_000_000 }));
}

test "the first check runs at once, even soon after the machine started" {
    var check: PriceCheck = .{};
    try testing.expect(check.shouldFetch(.{ .has_eve_client = false, .tick_start = .{ .ms = 5000 }, .tick_interval_ms = 1000, .max_age_seconds = std.time.s_per_day, .fetched_at_seconds = 0, .now_seconds = 1_700_000_000 }));
}
