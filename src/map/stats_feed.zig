//! Fetches what the Map Panel shows from ESI and EVE-Scout, and alliances' logo colours, on background threads.
const std = @import("std");
const clock = @import("../platform/clock.zig");
const image = @import("../platform/image.zig");
const http_client = @import("../platform/http_client.zig");
const atomic_file = @import("../platform/atomic_file.zig");
const files = @import("../config/files.zig");
const stats = @import("stats.zig");
const holder_colors = @import("holder_colors.zig");
const background = @import("../util/background.zig");
const log = @import("../log.zig");

const LogoColors = holder_colors.LogoColors;
const Snapshot = stats.Snapshot;
const slog = log.Scoped("map");

const ESI_BASE = "https://esi.evetech.net/latest";
const ESI_QUERY = "/?datasource=tranquility";
const EVE_SCOUT_OBSERVATIONS = "https://api.eve-scout.com/v2/public/observations";
const EVE_SCOUT_SIGNATURES = "https://api.eve-scout.com/v2/public/signatures?system_name=";
/// ESI's per-system figures refresh hourly; asked more often so a new hour shows soon after it lands.
const REFRESH_INTERVAL_MS: u64 = 15 * std.time.ms_per_min;
const RETRY_INTERVAL_MS: u64 = 2 * std.time.ms_per_min;
/// /universe/names/ takes at most this many ids.
const MAX_NAMES_REQUESTED = 1000;
const LOGO_URL_FORMAT = "https://images.evetech.net/alliances/{d}/logo?size={d}";
/// Enough pixels to tell a logo's colours apart, at a few KB a logo.
const LOGO_SIZE = 64;
/// No alliance has it, so its logo is the placeholder that every alliance without one gets.
const NO_ALLIANCE_ID = 1;
/// Far past MAX_ALLIANCES' worth of entries.
const MAX_LOGO_COLORS_FILE_SIZE = 64 * 1024;

const SnapshotJob = background.Job(Snapshot, destroyFetchedSnapshot);
const ColorsJob = background.Job(LogoColors, destroyColors);

pub const StatsFeed = struct {
    next_fetch: clock.Ticks = .{},
    job: SnapshotJob = .{},
    /// Started as each snapshot is taken, for the alliances it lists; one run at a time, so only one uses the logo colours' file.
    colors_job: ColorsJob = .{},

    /// Fetches still going free what they fetch.
    pub fn deinit(self: *StatsFeed) void {
        self.job.deinit();
        self.colors_job.deinit();
    }

    /// Per tick while the panel shows: starts a fetch once one is due.
    pub fn poll(self: *StatsFeed, allocator: std.mem.Allocator, now: clock.Ticks) void {
        if (self.job.takeFailure()) self.next_fetch = .{ .ms = now.ms + RETRY_INTERVAL_MS };
        if (now.ms < self.next_fetch.ms or self.job.isBusy()) return;
        self.next_fetch = .{ .ms = now.ms + REFRESH_INTERVAL_MS };
        self.job.start(allocator, fetchThread, .{}) catch |err| {
            slog.err("Failed to fetch map stats: {}", .{err});
        };
    }

    /// The caller owns the result, and frees it with destroySnapshot; starts fetching its alliances' logo colours.
    pub fn take(self: *StatsFeed, allocator: std.mem.Allocator, io: std.Io) ?*Snapshot {
        const snapshot = self.job.take() orelse return null;
        self.startColors(allocator, io, snapshot);
        return snapshot;
    }

    /// The caller owns the result, and frees it with the allocator take was given.
    pub fn takeColors(self: *StatsFeed) ?*LogoColors {
        return self.colors_job.take();
    }

    /// A fetch still going is left to finish; the next snapshot lists the holders again.
    fn startColors(self: *StatsFeed, allocator: std.mem.Allocator, io: std.Io, snapshot: *const Snapshot) void {
        // Without everyone who holds space, a colour could be picked that one of them already has.
        if (!snapshot.has_sovereignty or self.colors_job.isBusy()) return;
        const holder_ids = snapshot.holdersBySize(allocator) catch |err| {
            slog.warn("Failed to list the alliances holding space: {}", .{err});
            return;
        };
        self.colors_job.start(allocator, fetchLogoColors, .{ io, holder_ids }) catch |err| {
            slog.warn("Failed to fetch alliance logo colours: {}", .{err});
            allocator.free(holder_ids);
        };
    }
};

pub fn destroySnapshot(snapshot: *Snapshot) void {
    const allocator = snapshot.allocator;
    snapshot.deinit();
    allocator.destroy(snapshot);
}

