//! Which settings files each copy rule covers, and from which file each gets its part; no I/O.
const std = @import("std");
const character_accounts = @import("character_accounts.zig");
const layout = @import("layout.zig");
const running_clients = @import("running_clients.zig");
const settings_file = @import("settings_file.zig");

const AccountId = running_clients.AccountId;
const AccountMap = character_accounts.AccountMap;
const CharacterId = running_clients.CharacterId;
const Owner = settings_file.Owner;

/// A config.CopyRule with its characters looked up.
pub const Rule = struct {
    id: u32,
    is_automatic: bool,
    source: CharacterId,
    /// Whatever `targets` lists.
    covers_everyone: bool,
    targets: []const CharacterId,
    left_out: []const CharacterId,
    /// Someone left out has no known ID, so can't be told from the others.
    has_unknown_left_out: bool,
    parts: std.enums.EnumSet(layout.Part),
    covers_all_profiles: bool,
    /// Asked for, though only an automatic rule for the window layout does it.
    keeps_layout_per_setup: bool,

    fn keepsLayoutOf(self: *const Rule, source: CharacterId) bool {
        return self.source == source and self.keeps_layout_per_setup and self.is_automatic and self.parts.contains(.windows);
    }
};

/// One EVE settings profile's folder.
pub const Folder = struct {
    path: []const u8,
    /// As the app's lists show it.
    label: []const u8,
    server: []const u8,
    characters: []const CharacterFile,
    accounts: []const AccountId,

    fn indexOf(self: *const Folder, character: CharacterId) ?usize {
        for (self.characters, 0..) |file, index| {
            if (file.character == character) return index;
        }
        return null;
    }

    fn hasFileOf(self: *const Folder, owner: Owner) bool {
        return switch (owner) {
            .character => |character| self.indexOf(character) != null,
            .account => |account| std.mem.findScalar(AccountId, self.accounts, account) != null,
        };
    }
};

pub const CharacterFile = struct {
    character: CharacterId,
    /// In nanoseconds since 1970.
    modified_at: i96,
};

/// A file and where its part comes from.
pub const Target = struct {
    owner: Owner,
    /// Into the plan's folders.
    folder_index: usize,
};

/// What a rule copies to for one part.
pub const Coverage = struct {
    part: layout.Part,
    source: Owner,
    targets: std.ArrayList(Target) = .empty,
};

/// What becomes of one rule, in the arena given to make.
pub const RulePlan = struct {
    /// The EVE settings profile the source last played with; null while it has settings in none.
    source_folder_index: ?usize = null,
    coverages: std.ArrayList(Coverage) = .empty,
    /// The source's account isn't known, so neither is its overview's file.
    is_source_account_unknown: bool = false,
    /// Listed characters whose account isn't known, so neither is their overview's file.
    unknown_accounts: std.ArrayList(CharacterId) = .empty,
    /// Characters left out whose account isn't known: until it is, any overview might be theirs, so none is copied.
    unknown_left_out: std.ArrayList(CharacterId) = .empty,
    /// Listed characters without settings in the source's EVE settings profile.
    missing: std.ArrayList(CharacterId) = .empty,
    /// Files left to an earlier rule.
    covered_count: usize = 0,
    /// Whether the source's window layout follows the monitors, as any rule that copies from it may ask.
    keeps_source_layout: bool = false,
};

const FileKey = struct { folder_index: usize, owner: Owner };

/// Which rule has each file, by its index.
const Holders = std.array_hash_map.Auto(FileKey, usize);

