//! Each tracked client's record, kept in step with Scout's windows and outliving any thumbnail set; main thread only.
const std = @import("std");
const clock = @import("../platform/clock.zig");
const window_id = @import("../platform/window_id.zig");
const config_mod = @import("../config.zig");
const activity = @import("../config/activity.zig");
const auto_colors_mod = @import("auto_colors.zig");
const scout = @import("scout.zig");
const name_book = @import("name_book.zig");
const stragglers = @import("../travel/stragglers.zig");
const stack = @import("../notifications/stack.zig");
const stats_mod = @import("../activity/stats.zig");
const universe = @import("../map/universe.zig");
const log = @import("../log.zig");

const Config = config_mod.Config;
const EveWindow = scout.EveWindow;
const NameBook = name_book.NameBook;
const NotificationStack = stack.NotificationStack;
const ActivityStats = stats_mod.ActivityStats;
const Rates = stats_mod.Rates;
const Surface = activity.Surface;
const WindowId = window_id.WindowId;
const slog = log.Scoped("roster");

const NO_ALERTS: NotificationStack = .{};
const NO_STATS: ActivityStats = .{};

/// A client's alerts and activity readings for a view to draw, empty for an untracked window; don't hold it across a sync.
pub const Readings = struct {
    alerts: *const NotificationStack = &NO_ALERTS,
    stats: *const ActivityStats = &NO_STATS,
    /// Zero at the login screen.
    logged_in_at: clock.Ticks = .{},

    /// Null at the login screen.
    pub fn sessionMinutes(self: Readings, now: clock.Ticks) ?u64 {
        if (self.logged_in_at.isZero()) return null;
        return now.elapsedSince(self.logged_in_at) / std.time.ms_per_min;
    }
};

/// What the last sync did to a client.
pub const SyncChange = enum { none, joined, logged_in };

/// Which clients Roster.refreshConfig reads the profile for.
pub const Refresh = enum {
    /// After the profile changes.
    all,
    /// Only those added or renamed since the last refresh.
    stale,
};

pub const Client = struct {
    window: WindowId,
    is_eve_client: bool,
    /// Owned; Roster frees it on rename and removal.
    character_name: []const u8,
    /// Mirrors EveWindow.logged_in_at, which Scout alone writes; zero at the login screen.
    logged_in_at: clock.Ticks,
    /// Owned, or empty while unknown; only Roster writes it.
    system_name: []const u8 = "",
    /// system_name on the map, found once as it changes; null while unknown or for a system without gates.
    system: ?universe.SystemIndex = null,
    /// YYYYMMDD*1000000+HHMMSS of the event that set system_name; 0 if unreadable, which always applies.
    system_name_event_timestamp: u64 = 0,
    travel: stragglers.LeftBehindState = .{},
    /// The alerts on screen, and each type's throttle; written by notifications/dispatch and Roster.
    notifications: NotificationStack = .{},
    /// When control/activation.zig last brought it forward; "suppress when clicked" counts from it.
    last_click_time: clock.Ticks = .{},
    /// What the activity trackers last pushed for its thumbnail; only Roster writes it.
    stats: ActivityStats = .{},
    /// The same rates by the client list's own settings; only Roster writes it.
    list_rates: Rates = .{},
    /// Catches a minimize or restore with no focus change; refreshMinimized keeps it current.
    was_minimized: bool = false,
    /// When auto-minimize's delay counts from: joining, a profile switch, or the last tick it was active or minimized, whichever is latest.
    inactive_since: clock.Ticks,
    /// When auto-minimize last asked it to minimize, which its own thread does later; only AutoMinimizer.check writes it.
    minimize_requested_at: ?clock.Ticks = null,
    /// Owned; the character's stand-in while names are hidden, else the profile's display name, else a copy of character_name.
    display_name: []const u8 = "",
    /// For the panels; null at the login screen, or with no colour of the character's own and unique colours off.
    character_color: ?u32 = null,
    is_excluded_from_minimize: bool = false,
    /// Whether Roster.names has character_name; until it does, each sync tries to number it.
    is_numbered: bool = false,
    /// From joining or a rename until refreshConfig reads the profile for the new name.
    is_config_stale: bool = true,
    /// What the last sync did to it, for App to act on before the next.
    last_sync: SyncChange = .none,
    /// Bumped whenever something a view shows changes, so views redraw by comparing it.
    revision: u32 = 0,
};

