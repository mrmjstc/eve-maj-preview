//! Fetching Jita ore prices on a thread of its own, since the requests take seconds; the result comes back to the main thread as a message.
const std = @import("std");
const win32 = @import("../platform/win32.zig");
const ores = @import("ores.zig");
const esi_prices = @import("esi_prices.zig");
const detached = @import("../util/detached.zig");
const handoff = @import("../util/handoff.zig");
const messages = @import("../messages.zig");
const log = @import("../log.zig");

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
    /// The next result, linked by handoff.Stack.
    next: ?*Fetched = null,

    pub fn deinit(self: *Fetched) void {
        var arena = self.arena;
        self.allocator.destroy(self);
        arena.deinit();
    }
};

pub const Fetcher = struct {
    /// Read by the fetch's thread too.
    allocator: std.mem.Allocator,
    /// Set while a fetch runs, so no second one starts alongside it; the main thread sets it and the fetch's thread clears it.
    is_busy: std.atomic.Value(bool) = .init(false),
    /// Pushed by the fetch's thread, taken by the main thread.
    results: handoff.Stack(Fetched) = .{},

    pub fn init(allocator: std.mem.Allocator) Fetcher {
        return .{ .allocator = allocator };
    }

    /// Frees results nobody took; only once the fetch's thread has finished.
    pub fn deinit(self: *Fetcher) void {
        var next = self.takeAll();
        while (next) |fetched| {
            next = fetched.next;
            fetched.deinit();
        }
    }

    /// Main thread: the fetches finished since the last call, oldest first through `next`; the caller deinits each.
    pub fn takeAll(self: *Fetcher) ?*Fetched {
        return self.results.takeAll();
    }

    pub fn isFetching(self: *const Fetcher) bool {
        return self.is_busy.load(.acquire);
    }

    /// `timer_hwnd` receives WM_ORE_PRICES_FETCHED with the result; returns false if a fetch is already running or couldn't start.
    pub fn fetch(self: *Fetcher, io: std.Io, origin: Origin, timer_hwnd: win32.HWND) bool {
        if (self.is_busy.swap(true, .acq_rel)) return false;
        detached.spawn(fetchThread, .{ self, io, origin, timer_hwnd }) catch |err| {
            slog.err("Failed to fetch ore prices: {}", .{err});
            self.is_busy.store(false, .release);
            return false;
        };
        return true;
    }

    /// The fetch's thread; touches nothing of the main thread's but the allocator, the results and the posted message.
    fn fetchThread(self: *Fetcher, io: std.Io, origin: Origin, timer_hwnd: win32.HWND) void {
        defer self.is_busy.store(false, .release);
        const fetched = self.allocator.create(Fetched) catch |err| {
            slog.err("Failed to fetch ore prices: {}", .{err});
            return;
        };
        fetched.* = .{ .allocator = self.allocator, .arena = .init(self.allocator), .origin = origin, .prices = &.{}, .has_failed = false };
        if (esi_prices.fetchOrePrices(self.allocator, fetched.arena.allocator(), io, &NAMES)) |prices| {
            fetched.prices = prices.items;
        } else |err| {
            slog.err("Failed to fetch ore prices: {}", .{err});
            fetched.has_failed = true;
        }
        fetched.fetched_at_seconds = std.Io.Timestamp.now(io, .real).toSeconds();
        self.results.push(fetched);
        if (!win32.toBool(win32.PostMessageA(timer_hwnd, messages.WM_ORE_PRICES_FETCHED, 0, 0))) {
            slog.err("Failed to pass on the fetched ore prices, they wait for the next fetch: error {d}", .{win32.GetLastError()});
        }
    }
};
