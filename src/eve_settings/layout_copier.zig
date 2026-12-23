//! Keeps the copy rules' characters up to date with their source, a pass at a time on a background thread, and runs what the user asks for between those; main thread only.
const std = @import("std");
const clock = @import("../platform/clock.zig");
const config_mod = @import("../config.zig");
const character_ids_mod = @import("../chatlog/character_ids.zig");
const schedule = @import("../util/schedule.zig");
const character_accounts = @import("character_accounts.zig");
const copy_pass = @import("copy_pass.zig");
const copy_plan = @import("copy_plan.zig");
const running_clients = @import("running_clients.zig");
const setup_layouts = @import("setup_layouts.zig");
const log = @import("../log.zig");

const CharacterAccounts = character_accounts.CharacterAccounts;
const CharacterId = running_clients.CharacterId;
const CharacterIds = character_ids_mod.CharacterIds;
const Config = config_mod.Config;
const CopyRule = config_mod.CopyRule;
const Order = copy_pass.Order;
const PassJob = copy_pass.PassJob;
const Report = copy_pass.Report;
const Task = copy_pass.Task;
const slog = log.Scoped("layout_copy");

const CHECK_INTERVAL_MS = 60 * 1000;
/// Between checks just after a client's window closed: it saves its settings, and frees its account's files, some seconds later.
const CLOSING_CHECK_INTERVAL_MS = 5 * 1000;
const CLOSING_CHECK_MS = 60 * 1000;

/// The tick follow runs on.
pub const Tick = struct {
    /// The saved profile, since files outlive an edit that's never saved.
    config: *const Config,
    /// The running ones, which know the monitor setup in use.
    global_settings: *const config_mod.Global,
    accounts: *const CharacterAccounts,
    character_ids: *CharacterIds,
    start: clock.Ticks,
    interval_ms: u32,
    has_closed_client: bool,
};

/// What the user asked for, run by the next tick that finds no pass going.
const Request = union(enum) {
    copy: u32,
    restore: struct { profile_dir: []u8, set: copy_pass.BackupSet },
};