pub const Roster = struct {
    allocator: std.mem.Allocator,
    /// Searched linearly: there are only ever a few dozen.
    clients: std.ArrayList(Client),
    /// The foreground window, a client's or not, as App last saw it; only setActive writes it.
    active: ?WindowId = null,
    /// The EVE client last seen in the foreground, kept while another window is there; it may have closed since.
    last_client: ?WindowId = null,
    /// Every character the clients and profiles named this run, numbered even while names show, so hiding them renumbers nothing.
    names: NameBook = .{},
    /// Whether the running profile shows `names`' stand-ins; kept by control/restart.zig, which points each new profile at them.
    is_hiding_names: bool = false,

    pub fn init(allocator: std.mem.Allocator) Roster {
        return .{ .allocator = allocator, .clients = .empty };
    }

    pub fn deinit(self: *Roster) void {
        for (self.clients.items) |*client| self.freeClient(client);
        self.clients.deinit(self.allocator);
        self.names.deinit(self.allocator);
    }

    /// Mirrors `windows`, adding, renaming and dropping clients; the only place clients come or go, so don't hold a *Client across it.
    pub fn sync(self: *Roster, windows: []const EveWindow) void {
        for (self.clients.items) |*client| client.last_sync = .none;
        self.dropMissing(windows);
        for (windows) |*window| {
            const index = self.indexOf(window.window) orelse {
                self.add(window);
                continue;
            };
            const client = &self.clients.items[index];
            if (!std.mem.eql(u8, client.character_name, window.character_name)) self.rename(client, window.character_name);
            if (client.logged_in_at.ms != window.logged_in_at.ms) {
                client.logged_in_at = window.logged_in_at;
                client.revision +%= 1;
            }
        }
        for (self.clients.items) |*client| {
            if (client.is_numbered or !client.is_eve_client or scout.isGenericCharacterName(client.character_name)) continue;
            self.numberName(client.character_name);
            client.is_numbered = self.names.labelFor(client.character_name) != null;
        }
    }

    pub fn byWindow(self: *const Roster, window: WindowId) ?*const Client {
        return &self.clients.items[self.indexOf(window) orelse return null];
    }

    /// For notifications/dispatch, which shows alerts on the client; don't hold it across a sync.
    pub fn mutableByWindow(self: *Roster, window: WindowId) ?*Client {
        return &self.clients.items[self.indexOf(window) orelse return null];
    }

    pub fn readingsOf(self: *const Roster, window: WindowId) Readings {
        const client = self.byWindow(window) orelse return .{};
        return .{ .alerts = &client.notifications, .stats = &client.stats, .logged_in_at = client.logged_in_at };
    }

    /// The first client with this name, which a window filter's windows and logged-out clients share.
    pub fn byName(self: *const Roster, name: []const u8) ?*const Client {
        for (self.clients.items) |*client| {
            if (std.mem.eql(u8, client.character_name, name)) return client;
        }
        return null;
    }

    pub fn contains(self: *const Roster, window: WindowId) bool {
        return self.indexOf(window) != null;
    }

    /// Empty before any client had focus, and once that client has closed.
    pub fn lastCharacterName(self: *const Roster) []const u8 {
        const client = self.byWindow(self.last_client orelse return "") orelse return "";
        return client.character_name;
    }

    /// Whether there's a second client to switch to, at the login screen or not; a window filter's windows count.
    pub fn hasSeveralClients(self: *const Roster) bool {
        return self.clients.items.len > 1;
    }

    /// Whether `window` is a tracked EVE client, not a window filter's window.
    pub fn isEveClient(self: *const Roster, window: WindowId) bool {
        const index = self.indexOf(window) orelse return false;
        return self.clients.items[index].is_eve_client;
    }

    /// `jumped_at_ms` is null unless the client jumped; an update older than the one shown is skipped.
    pub fn updateSystem(self: *Roster, window: WindowId, system_name: []const u8, event_timestamp: u64, jumped_at_ms: ?u64) !void {
        const index = self.indexOf(window) orelse {
            slog.debug("No client for window 0x{x} to put in {s}", .{ window.toInt(), system_name });
            return;
        };
        const client = &self.clients.items[index];
        if (event_timestamp != 0 and event_timestamp < client.system_name_event_timestamp) {
            slog.debug("Ignoring stale system update for {s}: {s} (event_timestamp={} < current={})", .{ client.character_name, system_name, event_timestamp, client.system_name_event_timestamp });
            return;
        }

        const copy = try self.allocator.dupe(u8, system_name);
        self.allocator.free(client.system_name);
        client.system_name = copy;
        client.system = universe.findSystem(copy);
        client.system_name_event_timestamp = event_timestamp;
        if (jumped_at_ms) |now_ms| client.travel.recordJump(now_ms);
        client.revision +%= 1;
        slog.debug("Updated system for {s}: {s}", .{ client.character_name, system_name });
    }

    /// A client whose display name can't be copied stays stale, for the next refresh to retry.
    pub fn refreshConfig(self: *Roster, config: *const Config, auto_colors: *auto_colors_mod.Store, refresh: Refresh) void {
        // Characters that may not be running, which drag outlines name.
        if (refresh == .all) {
            for (config.characters.items) |character| self.numberName(character.name);
            for (config.hotkey_groups.items) |group| {
                for (group.characters.items) |name| self.numberName(name);
            }
        }
        for (self.clients.items) |*client| {
            if (refresh == .stale and !client.is_config_stale) continue;
            self.refreshClientConfig(client, config, auto_colors);
        }
    }

    /// `setter` is a Rates setter, which returns whether a value changed.
    pub fn updateRates(self: *Roster, window: WindowId, surface: Surface, comptime setter: anytype, args: anytype) void {
        const client = self.mutableByWindow(window) orelse return;
        const rates = switch (surface) {
            .thumbnails => &client.stats.rates,
            .client_list => &client.list_rates,
        };
        if (@call(.auto, setter, .{rates} ++ args)) client.revision +%= 1;
    }

    /// `setter` is an ActivityStats setter, which returns whether a value changed.
    pub fn updateStats(self: *Roster, window: WindowId, comptime setter: anytype, args: anytype) void {
        const client = self.mutableByWindow(window) orelse return;
        if (@call(.auto, setter, .{&client.stats} ++ args)) client.revision +%= 1;
    }

    /// Per tick; skips `dragged`, whose thumbnail is being dragged, as its window's state is in flux.
    pub fn refreshMinimized(self: *Roster, dragged: ?WindowId) void {
        for (self.clients.items) |*client| {
            if (client.window == dragged) continue;
            const is_minimized = client.window.isMinimized();
            if (is_minimized == client.was_minimized) continue;
            client.was_minimized = is_minimized;
            client.revision +%= 1;
        }
    }

    /// On a profile switch, so the new profile's delay starts from now, as AutoMinimizer.reset expects.
    pub fn restartMinimizeDelays(self: *Roster, now: clock.Ticks) void {
        for (self.clients.items) |*client| client.inactive_since = now;
    }

    /// For a change views draw that the roster doesn't hold, such as a cycle exclusion, which goes by name.
    pub fn bumpByName(self: *Roster, character_name: []const u8) void {
        for (self.clients.items) |*client| {
            if (std.mem.eql(u8, client.character_name, character_name)) client.revision +%= 1;
        }
    }

    pub fn setActive(self: *Roster, window: ?WindowId) void {
        self.active = window;
        const focused = window orelse return;
        if (self.isEveClient(focused)) self.last_client = focused;
    }

    /// After control/activation.zig brings `window` forward: dismisses the alerts a click clears.
    pub fn recordClick(self: *Roster, window: WindowId, now: clock.Ticks) void {
        const client = self.mutableByWindow(window) orelse return;
        client.last_click_time = now;
        if (client.notifications.dismissClickSuppressed(self.allocator)) client.revision +%= 1;
    }

    /// Per tick; a flashing alert bumps the revision every tick, so both its phases and its steady end get drawn.
    pub fn expireAlerts(self: *Roster, now: clock.Ticks) void {
        for (self.clients.items) |*client| {
            const expired = client.notifications.expire(self.allocator, now);
            const flash_changed = client.notifications.followFlash(now);
            if (expired or flash_changed) client.revision +%= 1;
        }
    }

    /// Whether an alert flashes or expires within `window_ms`, which only a tick draws.
    pub fn hasAlertChangeWithin(self: *const Roster, now: clock.Ticks, window_ms: u64) bool {
        for (self.clients.items) |*client| {
            if (client.notifications.changesWithin(now, window_ms)) return true;
        }
        return false;
    }

    /// On a profile switch, since alerts carry the old profile's colours and durations, or as names start to be hidden; their throttle goes too.
    pub fn clearAlerts(self: *Roster) void {
        for (self.clients.items) |*client| {
            client.notifications.deinit(self.allocator);
            // Kept rising, as a thumbnail's render cache compares it.
            client.notifications = .{ .revision = client.notifications.revision +% 1 };
            client.revision +%= 1;
        }
    }

    /// Once log monitoring is off, so a stale system, rate or log alert doesn't stay shown.
    pub fn clearLogReadings(self: *Roster) void {
        for (self.clients.items) |*client| {
            self.clearSystem(client);
            if (client.notifications.dismissLogDriven(self.allocator)) client.revision +%= 1;
            if (client.stats.rates.clear()) client.revision +%= 1;
            if (client.list_rates.clear()) client.revision +%= 1;
        }
    }

    /// Also for a character met outside the clients and profiles, as on the Eve Stars account; failing is an error, as the name then shows while hidden.
    pub fn numberName(self: *Roster, name: []const u8) void {
        self.names.add(self.allocator, name) catch |err| {
            slog.err("Failed to number '{s}' for Hide Character Names: {}", .{ name, err });
        };
    }

    fn indexOf(self: *const Roster, window: WindowId) ?usize {
        for (self.clients.items, 0..) |*client, index| {
            if (client.window == window) return index;
        }
        return null;
    }

    fn refreshClientConfig(self: *Roster, client: *Client, config: *const Config, auto_colors: *auto_colors_mod.Store) void {
        const display_name = config.displayName(client.character_name);
        const character_color = if (scout.isGenericCharacterName(client.character_name)) null else auto_colors.characterNameColor(config, config.panelColors(), client.character_name);
        const is_name_changed = !std.mem.eql(u8, display_name, client.display_name);
        const is_shown_changed = is_name_changed or !std.meta.eql(character_color, client.character_color);
        if (is_name_changed) {
            const copy = self.allocator.dupe(u8, display_name) catch |err| {
                slog.err("Failed to copy the display name '{s}' for the roster: {}", .{ display_name, err });
                return;
            };
            self.allocator.free(client.display_name);
            client.display_name = copy;
        }
        client.character_color = character_color;
        client.is_excluded_from_minimize = config.isExcludedFromMinimize(client.character_name);
        client.is_config_stale = false;
        if (is_shown_changed) client.revision +%= 1;
    }

    fn clearSystem(self: *Roster, client: *Client) void {
        if (client.system_name.len == 0) return;
        self.allocator.free(client.system_name);
        client.system_name = "";
        client.system = null;
        client.system_name_event_timestamp = 0;
        client.revision +%= 1;
    }

    fn freeClient(self: *const Roster, client: *Client) void {
        self.allocator.free(client.character_name);
        self.allocator.free(client.system_name);
        self.allocator.free(client.display_name);
        client.notifications.deinit(self.allocator);
    }

    fn dropMissing(self: *Roster, windows: []const EveWindow) void {
        var index = self.clients.items.len;
        while (index > 0) {
            index -= 1;
            const client = &self.clients.items[index];
            if (isListed(windows, client.window)) continue;
            slog.debug("Dropped '{s}' from the roster", .{client.character_name});
            self.freeClient(client);
            _ = self.clients.orderedRemove(index);
        }
    }

    /// A failure is retried on the next sync, which still finds the window missing.
    fn add(self: *Roster, window: *const EveWindow) void {
        const name = self.allocator.dupe(u8, window.character_name) catch |err| {
            slog.err("Failed to copy the name '{s}' for the roster: {}", .{ window.character_name, err });
            return;
        };
        self.clients.append(self.allocator, .{
            .window = window.window,
            .is_eve_client = window.is_eve_client,
            .character_name = name,
            .logged_in_at = window.logged_in_at,
            .inactive_since = .now(),
            .last_sync = .joined,
        }) catch |err| {
            slog.err("Failed to add '{s}' to the roster: {}", .{ window.character_name, err });
            self.allocator.free(name);
            return;
        };
        slog.debug("Added '{s}' to the roster", .{name});
    }

    /// Keeps the old name if copying fails, so the next sync tries again; back at the login screen, the system and alerts go too.
    fn rename(self: *Roster, client: *Client, new_name: []const u8) void {
        const name = self.allocator.dupe(u8, new_name) catch |err| {
            slog.err("Failed to copy the new name '{s}' for the roster: {}", .{ new_name, err });
            return;
        };
        slog.debug("Renamed '{s}' to '{s}' in the roster", .{ client.character_name, name });
        const was_generic = scout.isGenericCharacterName(client.character_name);
        const is_now_generic = scout.isGenericCharacterName(name);
        const is_logout = is_now_generic and !was_generic;
        self.allocator.free(client.character_name);
        client.character_name = name;
        client.is_numbered = false;
        client.is_config_stale = true;
        client.revision +%= 1;
        if (was_generic and !is_now_generic) client.last_sync = .logged_in;
        if (!is_logout) return;
        self.clearSystem(client);
        _ = client.notifications.clear(self.allocator);
    }
};