const Planner = struct {
    arena: std.mem.Allocator,
    rule: *const Rule,
    rule_index: usize,
    folders: []const Folder,
    accounts: *const AccountMap,
    /// Shared by every rule's planner.
    holders: *Holders,
    plan: *RulePlan,

    fn run(self: *Planner) !void {
        const source_folder_index = self.plan.source_folder_index orelse return;
        var it = self.rule.parts.iterator();
        while (it.next()) |part| {
            const source = Owner.holding(part, self.rule.source, self.accounts) orelse {
                self.plan.is_source_account_unknown = true;
                continue;
            };
            // So no later rule changes what this one copies from, which could go round in circles.
            _ = try self.holders.getOrPutValue(self.arena, .{ .folder_index = source_folder_index, .owner = source }, self.rule_index);
            var coverage: Coverage = .{ .part = part, .source = source };
            for (self.folders, 0..) |*folder, folder_index| {
                if (folder_index != source_folder_index and !self.reachesFolder(folder, source_folder_index)) continue;
                if (try self.isHeldBack(part, folder)) continue;
                try self.cover(&coverage, folder_index);
            }
            try self.plan.coverages.append(self.arena, coverage);
        }
    }

    fn reachesFolder(self: *const Planner, folder: *const Folder, source_folder_index: usize) bool {
        return self.rule.covers_all_profiles and std.mem.eql(u8, folder.server, self.folders[source_folder_index].server);
    }

    /// Whether a character left out might own any of the folder's files.
    fn isHeldBack(self: *Planner, part: layout.Part, folder: *const Folder) !bool {
        switch (part) {
            .windows => return self.rule.covers_everyone and self.rule.has_unknown_left_out,
            .overview => {
                var is_held_back = self.rule.has_unknown_left_out;
                for (self.rule.left_out) |character| {
                    if (self.accounts.contains(character) or folder.indexOf(character) == null) continue;
                    is_held_back = true;
                    try self.appendOnce(&self.plan.unknown_left_out, character);
                }
                return is_held_back;
            },
        }
    }

    fn cover(self: *Planner, coverage: *Coverage, folder_index: usize) !void {
        const folder = &self.folders[folder_index];
        if (self.rule.covers_everyone) {
            switch (coverage.part) {
                .windows => for (folder.characters) |file| try self.add(coverage, folder_index, .{ .character = file.character }),
                .overview => for (folder.accounts) |account| try self.add(coverage, folder_index, .{ .account = account }),
            }
            return;
        }
        for (self.rule.targets) |character| {
            if (character == self.rule.source or self.isLeftOut(character)) continue;
            const is_source_folder = folder_index == self.plan.source_folder_index;
            if (folder.indexOf(character) == null) {
                if (is_source_folder) try self.appendOnce(&self.plan.missing, character);
                continue;
            }
            const owner = Owner.holding(coverage.part, character, self.accounts) orelse {
                try self.appendOnce(&self.plan.unknown_accounts, character);
                continue;
            };
            if (folder.hasFileOf(owner)) {
                try self.add(coverage, folder_index, owner);
            } else if (is_source_folder) {
                try self.appendOnce(&self.plan.missing, character);
            }
        }
    }

    /// Unless it's the source's or one left out, in any folder, or another rule has it.
    fn add(self: *Planner, coverage: *Coverage, folder_index: usize, owner: Owner) !void {
        if (std.meta.eql(owner, coverage.source)) return;
        for (self.rule.left_out) |character| {
            const left_out = Owner.holding(coverage.part, character, self.accounts) orelse continue;
            if (std.meta.eql(owner, left_out)) return;
        }
        const holder = try self.holders.getOrPut(self.arena, .{ .folder_index = folder_index, .owner = owner });
        if (holder.found_existing) {
            if (holder.value_ptr.* != self.rule_index) self.plan.covered_count += 1;
            return;
        }
        holder.value_ptr.* = self.rule_index;
        try coverage.targets.append(self.arena, .{ .owner = owner, .folder_index = folder_index });
    }

    fn isLeftOut(self: *const Planner, character: CharacterId) bool {
        return std.mem.findScalar(CharacterId, self.rule.left_out, character) != null;
    }

    fn appendOnce(self: *Planner, list: *std.ArrayList(CharacterId), character: CharacterId) !void {
        if (std.mem.findScalar(CharacterId, list.items, character) == null) try list.append(self.arena, character);
    }
};

/// Indexed like `rules`; a file two rules cover goes to the first, and so do the files a rule copies from.
pub fn make(arena: std.mem.Allocator, rules: []const Rule, folders: []const Folder, accounts: *const AccountMap) ![]const RulePlan {
    const plans = try arena.alloc(RulePlan, rules.len);
    var holders: Holders = .empty;
    for (rules, plans, 0..) |*rule, *plan, rule_index| {
        plan.* = .{ .source_folder_index = newestFolder(folders, rule.source) };
        var planner: Planner = .{ .arena = arena, .rule = rule, .rule_index = rule_index, .folders = folders, .accounts = accounts, .holders = &holders, .plan = plan };
        try planner.run();
        plan.keeps_source_layout = keepsSourceLayout(rules, &holders, plan.source_folder_index, rule.source);
    }
    return plans;
}

/// Never of a source that itself gets another's layout, which would undo what's put back.
fn keepsSourceLayout(rules: []const Rule, holders: *const Holders, source_folder_index: ?usize, source: CharacterId) bool {
    const folder_index = source_folder_index orelse return false;
    const holder = holders.get(.{ .folder_index = folder_index, .owner = .{ .character = source } }) orelse return false;
    if (rules[holder].source != source) return false;
    for (rules) |*rule| {
        if (rule.keepsLayoutOf(source)) return true;
    }
    return false;
}

