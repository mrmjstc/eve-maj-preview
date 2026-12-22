//! Refreshing Jita ore prices: fetched on a thread of their own, since the requests take seconds, then handed back to the main thread.
const std = @import("std");
const clock = @import("../platform/clock.zig");
const mailbox_mod = @import("../platform/mailbox.zig");
const config = @import("../config.zig");
const ores = @import("ores.zig");
const esi_prices = @import("esi_prices.zig");
const background = @import("../util/background.zig");
const events = @import("../events.zig");
const log = @import("../log.zig");

const Mailbox = mailbox_mod.Mailbox;
const slog = log.Scoped("ore_prices");

/// Every ore the catalogue lists, which the fetch asks for.
pub const NAMES = blk: {
    var names: [ores.CATALOG.len][]const u8 = undefined;
    for (ores.CATALOG, &names) |entry, *name| name.* = entry.name;
    break :blk names;
};

/// What started a fetch, which decides where its prices go.
pub const Origin = enum {
    /// The Fetch Prices button: the prices go into the configuration window's draft, kept only if the user saves.
    button,
    /// The saved prices went stale: the new ones are saved straight away.
    stale,
};

/// What the main thread does with a result before the configuration window sees it.
pub const Handling = enum {
    /// A button's: its prices go to the window's draft.
    forward,
    /// A refresh: saved, and then mirrored into the window's draft.
    save_then_forward,
    /// A refresh that found no prices.
    drop,
};

/// Waits in `takeAll` until the main thread takes it.
pub const Fetched = struct {
    /// The Fetcher's allocator, which the Fetched itself came from.
    allocator: std.mem.Allocator,
    arena: std.heap.ArenaAllocator,
    origin: Origin,
    /// Borrows from `arena`; empty when the fetch failed.
    prices: []const esi_prices.Price,
    has_failed: bool,
    /// Unix seconds when the fetch finished.
    fetched_at_seconds: i64 = 0,
    /// The next result, linked by the fetches' queue.
    next: ?*Fetched = null,

    pub fn destroy(self: *Fetched) void {
        var arena = self.arena;
        self.allocator.destroy(self);
        arena.deinit();
    }

    /// Logs why a refresh is dropped.
    pub fn handling(self: *const Fetched) Handling {
        return switch (self.origin) {
            .button => .forward,
            .stale => if (self.hasPrices()) .save_then_forward else .drop,
        };
    }

    /// Whether there are prices to save; logs why not.
    fn hasPrices(self: *const Fetched) bool {
        // The fetch's thread logged the failure.
        if (self.has_failed) return false;
        if (self.prices.len == 0) {
            slog.warn("Failed to refresh ore prices: ESI had none of them", .{});
            return false;
        }
        return true;
    }

    /// Into `global` and to disk, only while the chatlog worker, which reads them, is stopped; false once it has logged why it didn't.
    pub fn save(self: *const Fetched, global: *config.Global, io: std.Io) bool {
        self.store(global, io) catch |err| {
            slog.err("Failed to save the refreshed ore prices: {}", .{err});
            return false;
        };
        slog.info("Refreshed {d} of {d} ore price(s)", .{ self.prices.len, NAMES.len });
        return true;
    }

    fn store(self: *const Fetched, global: *config.Global, io: std.Io) !void {
        for (self.prices) |price| try global.setOrePrice(price.name, price.price);
        global.ore_prices_fetched_at_seconds = self.fetched_at_seconds;
        try global.save(io);
    }
};

/// The tick fetchIfStale runs on.
pub const Tick = struct {
    start: clock.Ticks,
    interval_ms: u32,
    has_eve_client: bool,
};

const FetchQueue = background.Queue(Fetched, destroyFetched);

/// Main thread only.
pub const Fetcher = struct {
    /// Thread-safe, as the fetches allocate their results from it.
    allocator: std.mem.Allocator,
    /// At most one fetch at a time.
    fetches: FetchQueue = .{},
    stale_check: ores.PriceCheck = .{},

    pub fn init(allocator: std.mem.Allocator) Fetcher {
        return .{ .allocator = allocator };
    }

    /// A fetch still going frees its result.
    pub fn deinit(self: *Fetcher) void {
        self.fetches.deinit();
    }

    /// The fetches finished since the last call, oldest first through `next`; the caller destroys each.
    pub fn takeAll(self: *Fetcher) ?*Fetched {
        return self.fetches.takeAll();
    }

    pub fn isFetching(self: *const Fetcher) bool {
        return self.fetches.runCount() > 0;
    }

    /// `mailbox` receives ore_prices_fetched with the result; returns false if a fetch is already running or couldn't start.
    pub fn fetch(self: *Fetcher, io: std.Io, origin: Origin, mailbox: Mailbox) bool {
        if (self.isFetching()) return false;
        self.fetches.start(self.allocator, fetchThread, .{ io, origin, mailbox }) catch |err| {
            slog.err("Failed to fetch ore prices: {}", .{err});
            return false;
        };
        return true;
    }

    /// Main thread, each tick: a `stale` fetch once ores.PriceCheck finds the saved prices due.
    pub fn fetchIfStale(self: *Fetcher, io: std.Io, mailbox: Mailbox, global: *const config.Global, tick: Tick) void {
        const fetched_at_seconds = global.ore_prices_fetched_at_seconds;
        const should_fetch = self.stale_check.shouldFetch(.{
            .has_eve_client = tick.has_eve_client,
            .tick_start = tick.start,
            .tick_interval_ms = tick.interval_ms,
            .max_age_seconds = global.ore_price_refresh.maxAgeSeconds(),
            .fetched_at_seconds = fetched_at_seconds,
            .now_seconds = std.Io.Timestamp.now(io, .real).toSeconds(),
        });
        if (!should_fetch) return;
        if (self.fetch(io, .stale, mailbox)) {
            slog.info("Refreshing ore prices last fetched at {d}", .{fetched_at_seconds});
        }
    }
};

fn destroyFetched(_: std.mem.Allocator, fetched: *Fetched) void {
    fetched.destroy();
}

fn fetchThread(run: FetchQueue.Run, io: std.Io, origin: Origin, mailbox: Mailbox) void {
    const allocator = run.allocator();
    const fetched = allocator.create(Fetched) catch |err| {
        slog.err("Failed to fetch ore prices: {}", .{err});
        return;
    };
    fetched.* = .{ .allocator = allocator, .arena = .init(allocator), .origin = origin, .prices = &.{}, .has_failed = false };
    if (esi_prices.fetchOrePrices(allocator, fetched.arena.allocator(), io, &NAMES)) |prices| {
        fetched.prices = prices.items;
    } else |err| {
        slog.err("Failed to fetch ore prices: {}", .{err});
        fetched.has_failed = true;
    }
    fetched.fetched_at_seconds = std.Io.Timestamp.now(io, .real).toSeconds();
    run.push(fetched);
    events.AppEvent.post(.ore_prices_fetched, mailbox) catch |err| {
        slog.err("Failed to pass on the fetched ore prices, they wait for the next fetch: {}", .{err});
    };
}