fn isListed(windows: []const EveWindow, target: WindowId) bool {
    for (windows) |window| {
        if (window.window == target) return true;
    }
    return false;
}

const testing = std.testing;

fn testAlert(notification_type: @FieldType(stack.ActiveNotification, "notification_type"), duration_ms: u32) !stack.ActiveNotification {
    return .{
        .text = try testing.allocator.dupe(u8, "alert"),
        .notification_type = notification_type,
        .start_time = .{ .ms = 1000 },
        .duration_ms = duration_ms,
        .suppresses_when_focused = false,
        .suppresses_when_clicked = true,
    };
}

fn testWindow(window_value: usize, character_name: []const u8, logged_in_ms: u64) EveWindow {
    // Never passed to Win32; only compared.
    return .{
        .window = .fromInt(window_value),
        .character_name = character_name,
        .process_id = 0,
        .is_eve_client = true,
        .logged_in_at = .{ .ms = logged_in_ms },
    };
}

test "a new window joins the roster with its name and login time" {
    var roster: Roster = .init(testing.allocator);
    defer roster.deinit();
    roster.sync(&.{testWindow(1, "Alpha", 500)});

    const client = roster.byWindow(.fromInt(1)) orelse return error.TestExpectedClient;
    try testing.expectEqualStrings("Alpha", client.character_name);
    try testing.expectEqual(500, client.logged_in_at.ms);
    try testing.expect(roster.isEveClient(.fromInt(1)));
}