pub const LayoutCopier = struct {
    /// Thread-safe, as the passes allocate from it.
    allocator: std.mem.Allocator,
    io: std.Io,
    job: PassJob = .{},
    /// Its strings are owned.
    request: ?Request = null,
    /// The last pass's, or null until one ends under the running profile.
    report: ?*Report = null,
    /// The last pass ended without one; logged.
    has_pass_failed: bool = false,
    /// Goes up whenever `report` changes, so the configuration window notices.
    report_count: usize = 0,
    is_check_due: bool = true,
    /// The pass going now works from rules since replaced, so its report is dropped; it's still waited for, as two at once would write the same files.
    is_pass_outdated: bool = false,
    checked_at: clock.Ticks = .{},
    /// The monitors when it last started a pass.
    checked_setup: setup_layouts.Current = .unknown,
    /// When a client last closed.
    closed_at: clock.Ticks = .{},

    pub fn init(allocator: std.mem.Allocator, io: std.Io) LayoutCopier {
        return .{ .allocator = allocator, .io = io };
    }

    /// A pass still going frees its report.
    pub fn deinit(self: *LayoutCopier) void {
        self.job.deinit();
        self.dropRequest();
        if (self.report) |report| report.destroy();
    }

    /// Once the saved rules may have changed; forgets how the old ones stood.
    pub fn followRules(self: *LayoutCopier) void {
        self.is_check_due = true;
        self.setReport(null);
        self.is_pass_outdated = self.job.isBusy() or self.job.hasResult();
    }

    pub fn isBusy(self: *const LayoutCopier) bool {
        return self.request != null or self.job.isBusy();
    }

    /// Copies what the saved rule `rule_id` covers, whether or not its source changed; replaces a request still waiting.
    pub fn copyNow(self: *LayoutCopier, rule_id: u32) void {
        self.dropRequest();
        self.request = .{ .copy = rule_id };
    }

    /// Copies `profile_dir`; replaces a request still waiting.
    pub fn restore(self: *LayoutCopier, profile_dir: []const u8, set: copy_pass.BackupSet) !void {
        const owned = try self.allocator.dupe(u8, profile_dir);
        self.dropRequest();
        self.request = .{ .restore = .{ .profile_dir = owned, .set = set } };
    }

    /// Each tick.
    pub fn follow(self: *LayoutCopier, tick: *const Tick) void {
        if (tick.has_closed_client) self.closed_at = tick.start;
        if (self.job.isBusy()) return;
        if (self.job.take()) |report| {
            if (self.is_pass_outdated) report.destroy() else self.setReport(report);
        } else if (self.job.takeFailure() and !self.is_pass_outdated) {
            self.setReport(null);
            self.has_pass_failed = true;
        }
        self.is_pass_outdated = false;
        if (self.request == null and !self.isCheckDueOn(tick)) return;
        self.is_check_due = false;
        self.checked_at = tick.start;
        self.checked_setup = currentSetup(tick.global_settings);
        self.start(tick) catch |err| slog.err("Failed to start copying EVE settings: {}", .{err});
        self.dropRequest();
    }

    fn isCheckDueOn(self: *const LayoutCopier, tick: *const Tick) bool {
        if (!hasActiveRule(tick.config)) return false;
        if (self.is_check_due or !std.meta.eql(self.checked_setup, currentSetup(tick.global_settings))) return true;
        const is_closing = !self.closed_at.isZero() and tick.start.elapsedSince(self.closed_at) <= CLOSING_CHECK_MS;
        return schedule.isDue(tick.start.elapsedSince(self.checked_at), if (is_closing) CLOSING_CHECK_INTERVAL_MS else CHECK_INTERVAL_MS, tick.interval_ms);
    }

    fn start(self: *LayoutCopier, tick: *const Tick) !void {
        const environ_map = config_mod.environMap() orelse return error.EnvironmentNotLoaded;
        var arena_state: std.heap.ArenaAllocator = .init(self.allocator);
        errdefer arena_state.deinit();
        const arena = arena_state.allocator();
        const task: Task = if (self.request) |request| switch (request) {
            .copy => |rule_id| .{ .copy = rule_id },
            .restore => |restoring| .{ .restore = .{ .profile_dir = try arena.dupe(u8, restoring.profile_dir), .set = restoring.set } },
        } else .check;
        const rules = try planRules(arena, tick.config, tick.character_ids);
        const accounts = try tick.accounts.accounts.clone(arena);
        const order: Order = .{ .arena = arena_state, .io = self.io, .environ_map = environ_map, .task = task, .rules = rules, .accounts = accounts, .setup = self.checked_setup };
        try self.job.start(self.allocator, copy_pass.run, .{order});
    }

    /// Takes ownership of `report`.
    fn setReport(self: *LayoutCopier, report: ?*Report) void {
        if (self.report) |previous| previous.destroy();
        self.report = report;
        self.has_pass_failed = false;
        self.report_count += 1;
    }

    fn dropRequest(self: *LayoutCopier) void {
        const request = self.request orelse return;
        switch (request) {
            .copy => {},
            .restore => |restoring| self.allocator.free(restoring.profile_dir),
        }
        self.request = null;
    }
};

const LookedUp = struct { known: []const CharacterId, has_unknown: bool };

/// The ID behind a name a copy rule lists, which is an ID already for a character whose name wasn't known; null while it's unknown.
pub fn lookUp(allocator: std.mem.Allocator, character_ids: *CharacterIds, name: []const u8) !?CharacterId {
    const id = try character_ids.findTyped(allocator, name) orelse return running_clients.parseId(CharacterId, name);
    defer allocator.free(id);
    return running_clients.parseId(CharacterId, id);
}

fn currentSetup(global_settings: *const config_mod.Global) setup_layouts.Current {
    if (!global_settings.remember_places_per_setup) return .off;
    const setup = global_settings.currentSetup() orelse return .unknown;
    return .{ .known = setup.setup };
}

/// Whether there's anything to check, so a profile without rules costs nothing.
fn hasActiveRule(config: *const Config) bool {
    if (!config.allowsCopyRules()) return false;
    for (config.copy_rules.items) |*rule| {
        if (isActive(rule)) return true;
    }
    return false;
}

fn isActive(rule: *const CopyRule) bool {
    return rule.enabled and rule.source.len > 0;
}

/// The active rules whose source's ID is known, in their order, in `arena`.
fn planRules(arena: std.mem.Allocator, config: *const Config, character_ids: *CharacterIds) ![]const copy_plan.Rule {
    if (!config.allowsCopyRules()) return &.{};
    var rules: std.ArrayList(copy_plan.Rule) = .empty;
    for (config.copy_rules.items) |*rule| {
        if (!isActive(rule)) continue;
        const source = try lookUp(arena, character_ids, rule.source) orelse continue;
        const targets = try lookUpAll(arena, character_ids, try rule.listedTargets(arena, config.hotkey_groups.items));
        const left_out = try lookUpAll(arena, character_ids, rule.left_out_characters.items);
        try rules.append(arena, .{
            .id = rule.id,
            .is_automatic = rule.automatic,
            .source = source,
            .covers_everyone = rule.copies_to_everyone,
            .targets = targets.known,
            .left_out = left_out.known,
            .has_unknown_left_out = left_out.has_unknown,
            .parts = .init(.{ .windows = rule.copies_window_layout, .overview = rule.copies_overview }),
            .covers_all_profiles = rule.copies_to_all_profiles,
            .keeps_layout_per_setup = rule.keeps_layout_per_setup,
        });
    }
    return rules.items;
}