/// The folder whose file for `character` is the newest, as EVE saves it whenever its client closes.
fn newestFolder(folders: []const Folder, character: CharacterId) ?usize {
    var newest: ?struct { folder_index: usize, modified_at: i96 } = null;
    for (folders, 0..) |*folder, folder_index| {
        const file = folder.characters[folder.indexOf(character) orelse continue];
        if (newest) |best| {
            if (file.modified_at <= best.modified_at) continue;
        }
        newest = .{ .folder_index = folder_index, .modified_at = file.modified_at };
    }
    return if (newest) |best| best.folder_index else null;
}

const testing = std.testing;

/// Characters 1 and 2 are on account 11, 3 on 13, 4 on 14; 5's account isn't known.
const TestPlan = struct {
    arena: std.heap.ArenaAllocator = .init(testing.allocator),
    folders: []const Folder = &.{testFolder("Default", "tranquility", &.{ 1, 2, 3, 4, 5 }, 100)},

    fn plan(self: *TestPlan, rules: []const Rule) ![]const RulePlan {
        const arena = self.arena.allocator();
        var accounts: AccountMap = .empty;
        for ([_][2]u64{ .{ 1, 11 }, .{ 2, 11 }, .{ 3, 13 }, .{ 4, 14 } }) |pair| try accounts.put(arena, @fromBackingInt(pair[0]), @fromBackingInt(pair[1]));
        return make(arena, rules, self.folders, &accounts);
    }
};

fn testFolder(comptime path: []const u8, server: []const u8, comptime characters: []const u64, comptime modified_at: i96) Folder {
    const files = comptime blk: {
        var files: [characters.len]CharacterFile = undefined;
        for (characters, &files) |character, *file| file.* = .{ .character = @fromBackingInt(character), .modified_at = modified_at };
        break :blk files;
    };
    return .{ .path = path, .label = path, .server = server, .characters = &files, .accounts = &.{ @fromBackingInt(11), @fromBackingInt(13), @fromBackingInt(14), @fromBackingInt(15) } };
}

fn ids(comptime numbers: []const u64) []const CharacterId {
    const list = comptime blk: {
        var list: [numbers.len]CharacterId = undefined;
        for (numbers, &list) |number, *id| id.* = @fromBackingInt(number);
        break :blk list;
    };
    return &list;
}

fn testRule(source: u64) Rule {
    return .{ .id = 1, .is_automatic = true, .source = @fromBackingInt(source), .covers_everyone = true, .targets = &.{}, .left_out = &.{}, .has_unknown_left_out = false, .parts = .full, .covers_all_profiles = false, .keeps_layout_per_setup = true };
}

/// The IDs of the files `plan` covers for `part`, in one folder.
fn expectTargets(plan: *const RulePlan, part: layout.Part, folder_index: usize, expected: []const u64) !void {
    var covered: std.ArrayList(u64) = .empty;
    defer covered.deinit(testing.allocator);
    for (plan.coverages.items) |coverage| {
        if (coverage.part != part) continue;
        for (coverage.targets.items) |target| {
            if (target.folder_index != folder_index) continue;
            try covered.append(testing.allocator, switch (target.owner) {
                .character => |character| @backingInt(character),
                .account => |account| @backingInt(account),
            });
        }
    }
    try testing.expectEqualSlices(u64, expected, covered.items);
}

test "a rule for everyone covers all but its source, whose account keeps its own overview" {
    var fixture: TestPlan = .{};
    defer fixture.arena.deinit();
    const plans = try fixture.plan(&.{testRule(1)});
    try expectTargets(&plans[0], .windows, 0, &.{ 2, 3, 4, 5 });
    // An account none of whose characters is known gets it too.
    try expectTargets(&plans[0], .overview, 0, &.{ 13, 14, 15 });
}

test "listed characters get the copy, and those it can't reach are named" {
    var fixture: TestPlan = .{};
    defer fixture.arena.deinit();
    var rule = testRule(1);
    rule.covers_everyone = false;
    rule.targets = ids(&.{ 1, 2, 3, 5, 6 });
    const plans = try fixture.plan(&.{rule});
    try expectTargets(&plans[0], .windows, 0, &.{ 2, 3, 5 });
    try expectTargets(&plans[0], .overview, 0, &.{13});
    try testing.expectEqualSlices(CharacterId, ids(&.{5}), plans[0].unknown_accounts.items);
    try testing.expectEqualSlices(CharacterId, ids(&.{6}), plans[0].missing.items);
}