test "a window logging in keeps its place, takes the new name and bumps its revision" {
    var roster: Roster = .init(testing.allocator);
    defer roster.deinit();
    roster.sync(&.{ testWindow(1, "EVE", 0), testWindow(2, "Beta", 700) });
    roster.sync(&.{ testWindow(1, "Alpha", 900), testWindow(2, "Beta", 700) });

    try testing.expectEqualStrings("Alpha", roster.clients.items[0].character_name);
    try testing.expectEqual(900, roster.clients.items[0].logged_in_at.ms);
    try testing.expectEqual(2, roster.clients.items[0].revision);
    try testing.expectEqual(0, roster.clients.items[1].revision);
}

test "logging out renames the client to the login screen's name and clears its login time and system" {
    var roster: Roster = .init(testing.allocator);
    defer roster.deinit();
    roster.sync(&.{testWindow(1, "Alpha", 900)});
    try roster.updateSystem(.fromInt(1), "Jita", 0, null);
    roster.sync(&.{testWindow(1, "EVE", 0)});

    const client = roster.byWindow(.fromInt(1)) orelse return error.TestExpectedClient;
    try testing.expect(scout.isGenericCharacterName(client.character_name));
    try testing.expect(client.logged_in_at.isZero());
    try testing.expectEqualStrings("", client.system_name);
}