fn destroyFetchedSnapshot(_: std.mem.Allocator, snapshot: *Snapshot) void {
    destroySnapshot(snapshot);
}

fn destroyColors(allocator: std.mem.Allocator, colors: *LogoColors) void {
    allocator.destroy(colors);
}

fn fetchThread(run: SnapshotJob.Run) void {
    const snapshot = fetchSnapshot(run.allocator()) catch |err| {
        slog.warn("Failed to fetch map stats: {}", .{err});
        run.fail();
        return;
    };
    run.deliver(snapshot);
}

/// Owns `holder_ids`, the largest first; hands over the cached colours at once, then fetches only logos never looked at, so each is fetched once.
fn fetchLogoColors(run: ColorsJob.Run, io: std.Io, holder_ids: []u32) void {
    const allocator = run.allocator();
    defer allocator.free(holder_ids);
    var colors = readLogoColors(allocator, io);
    if (colors.count > 0) publishColors(run, &colors);
    const missing_count = colors.missingCount(holder_ids);
    if (missing_count == 0) return;
    if (colors.count + missing_count > holder_colors.MAX_ALLIANCES) colors.keepOnly(holder_ids);
    const picked_count = pickColors(allocator, holder_ids, &colors) catch |err| {
        slog.warn("Failed to pick alliances' colours: {}", .{err});
        return;
    };
    if (picked_count == 0) return;
    slog.info("Picked {d} alliance logo colours", .{picked_count});
    saveLogoColors(allocator, io, &colors);
    publishColors(run, &colors);
}

/// Adds the alliances missing from `colors`, and returns how many; one whose logo can't be read is left for the next run.
fn pickColors(allocator: std.mem.Allocator, holder_ids: []const u32, colors: *LogoColors) !usize {
    var session: http_client.Session = try .init();
    defer session.deinit();
    const placeholder = try fetchLogo(&session, allocator, NO_ALLIANCE_ID);
    defer allocator.free(placeholder);

    var picker: holder_colors.Picker = .init(holder_ids, colors);
    var picked_count: usize = 0;
    var logoless_ids: std.ArrayList(u32) = .empty;
    defer logoless_ids.deinit(allocator);
    for (holder_ids) |id| {
        if (holder_colors.isFaction(id) or colors.get(id) != null) continue;
        // Logs its own failure.
        const logo = fetchLogo(&session, allocator, id) catch continue;
        defer allocator.free(logo);
        if (std.mem.eql(u8, logo, placeholder)) {
            try logoless_ids.append(allocator, id);
            continue;
        }
        const hues = decodeHues(allocator, logo) catch |err| {
            slog.warn("Failed to read the logo of alliance {d}: {}", .{ id, err });
            continue;
        };
        colors.put(id, if (hues.count == 0) holder_colors.NO_COLOR else picker.pick(hues.slice()));
        picked_count += 1;
    }
    // Last, as any colour will do for them.
    for (logoless_ids.items) |id| colors.put(id, picker.pick(&.{}));
    return picked_count + logoless_ids.items.len;
}

/// The encoded image, which the caller frees; logs its own failure.
fn fetchLogo(session: *const http_client.Session, allocator: std.mem.Allocator, id: u32) ![]u8 {
    var url_buffer: [96]u8 = undefined;
    const url = std.mem.print(&url_buffer, LOGO_URL_FORMAT, .{ id, LOGO_SIZE }) catch unreachable;
    return session.fetch(allocator, url, .{});
}

fn decodeHues(allocator: std.mem.Allocator, logo: []const u8) !holder_colors.LogoHues {
    var decoded = try image.decodeRgba(allocator, logo);
    defer decoded.deinit(allocator);
    return holder_colors.logoHues(decoded.pixels);
}

/// Empty while there's no file yet, or it can't be read.
fn readLogoColors(allocator: std.mem.Allocator, io: std.Io) LogoColors {
    const json_text = std.Io.Dir.cwd().readFileAlloc(io, files.LOGO_COLORS_FILE, allocator, .limited(MAX_LOGO_COLORS_FILE_SIZE)) catch |err| {
        if (err != error.FileNotFound) slog.warn("Failed to read '{s}', fetching the logos again: {}", .{ files.LOGO_COLORS_FILE, err });
        return .{};
    };
    defer allocator.free(json_text);
    return .parse(allocator, json_text);
}