test "a character left out keeps its windows and its account's overview" {
    var fixture: TestPlan = .{};
    defer fixture.arena.deinit();
    var rule = testRule(3);
    rule.left_out = ids(&.{2});
    const plans = try fixture.plan(&.{rule});
    try expectTargets(&plans[0], .windows, 0, &.{ 1, 4, 5 });
    try expectTargets(&plans[0], .overview, 0, &.{ 14, 15 });
}

test "nobody gets an overview that might be a left-out character's" {
    var fixture: TestPlan = .{};
    defer fixture.arena.deinit();
    var rule = testRule(1);
    rule.left_out = ids(&.{5});
    const plans = try fixture.plan(&.{rule});
    try expectTargets(&plans[0], .windows, 0, &.{ 2, 3, 4 });
    try expectTargets(&plans[0], .overview, 0, &.{});
    try testing.expectEqualSlices(CharacterId, ids(&.{5}), plans[0].unknown_left_out.items);

    var unknown = testRule(1);
    unknown.has_unknown_left_out = true;
    const held_back = try fixture.plan(&.{unknown});
    try expectTargets(&held_back[0], .windows, 0, &.{});
    try expectTargets(&held_back[0], .overview, 0, &.{});
}

test "the first rule in the list gets a file two cover, and keeps its own source" {
    var fixture: TestPlan = .{};
    defer fixture.arena.deinit();
    var miners = testRule(3);
    miners.covers_everyone = false;
    miners.targets = ids(&.{4});
    const plans = try fixture.plan(&.{ miners, testRule(1) });
    try expectTargets(&plans[0], .windows, 0, &.{4});
    try expectTargets(&plans[1], .windows, 0, &.{ 2, 5 });
    try expectTargets(&plans[1], .overview, 0, &.{15});
    try testing.expectEqual(4, plans[1].covered_count);
}

test "a source's layout follows the monitors if any of its automatic rules asks" {
    var fixture: TestPlan = .{};
    defer fixture.arena.deinit();
    var off = testRule(1);
    off.keeps_layout_per_setup = false;
    var by_hand = testRule(1);
    by_hand.is_automatic = false;
    var overview_only = testRule(1);
    overview_only.parts = .initOne(.overview);
    for (try fixture.plan(&.{ off, by_hand, overview_only })) |plan| try testing.expect(!plan.keeps_source_layout);
    for (try fixture.plan(&.{ off, testRule(1) })) |plan| try testing.expect(plan.keeps_source_layout);
    try testing.expect(!(try fixture.plan(&.{testRule(9)}))[0].keeps_source_layout);
}

test "a source that gets its layout from an earlier rule doesn't follow the monitors by itself" {
    var fixture: TestPlan = .{};
    defer fixture.arena.deinit();
    const chained = try fixture.plan(&.{ testRule(1), testRule(3) });
    try testing.expect(chained[0].keeps_source_layout);
    try testing.expect(!chained[1].keeps_source_layout);
}

test "copying to all profiles stays on the server, from the one last played with" {
    var fixture: TestPlan = .{ .folders = &.{
        testFolder("Default", "tranquility", &.{ 1, 3 }, 100),
        testFolder("Performance", "tranquility", &.{ 1, 3, 4 }, 200),
        testFolder("Test", "singularity", &.{ 1, 3 }, 50),
    } };
    defer fixture.arena.deinit();
    const own = try fixture.plan(&.{testRule(1)});
    try testing.expectEqual(1, own[0].source_folder_index.?);
    try expectTargets(&own[0], .windows, 0, &.{});
    try expectTargets(&own[0], .windows, 1, &.{ 3, 4 });

    var rule = testRule(1);
    rule.covers_all_profiles = true;
    const all = try fixture.plan(&.{rule});
    try expectTargets(&all[0], .windows, 0, &.{3});
    try expectTargets(&all[0], .windows, 1, &.{ 3, 4 });
    try expectTargets(&all[0], .windows, 2, &.{});
    try expectTargets(&all[0], .overview, 0, &.{ 13, 14, 15 });
}

test "a source with no known account copies its windows alone, and one with no settings nothing" {
    var fixture: TestPlan = .{};
    defer fixture.arena.deinit();
    const plans = try fixture.plan(&.{ testRule(5), testRule(9) });
    try testing.expect(plans[0].is_source_account_unknown);
    try expectTargets(&plans[0], .windows, 0, &.{ 1, 2, 3, 4 });
    try expectTargets(&plans[0], .overview, 0, &.{});
    try testing.expectEqual(null, plans[1].source_folder_index);
    try testing.expectEqual(0, plans[1].coverages.items.len);
}