test "a sync marks who joined and who logged in, and the next sync clears both" {
    var roster: Roster = .init(testing.allocator);
    defer roster.deinit();
    roster.sync(&.{testWindow(1, "EVE", 0)});
    try testing.expectEqual(SyncChange.joined, roster.clients.items[0].last_sync);

    roster.sync(&.{ testWindow(1, "Alpha", 900), testWindow(2, "Beta", 700) });
    try testing.expectEqual(SyncChange.logged_in, roster.clients.items[0].last_sync);
    try testing.expectEqual(SyncChange.joined, roster.clients.items[1].last_sync);

    roster.sync(&.{ testWindow(1, "Alpha", 900), testWindow(2, "Beta", 700) });
    try testing.expectEqual(SyncChange.none, roster.clients.items[0].last_sync);
    try testing.expectEqual(SyncChange.none, roster.clients.items[1].last_sync);
}

test "a renamed client waits for its profile settings, and an unchanged one doesn't" {
    var roster: Roster = .init(testing.allocator);
    defer roster.deinit();
    roster.sync(&.{ testWindow(1, "EVE", 0), testWindow(2, "Beta", 700) });
    for (roster.clients.items) |*client| client.is_config_stale = false;
    roster.sync(&.{ testWindow(1, "Alpha", 900), testWindow(2, "Beta", 700) });

    try testing.expect(roster.clients.items[0].is_config_stale);
    try testing.expect(!roster.clients.items[1].is_config_stale);
}