/// Colours that can't be saved still show; their logos are fetched again next run.
fn saveLogoColors(allocator: std.mem.Allocator, io: std.Io, colors: *const LogoColors) void {
    const json_text = colors.toJson(allocator) catch |err| {
        slog.warn("Failed to save alliance logo colours: {}", .{err});
        return;
    };
    defer allocator.free(json_text);
    atomic_file.write(allocator, io, files.LOGO_COLORS_FILE, json_text) catch return;
}

fn publishColors(run: ColorsJob.Run, colors: *const LogoColors) void {
    const handed = run.allocator().create(LogoColors) catch |err| {
        slog.warn("Failed to pass on alliance logo colours: {}", .{err});
        return;
    };
    handed.* = colors.*;
    run.deliver(handed);
}

/// Keeps what arrived, each reply's failure logged where it happened; an error only when nothing did.
fn fetchSnapshot(allocator: std.mem.Allocator) !*Snapshot {
    var session: http_client.Session = try .init();
    defer session.deinit();

    const snapshot = try allocator.create(Snapshot);
    errdefer allocator.destroy(snapshot);
    snapshot.* = try .init(allocator);
    errdefer snapshot.deinit();

    fetchInto(&session, snapshot, "/universe/system_kills", Snapshot.applyKills);
    fetchInto(&session, snapshot, "/universe/system_jumps", Snapshot.applyJumps);
    fetchInto(&session, snapshot, "/sovereignty/map", Snapshot.applySovereignty);
    fetchInto(&session, snapshot, "/sovereignty/structures", Snapshot.applyHubs);
    fetchInto(&session, snapshot, "/incursions", Snapshot.applyIncursions);
    fetchInto(&session, snapshot, "/sovereignty/campaigns", Snapshot.applyCampaigns);
    fetchInto(&session, snapshot, "/fw/systems", Snapshot.applyWarfare);
    fetchEveScout(&session, snapshot, EVE_SCOUT_OBSERVATIONS, Snapshot.applyStorms, "storms");
    fetchEveScout(&session, snapshot, EVE_SCOUT_SIGNATURES ++ "Thera", Snapshot.applyThera, "Thera connections");
    fetchEveScout(&session, snapshot, EVE_SCOUT_SIGNATURES ++ "Turnur", Snapshot.applyTurnur, "Turnur connections");
    if (!snapshot.hasAnything()) return error.StatsFetchFailed;

    if (snapshot.holder_ids.items.len > 0) fetchHolderNames(&session, snapshot);
    snapshot.fetched_ms = clock.Ticks.now().ms;
    return snapshot;
}

fn fetchInto(session: *const http_client.Session, snapshot: *Snapshot, comptime path: []const u8, comptime apply: fn (*Snapshot, []const u8) anyerror!void) void {
    const allocator = snapshot.allocator;
    // Logs its own failures.
    const body = session.fetch(allocator, ESI_BASE ++ path ++ ESI_QUERY, .{}) catch return;
    defer allocator.free(body);
    apply(snapshot, body) catch |err| {
        slog.warn("Failed to read ESI's '{s}': {}", .{ path, err });
    };
}

/// `what` names the reply in the log.
fn fetchEveScout(session: *const http_client.Session, snapshot: *Snapshot, comptime url: []const u8, comptime apply: fn (*Snapshot, []const u8) anyerror!void, comptime what: []const u8) void {
    const allocator = snapshot.allocator;
    // Logs its own failures.
    const body = session.fetch(allocator, url, .{}) catch return;
    defer allocator.free(body);
    apply(snapshot, body) catch |err| {
        slog.warn("Failed to read EVE-Scout's " ++ what ++ ": {}", .{err});
    };
}

/// Without names the panel only leaves out who holds a system, so a failure isn't one worth retrying.
fn fetchHolderNames(session: *const http_client.Session, snapshot: *Snapshot) void {
    var arena: std.heap.ArenaAllocator = .init(snapshot.allocator);
    defer arena.deinit();
    const ids = snapshot.holder_ids.items;
    const request = stats.namesRequest(arena.allocator(), ids[0..@min(ids.len, MAX_NAMES_REQUESTED)]) catch |err| {
        slog.warn("Failed to ask ESI who holds systems: {}", .{err});
        return;
    };
    // Logs its own failures.
    const body = session.fetch(arena.allocator(), ESI_BASE ++ "/universe/names" ++ ESI_QUERY, .{ .content_type = "application/json", .payload = request }) catch return;
    snapshot.applyNames(body) catch |err| {
        slog.warn("Failed to read who holds systems: {}", .{err});
    };
}