/// In `arena`.
fn lookUpAll(arena: std.mem.Allocator, character_ids: *CharacterIds, names: []const []const u8) !LookedUp {
    var known: std.ArrayList(CharacterId) = .empty;
    for (names) |name| {
        if (try lookUp(arena, character_ids, name)) |character| try known.append(arena, character);
    }
    return .{ .known = known.items, .has_unknown = known.items.len < names.len };
}

const testing = std.testing;

fn testConfig(json_text: []const u8) !Config {
    return .buildConfigFromJson(testing.allocator, json_text, "Test");
}

test "only enabled rules with a source whose ID is known are planned, in their order" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var character_ids: CharacterIds = .{ .allocator = testing.allocator, .io = testing.io };
    defer character_ids.deinit();
    var config = try testConfig(
        \\{"hotkeyGroups": [{"name": "Miners", "characters": ["90000003", "Nobody Known"]}],
        \\"copyRules": [{"name": "Off", "enabled": false, "source": "90000001"}, {"name": "New"}, {"name": "Unknown", "source": "Nobody Known"},
        \\{"name": "Miners", "source": "90000002", "copiesToEveryone": false, "groups": ["Miners"], "characters": ["90000004"], "automatic": false, "copiesOverview": false},
        \\{"name": "Rest", "source": "90000001", "leftOutCharacters": ["Nobody Known"]}]}
    );
    defer config.deinit();
    const rules = try planRules(arena.allocator(), &config, &character_ids);
    try testing.expectEqual(2, rules.len);
    try testing.expectEqual(90000002, @backingInt(rules[0].source));
    try testing.expectEqualSlices(CharacterId, &.{ @fromBackingInt(90000003), @fromBackingInt(90000004) }, rules[0].targets);
    try testing.expect(!rules[0].is_automatic and !rules[0].covers_everyone and !rules[0].has_unknown_left_out);
    try testing.expect(rules[0].parts.contains(.windows) and !rules[0].parts.contains(.overview));
    try testing.expect(rules[1].covers_everyone and rules[1].has_unknown_left_out);

    config.is_simple_mode = true;
    try testing.expectEqual(0, (try planRules(arena.allocator(), &config, &character_ids)).len);
}

test "checks come often just after a client closed, and seldom otherwise" {
    var config = try testConfig("{\"copyRules\": [{\"source\": \"90000001\"}]}");
    defer config.deinit();
    var copier: LayoutCopier = .init(testing.allocator, testing.io);
    defer copier.deinit();
    var global_settings: config_mod.Global = .{ .allocator = testing.allocator };
    defer global_settings.deinit();
    try testing.expect(try global_settings.addSetup(.{ .setup = .{ .value = 1 }, .name = "Desk", .monitors = &.{} }));
    var tick: Tick = .{ .config = &config, .global_settings = &global_settings, .accounts = undefined, .character_ids = undefined, .start = .{ .ms = 1_000_000 }, .interval_ms = 1000, .has_closed_client = false };
    try testing.expect(copier.isCheckDueOn(&tick));

    copier.is_check_due = false;
    copier.checked_at = .{ .ms = 1_000_000 - 10_000 };
    try testing.expect(!copier.isCheckDueOn(&tick));
    copier.closed_at = .{ .ms = 1_000_000 - 8_000 };
    try testing.expect(copier.isCheckDueOn(&tick));
    tick.start = .{ .ms = 1_000_000 + 60_000 };
    copier.checked_at = .{ .ms = 1_000_000 + 40_000 };
    try testing.expect(!copier.isCheckDueOn(&tick));

    global_settings.setup_in_use = .{ .value = 1 };
    try testing.expect(copier.isCheckDueOn(&tick));
    copier.checked_setup = .{ .known = .{ .value = 1 } };
    try testing.expect(!copier.isCheckDueOn(&tick));

    config.copy_rules.items[0].enabled = false;
    copier.is_check_due = true;
    try testing.expect(!copier.isCheckDueOn(&tick));
}