test "logging out drops the client's alerts" {
    var roster: Roster = .init(testing.allocator);
    defer roster.deinit();
    roster.sync(&.{testWindow(1, "Alpha", 900)});
    const client = roster.mutableByWindow(.fromInt(1)) orelse return error.TestExpectedClient;
    client.notifications.push(testing.allocator, try testAlert(.taking_damage, 0));
    roster.sync(&.{testWindow(1, "EVE", 0)});

    try testing.expect(roster.readingsOf(.fromInt(1)).alerts.isEmpty());
}

test "a click dismisses click-suppressed alerts and bumps the revision" {
    var roster: Roster = .init(testing.allocator);
    defer roster.deinit();
    roster.sync(&.{testWindow(1, "Alpha", 900)});
    const client = roster.mutableByWindow(.fromInt(1)) orelse return error.TestExpectedClient;
    client.notifications.push(testing.allocator, try testAlert(.taking_damage, 0));
    roster.recordClick(.fromInt(1), .{ .ms = 2000 });

    try testing.expect(roster.readingsOf(.fromInt(1)).alerts.isEmpty());
    try testing.expectEqual(2000, client.last_click_time.ms);
    try testing.expectEqual(1, client.revision);
}

test "an alert past its duration expires; a profile switch clears the rest, throttle included" {
    var roster: Roster = .init(testing.allocator);
    defer roster.deinit();
    roster.sync(&.{testWindow(1, "Alpha", 900)});
    const client = roster.mutableByWindow(.fromInt(1)) orelse return error.TestExpectedClient;
    client.notifications.push(testing.allocator, try testAlert(.taking_damage, 500));
    client.notifications.push(testing.allocator, try testAlert(.mining_idle, 0));
    client.notifications.markShown(.mining_idle, .{ .ms = 1000 });
    roster.expireAlerts(.{ .ms = 1600 });
    try testing.expectEqual(1, client.notifications.items().len);

    roster.clearAlerts();
    try testing.expect(client.notifications.isEmpty());
    try testing.expect(!client.notifications.isThrottled(.mining_idle, 60_000, .{ .ms = 1700 }));
}

test "a second window makes several clients, even at the login screen" {
    var roster: Roster = .init(testing.allocator);
    defer roster.deinit();
    try testing.expect(!roster.hasSeveralClients());
    const windows = [_]EveWindow{ testWindow(1, "Pilot", 500), testWindow(2, "EVE", 0) };
    roster.sync(windows[0..1]);
    try testing.expect(!roster.hasSeveralClients());
    roster.sync(&windows);
    try testing.expect(roster.hasSeveralClients());
}

test "the last client stays known while another window has focus" {
    var roster: Roster = .init(testing.allocator);
    defer roster.deinit();
    roster.sync(&.{testWindow(1, "Alpha", 100)});
    roster.setActive(.fromInt(1));
    roster.setActive(.fromInt(9));
    try testing.expectEqual(WindowId.fromInt(9), roster.active);
    try testing.expectEqual(WindowId.fromInt(1), roster.last_client);
    roster.setActive(null);
    try testing.expectEqual(WindowId.fromInt(1), roster.last_client);
    try testing.expectEqualStrings("Alpha", roster.lastCharacterName());
    roster.sync(&.{});
    try testing.expectEqualStrings("", roster.lastCharacterName());
}

test "a window gone from Scout's list leaves the roster" {
    var roster: Roster = .init(testing.allocator);
    defer roster.deinit();
    roster.sync(&.{ testWindow(1, "Alpha", 500), testWindow(2, "Beta", 600) });
    try roster.updateSystem(.fromInt(1), "Jita", 0, null);
    roster.sync(&.{testWindow(2, "Beta", 600)});

    try testing.expect(!roster.contains(.fromInt(1)));
    try testing.expect(roster.contains(.fromInt(2)));
    try testing.expectEqual(1, roster.clients.items.len);
}

test "two windows both named EVE stay two clients, and a name finds the first" {
    var roster: Roster = .init(testing.allocator);
    defer roster.deinit();
    roster.sync(&.{ testWindow(1, "EVE", 0), testWindow(2, "EVE", 0) });

    try testing.expectEqual(2, roster.clients.items.len);
    const first = roster.byName("EVE") orelse return error.TestExpectedClient;
    try testing.expectEqual(WindowId.fromInt(1), first.window);
}

test "a sync with nothing changed leaves every revision alone" {
    var roster: Roster = .init(testing.allocator);
    defer roster.deinit();
    const windows = [_]EveWindow{testWindow(1, "Alpha", 500)};
    roster.sync(&windows);
    roster.sync(&windows);

    try testing.expectEqual(0, roster.clients.items[0].revision);
}

test "a system update sets the system and bumps the revision; a jump records its time" {
    var roster: Roster = .init(testing.allocator);
    defer roster.deinit();
    roster.sync(&.{testWindow(1, "Alpha", 500)});
    try roster.updateSystem(.fromInt(1), "Jita", 20260101120000, null);
    try roster.updateSystem(.fromInt(1), "Perimeter", 20260101120100, 4_000);

    const client = roster.byWindow(.fromInt(1)) orelse return error.TestExpectedClient;
    try testing.expectEqualStrings("Perimeter", client.system_name);
    try testing.expectEqual(2, client.revision);
    try testing.expectEqual(4_000, client.travel.last_jump_ms);
}

test "a client's place on the map follows its system's name, and goes with it" {
    var roster: Roster = .init(testing.allocator);
    defer roster.deinit();
    roster.sync(&.{testWindow(1, "Alpha", 500)});
    const client = roster.byWindow(.fromInt(1)) orelse return error.TestExpectedClient;
    try roster.updateSystem(.fromInt(1), "Jita", 0, null);
    try testing.expectEqual(universe.findSystem("Jita"), client.system);
    try roster.updateSystem(.fromInt(1), "Nowhere", 0, null);
    try testing.expectEqual(null, client.system);

    try roster.updateSystem(.fromInt(1), "Jita", 0, null);
    roster.clearLogReadings();
    try testing.expectEqual(null, client.system);
}

test "a system update older than the one shown is skipped, and an undated one always applies" {
    var roster: Roster = .init(testing.allocator);
    defer roster.deinit();
    roster.sync(&.{testWindow(1, "Alpha", 500)});
    try roster.updateSystem(.fromInt(1), "Perimeter", 20260101120100, null);
    try roster.updateSystem(.fromInt(1), "Jita", 20260101120000, null);
    const client = roster.byWindow(.fromInt(1)) orelse return error.TestExpectedClient;
    try testing.expectEqualStrings("Perimeter", client.system_name);

    try roster.updateSystem(.fromInt(1), "Amarr", 0, null);
    try testing.expectEqualStrings("Amarr", client.system_name);
}

test "a rate pushed for one surface bumps the revision and leaves the other's alone, and clearing log readings drops only rates" {
    var roster: Roster = .init(testing.allocator);
    defer roster.deinit();
    roster.sync(&.{testWindow(1, "Alpha", 500)});
    roster.updateRates(.fromInt(1), .thumbnails, Rates.setDps, .{ 120.0, 80.0 });
    const client = roster.byWindow(.fromInt(1)) orelse return error.TestExpectedClient;
    try testing.expectEqual(1, client.revision);
    try testing.expectEqual(120.0, roster.readingsOf(.fromInt(1)).stats.rates.incoming_dps);
    try testing.expect(!client.list_rates.has_dps);
    roster.updateRates(.fromInt(1), .client_list, Rates.setDps, .{ 60.0, 40.0 });
    try testing.expectEqual(2, client.revision);
    try testing.expectEqual(60.0, client.list_rates.incoming_dps);
    try testing.expectEqual(120.0, client.stats.rates.incoming_dps);

    roster.updateStats(.fromInt(1), ActivityStats.setPing, .{ true, 30 });
    roster.clearLogReadings();
    try testing.expect(!client.stats.rates.has_dps and !client.list_rates.has_dps);
    try testing.expectEqual(30, client.stats.ping_ms);
}

test "a window the roster doesn't track reads as no alerts, no readings and no session" {
    var roster: Roster = .init(testing.allocator);
    defer roster.deinit();
    const readings = roster.readingsOf(.fromInt(7));
    try testing.expect(readings.alerts.isEmpty());
    try testing.expect(!readings.stats.rates.has_dps);
    try testing.expectEqual(null, readings.sessionMinutes(.{ .ms = 60_000 }));
}

test "the session counts whole minutes from the client's login" {
    var roster: Roster = .init(testing.allocator);
    defer roster.deinit();
    roster.sync(&.{testWindow(1, "Alpha", 1_000)});
    try testing.expectEqual(2, roster.readingsOf(.fromInt(1)).sessionMinutes(.{ .ms = 1_000 + 150_000 }));
}

test "clearing log readings empties every system and keeps travel" {
    var roster: Roster = .init(testing.allocator);
    defer roster.deinit();
    roster.sync(&.{ testWindow(1, "Alpha", 500), testWindow(2, "Beta", 600) });
    try roster.updateSystem(.fromInt(1), "Jita", 0, 4_000);
    roster.clearLogReadings();

    try testing.expectEqualStrings("", roster.clients.items[0].system_name);
    try testing.expectEqual(4_000, roster.clients.items[0].travel.last_jump_ms);
    try testing.expectEqual(0, roster.clients.items[1].revision);
}

test "a client that changes character gets the new one numbered too" {
    var roster: Roster = .init(testing.allocator);
    defer roster.deinit();
    roster.sync(&.{testWindow(1, "Alpha", 500)});
    roster.sync(&.{testWindow(1, "EVE", 0)});
    roster.sync(&.{testWindow(1, "Beta", 600)});

    try testing.expectEqualStrings("Pilot 1", roster.names.labelFor("Alpha").?);
    try testing.expectEqualStrings("Pilot 2", roster.names.labelFor("Beta").?);
}

test "a sync numbers the clients' characters in the order it meets them, but not a login screen" {
    var roster: Roster = .init(testing.allocator);
    defer roster.deinit();
    roster.sync(&.{ testWindow(1, "Alpha", 500), testWindow(2, "EVE", 0) });
    roster.sync(&.{ testWindow(1, "Alpha", 500), testWindow(2, "Beta", 600) });

    try testing.expectEqualStrings("Pilot 1", roster.names.labelFor("Alpha").?);
    try testing.expectEqualStrings("Pilot 2", roster.names.labelFor("Beta").?);
    try testing.expectEqual(null, roster.names.labelFor("EVE"));
}
