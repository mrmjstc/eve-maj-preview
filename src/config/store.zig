//! Holds the running profile twice and saves it: `live` is what the app shows, including unsaved dialog edits, and `saved` is what's on disk.
const std = @import("std");
const config_mod = @import("../config.zig");
const profiles = @import("profiles.zig");
const wire = @import("wire.zig");
const patch_mod = @import("patch.zig");
const setup_switch = @import("setup_switch.zig");
const strings = @import("../util/strings.zig");
const name_book = @import("../clients/name_book.zig");
const log = @import("../log.zig");

const Config = config_mod.Config;
const NameBook = name_book.NameBook;
const slog = log.Scoped("config");

/// The Map Panel's lists of systems by CCP's ID, named for their fields.
pub const MapSystemList = enum { pinned_system_ids, peered_system_ids };

pub const ProfileStore = struct {
    live: Config,
    saved: Config,
    io: std.Io,
    /// Shared by both copies, so a character takes the same id in each.
    ids: patch_mod.Ids = .{},

    /// Takes ownership of `config`, freeing it on failure.
    pub fn init(config: Config, io: std.Io) !ProfileStore {
        var live = config;
        errdefer live.deinit();
        var ids: patch_mod.Ids = .{};
        patch_mod.assignIds(Config, &live, &ids);
        return .{ .live = live, .saved = try live.clone(live.allocator), .io = io, .ids = ids };
    }

    pub fn deinit(self: *ProfileStore) void {
        self.live.deinit();
        self.saved.deinit();
    }

    /// A runtime change, e.g. a drag or a toggle, saved to both copies so Save and Discard can't undo it.
    /// `patch`: mirrors Config's nesting, e.g. `.{ .display = .{ .start_x = 10 } }`.
    pub fn update(self: *ProfileStore, patch: anytype) void {
        assign(Config, &self.live, patch);
        assign(Config, &self.saved, patch);
        self.persist();
    }

    /// Like update, for the Config field that `section` names; `patch` mirrors that section, e.g. `.{ .collapsed = true }`.
    pub fn updateSection(self: *ProfileStore, comptime section: []const u8, patch: anytype) void {
        assign(@FieldType(Config, section), &@field(self.live, section), patch);
        assign(@FieldType(Config, section), &@field(self.saved, section), patch);
        self.persist();
    }

    /// Like updateSection, but live only and unsaved, for a drag that ends in an updateSection or a change that follows from a dialog edit.
    pub fn previewSection(self: *ProfileStore, comptime section: []const u8, patch: anytype) void {
        assign(@FieldType(Config, section), &@field(self.live, section), patch);
    }

    pub const CharacterPosition = struct { name: []const u8, position: config_mod.Position };

    /// Saved once for the whole batch, so a group drag writes the profile once rather than per thumbnail.
    pub fn setCharacterPositions(self: *ProfileStore, entries: []const CharacterPosition) void {
        setCharacterPositionsInBoth(&self.live, &self.saved, &self.ids, entries);
        self.persist();
    }

    /// Adds those not listed yet to the end, in order.
    pub fn addCharacters(self: *ProfileStore, names: []const []const u8) void {
        if (addCharactersInBoth(&self.live, &self.saved, &self.ids, names)) self.persist();
    }

    /// A null name sets every character's; clearing a missing character is a no-op.
    pub fn setWindowPosition(self: *ProfileStore, character_name: ?[]const u8, position: ?config_mod.Position, size: ?config_mod.WindowSize) !void {
        try setWindowPositionInBoth(&self.live, &self.saved, &self.ids, character_name, position, size);
        self.persist();
    }

    /// Each copy puts away and takes out its own places, so unsaved edits stay with the setup they were made on, and still unsaved.
    pub fn useSetup(self: *ProfileStore, setup: config_mod.SetupId) !setup_switch.Outcome {
        const outcome = try useSetupInBoth(&self.live, &self.saved, setup);
        if (outcome != .unchanged) self.persist();
        return outcome;
    }

    /// Stops keeping places per monitor setup, which moves nothing.
    pub fn leaveSetup(self: *ProfileStore) !void {
        if (self.live.places_setup == null and self.saved.places_setup == null) return;
        try leaveSetupInBoth(&self.live, &self.saved);
        self.persist();
    }

    /// Drops the places kept for a setup the user deleted.
    pub fn forgetSetup(self: *ProfileStore, setup: config_mod.SetupId) void {
        const was_live = setup_switch.forget(&self.live, setup);
        const was_saved = setup_switch.forget(&self.saved, setup);
        if (was_live or was_saved) self.persist();
    }

    /// `group_index` is into `saved`; returns whether `character_name` is now a member, though a temporary group's membership is never saved.
    pub fn toggleGroupMember(self: *ProfileStore, group_index: usize, character_name: []const u8) !bool {
        const toggle = try toggleGroupMemberInBoth(&self.live, &self.saved, group_index, character_name);
        if (toggle.should_save) self.persist();
        return toggle.is_member;
    }

    /// Adds `system_id` to the Map Panel's `list`, or takes it out; returns whether it's now listed.
    pub fn toggleMapSystem(self: *ProfileStore, list: MapSystemList, system_id: u32) !bool {
        const is_listed = try toggleMapSystemInBoth(&self.live, &self.saved, list, system_id);
        self.persist();
        return is_listed;
    }

    /// Into both copies, so a commit or discard keeps it.
    pub fn setSimpleMode(self: *ProfileStore, is_simple_mode: bool) void {
        self.live.is_simple_mode = is_simple_mode;
        self.saved.is_simple_mode = is_simple_mode;
    }

    /// Into both copies, which commit and discard keep; null shows the characters' names.
    pub fn setNameBook(self: *ProfileStore, book: ?*const NameBook) void {
        self.live.name_book = book;
        self.saved.name_book = book;
    }

    /// Leaves `saved` as it was if the write fails, so the edits stay unsaved.
    pub fn commit(self: *ProfileStore) !void {
        var fresh = try self.live.clone(self.live.allocator);
        errdefer fresh.deinit();
        // A clone leaves out pointers, the book among them.
        fresh.name_book = self.live.name_book;
        try self.saveConfig(&fresh);
        self.saved.deinit();
        self.saved = fresh;
    }

    /// Makes `live` what was last saved, dropping unsaved dialog edits; callers refresh whatever borrowed from the old `live`.
    pub fn discard(self: *ProfileStore) !void {
        var fresh = try self.saved.clone(self.saved.allocator);
        fresh.name_book = self.live.name_book;
        patch_mod.assignIds(Config, &fresh, &self.ids);
        self.live.deinit();
        self.live = fresh;
    }

    pub fn isDirty(self: *const ProfileStore) bool {
        var arena: std.heap.ArenaAllocator = .init(self.live.allocator);
        defer arena.deinit();
        const live = self.live.toJsonString(arena.allocator()) catch |err| {
            slog.err("Failed to serialize the running profile to compare it: {}", .{err});
            return true;
        };
        const saved = self.saved.toJsonString(arena.allocator()) catch |err| {
            slog.err("Failed to serialize the saved profile to compare it: {}", .{err});
            return true;
        };
        return !std.mem.eql(u8, live, saved);
    }

    fn persist(self: *ProfileStore) void {
        self.saveConfig(&self.saved) catch |err| {
            slog.err("Failed to save profile '{s}': {}", .{ self.saved.profile_name, err });
        };
    }

    fn saveConfig(self: *const ProfileStore, config: *const Config) !void {
        const allocator = config.allocator;
        const path = try profiles.path(allocator, config.profile_name);
        defer allocator.free(path);
        try profiles.save(config, allocator, self.io, path);
    }
};

/// What a group toggle changed, for its caller to save.
const GroupToggle = struct {
    is_member: bool,
    /// False for a temporary group, whose membership is never saved.
    should_save: bool,
};

/// True if any was added, so a login of a listed character doesn't rewrite the profile.
fn addCharactersInBoth(live: *Config, saved: *Config, ids: *patch_mod.Ids, names: []const []const u8) bool {
    const count_before = live.characters.items.len + saved.characters.items.len;
    for (names) |name| {
        for ([_]*Config{ live, saved }) |config| _ = config.findOrCreateCharacter(name) catch |err| {
            slog.err("Failed to add '{s}' to profile '{s}': {}", .{ name, config.profile_name, err });
        };
    }
    if (live.characters.items.len + saved.characters.items.len == count_before) return false;
    giveNewCharactersIds(live, saved, ids);
    return true;
}

fn setCharacterPositionsInBoth(live: *Config, saved: *Config, ids: *patch_mod.Ids, entries: []const ProfileStore.CharacterPosition) void {
    for (entries) |entry| {
        setPosition(live, entry) catch |err| {
            slog.err("Failed to add '{s}' to profile '{s}' for its position: {}", .{ entry.name, live.profile_name, err });
            continue;
        };
        setPosition(saved, entry) catch |err| {
            slog.err("Failed to add '{s}' to profile '{s}' for its position: {}", .{ entry.name, saved.profile_name, err });
            continue;
        };
    }
    giveNewCharactersIds(live, saved, ids);
}

/// Room is made in both first, so a failure leaves neither switched.
fn useSetupInBoth(live: *Config, saved: *Config, setup: config_mod.SetupId) !setup_switch.Outcome {
    try setup_switch.reserve(live);
    try setup_switch.reserve(saved);
    _ = setup_switch.use(saved, setup);
    return setup_switch.use(live, setup);
}

fn leaveSetupInBoth(live: *Config, saved: *Config) !void {
    try setup_switch.reserve(live);
    try setup_switch.reserve(saved);
    setup_switch.leave(live);
    setup_switch.leave(saved);
}

fn setPosition(config: *Config, entry: ProfileStore.CharacterPosition) !void {
    const character = try config.findOrCreateCharacter(entry.name);
    character.position = entry.position;
}

fn setWindowPositionInBoth(live: *Config, saved: *Config, ids: *patch_mod.Ids, character_name: ?[]const u8, position: ?config_mod.Position, size: ?config_mod.WindowSize) !void {
    try applyWindowPosition(live, character_name, position, size);
    try applyWindowPosition(saved, character_name, position, size);
    giveNewCharactersIds(live, saved, ids);
}

fn applyWindowPosition(config: *Config, character_name: ?[]const u8, position: ?config_mod.Position, size: ?config_mod.WindowSize) !void {
    if (character_name) |name| {
        if (position == null and config.findCharacter(name) == null) return;
        const character = try config.findOrCreateCharacter(name);
        character.window_position = position;
        character.window_size = size;
    } else {
        for (config.characters.items) |*character| {
            character.window_position = position;
            character.window_size = size;
        }
    }
}

/// The config dialog tracks characters by id, so a character created in both copies takes the same one in each, which a later discard keeps.
fn giveNewCharactersIds(live: *Config, saved: *Config, ids: *patch_mod.Ids) void {
    patch_mod.assignIds(Config, live, ids);
    for (saved.characters.items) |*character| {
        if (character.id != 0) continue;
        const live_character = live.findCharacterConst(character.name) orelse continue;
        character.id = live_character.id;
    }
}

fn toggleGroupMemberInBoth(live: *Config, saved: *Config, group_index: usize, character_name: []const u8) !GroupToggle {
    if (group_index >= saved.hotkey_groups.items.len) return error.InvalidGroupIndex;
    const group = &saved.hotkey_groups.items[group_index];
    const is_member = strings.indexOfString(group.characters.items, character_name) == null;
    try setMembership(saved, group, character_name, is_member);
    // Unsaved dialog edits may have moved or removed the group in `live`.
    for (live.hotkey_groups.items) |*live_group| {
        if (live_group.id != group.id) continue;
        try setMembership(live, live_group, character_name, is_member);
    }
    return .{ .is_member = is_member, .should_save = !group.temporary_membership };
}

/// Idempotent, so both copies end up agreeing even if they didn't before.
fn setMembership(config: *Config, group: *config_mod.HotkeyGroup, character_name: []const u8, is_member: bool) !void {
    const members = &group.characters;
    const index = strings.indexOfString(members.items, character_name);
    if (is_member and index == null) {
        const owned = try config.allocator.dupe(u8, character_name);
        errdefer config.allocator.free(owned);
        try members.append(config.allocator, owned);
    } else if (!is_member) {
        if (index) |i| config.allocator.free(members.orderedRemove(i));
    }
}

/// Decided by `live`, which the map shows.
fn toggleMapSystemInBoth(live: *Config, saved: *Config, list: MapSystemList, system_id: u32) !bool {
    const is_listed = std.mem.findScalar(u32, mapSystems(live, list).items, system_id) == null;
    try setListed(saved, list, system_id, is_listed);
    try setListed(live, list, system_id, is_listed);
    return is_listed;
}

/// Idempotent, like setMembership.
fn setListed(config: *Config, list: MapSystemList, system_id: u32, is_listed: bool) !void {
    const systems = mapSystems(config, list);
    const index = std.mem.findScalar(u32, systems.items, system_id);
    if (is_listed and index == null) {
        try systems.append(config.allocator, system_id);
    } else if (!is_listed) {
        if (index) |i| _ = systems.orderedRemove(i);
    }
}

fn mapSystems(config: *Config, list: MapSystemList) *std.ArrayList(u32) {
    return switch (list) {
        .pinned_system_ids => &config.map_panel.pinned_system_ids,
        .peered_system_ids => &config.map_panel.peered_system_ids,
    };
}

/// Leaves must hold no pointers, since both copies would then share one allocation.
fn assign(comptime T: type, target: *T, patch: anytype) void {
    inline for (@typeInfo(@TypeOf(patch)).@"struct".field_names) |name| {
        const Field = @FieldType(T, name);
        const value = @field(patch, name);
        if (@TypeOf(value) != Field and @typeInfo(Field) == .@"struct") {
            assign(Field, &@field(target, name), value);
        } else {
            if (comptime wire.hasPointers(Field)) @compileError(name ++ " holds pointers, so it can't be set through a ProfileStore update");
            @field(target, name) = value;
        }
    }
}

const testing = std.testing;

/// Built from `json_text` without touching the disk; nothing here saves.
fn testStore(json_text: []const u8) !ProfileStore {
    return .init(try .buildConfigFromJson(testing.allocator, json_text, "Test"), testing.io);
}

fn expectMembers(group: *const config_mod.HotkeyGroup, expected: []const []const u8) !void {
    try testing.expectEqual(expected.len, group.characters.items.len);
    for (expected, group.characters.items) |expected_name, actual_name| try testing.expectEqualStrings(expected_name, actual_name);
}

test "a group toggle adds the character to both copies, and a second toggle removes it from both" {
    var store = try testStore(
        \\{"hotkeyGroups": [{"name": "Miners"}]}
    );
    defer store.deinit();

    const added = try toggleGroupMemberInBoth(&store.live, &store.saved, 0, "Alpha");
    try testing.expect(added.is_member and added.should_save);
    try expectMembers(&store.live.hotkey_groups.items[0], &.{"Alpha"});
    try expectMembers(&store.saved.hotkey_groups.items[0], &.{"Alpha"});

    const removed = try toggleGroupMemberInBoth(&store.live, &store.saved, 0, "Alpha");
    try testing.expect(!removed.is_member);
    try expectMembers(&store.live.hotkey_groups.items[0], &.{});
    try expectMembers(&store.saved.hotkey_groups.items[0], &.{});
}

test "a group toggle reaches the live group by id after the dialog reordered the groups" {
    var store = try testStore(
        \\{"hotkeyGroups": [{"name": "Miners"}, {"name": "Scouts"}]}
    );
    defer store.deinit();
    std.mem.swap(config_mod.HotkeyGroup, &store.live.hotkey_groups.items[0], &store.live.hotkey_groups.items[1]);

    _ = try toggleGroupMemberInBoth(&store.live, &store.saved, 0, "Alpha");
    try expectMembers(&store.live.hotkey_groups.items[1], &.{"Alpha"});
    try expectMembers(&store.live.hotkey_groups.items[0], &.{});
}

test "a group toggle for a group the dialog removed changes only the saved copy" {
    var store = try testStore(
        \\{"hotkeyGroups": [{"name": "Miners"}, {"name": "Scouts"}]}
    );
    defer store.deinit();
    var removed = store.live.hotkey_groups.orderedRemove(0);
    wire.free(config_mod.HotkeyGroup, &removed, store.live.allocator);

    _ = try toggleGroupMemberInBoth(&store.live, &store.saved, 0, "Alpha");
    try expectMembers(&store.saved.hotkey_groups.items[0], &.{"Alpha"});
    try expectMembers(&store.live.hotkey_groups.items[0], &.{});
}

test "unsaved places stay with the setup they were made on, unsaved, and a discard drops them there" {
    const desk: config_mod.SetupId = .{ .value = 1 };
    const laptop: config_mod.SetupId = .{ .value = 2 };
    var store = try testStore(
        \\{"thumbnail": {"width": 300}}
    );
    defer store.deinit();
    _ = try useSetupInBoth(&store.live, &store.saved, desk);
    store.live.thumbnail.width = 400;

    try testing.expectEqual(.copied, try useSetupInBoth(&store.live, &store.saved, laptop));
    try testing.expectEqual(400, store.live.thumbnail.width);
    try testing.expectEqual(300, store.saved.thumbnail.width);
    store.live.thumbnail.width = 200;
    store.saved.thumbnail.width = 200;
    try testing.expect(store.isDirty());

    try testing.expectEqual(.loaded, try useSetupInBoth(&store.live, &store.saved, desk));
    try testing.expectEqual(400, store.live.thumbnail.width);
    try testing.expectEqual(300, store.saved.thumbnail.width);

    try store.discard();
    try testing.expectEqual(300, store.live.thumbnail.width);
    try testing.expectEqual(desk, store.live.places_setup.?);
    _ = try useSetupInBoth(&store.live, &store.saved, laptop);
    try testing.expectEqual(200, store.live.thumbnail.width);
}

test "a switch without unsaved edits leaves none" {
    var store = try testStore(
        \\{"characters": [{"name": "Alpha", "position": {"x": 1, "y": 2}}]}
    );
    defer store.deinit();
    _ = try useSetupInBoth(&store.live, &store.saved, .{ .value = 1 });
    _ = try useSetupInBoth(&store.live, &store.saved, .{ .value = 2 });
    try testing.expect(!store.isDirty());
    try leaveSetupInBoth(&store.live, &store.saved);
    try testing.expect(!store.isDirty());
}

test "a temporary group's toggle isn't saved" {
    var store = try testStore(
        \\{"hotkeyGroups": [{"name": "Fleet", "temporaryMembership": true}]}
    );
    defer store.deinit();

    const toggle = try toggleGroupMemberInBoth(&store.live, &store.saved, 0, "Alpha");
    try testing.expect(toggle.is_member and !toggle.should_save);
    try expectMembers(&store.live.hotkey_groups.items[0], &.{"Alpha"});
}

test "a group index past the saved groups is an error" {
    var store = try testStore("{}");
    defer store.deinit();

    try testing.expectError(error.InvalidGroupIndex, toggleGroupMemberInBoth(&store.live, &store.saved, 0, "Alpha"));
}

test "a pin toggle adds the system to both copies in the order pinned, and a second toggle removes it from both" {
    var store = try testStore(
        \\{"mapPanel": {"pinnedSystemIds": [30000142]}}
    );
    defer store.deinit();

    try testing.expect(try toggleMapSystemInBoth(&store.live, &store.saved, .pinned_system_ids, 30002187));
    for ([_]*const Config{ &store.live, &store.saved }) |config| {
        try testing.expectEqualSlices(u32, &.{ 30000142, 30002187 }, config.map_panel.pinned_system_ids.items);
    }
    try testing.expect(!store.isDirty());

    try testing.expect(!try toggleMapSystemInBoth(&store.live, &store.saved, .pinned_system_ids, 30000142));
    for ([_]*const Config{ &store.live, &store.saved }) |config| {
        try testing.expectEqualSlices(u32, &.{30002187}, config.map_panel.pinned_system_ids.items);
    }
}

test "clearing a missing character's window position adds no character" {
    var store = try testStore("{}");
    defer store.deinit();

    try setWindowPositionInBoth(&store.live, &store.saved, &store.ids, "Alpha", null, null);
    try testing.expectEqual(0, store.live.characters.items.len);
    try testing.expectEqual(0, store.saved.characters.items.len);
}

test "a window position without a name sets every character's" {
    var store = try testStore(
        \\{"characters": [{"name": "Alpha"}, {"name": "Beta"}]}
    );
    defer store.deinit();
    const position: config_mod.Position = .{ .x = 10, .y = 20 };

    try setWindowPositionInBoth(&store.live, &store.saved, &store.ids, null, position, .{ .width = 800, .height = 600 });
    for ([_]*const Config{ &store.live, &store.saved }) |config| {
        for (config.characters.items) |character| try testing.expectEqual(position, character.window_position);
    }
}

test "added characters go last in both copies under one id, and listed ones aren't added again" {
    var store = try testStore(
        \\{"characters": [{"name": "Alpha"}]}
    );
    defer store.deinit();

    try testing.expect(addCharactersInBoth(&store.live, &store.saved, &store.ids, &.{ "Alpha", "Beta" }));
    try testing.expect(!addCharactersInBoth(&store.live, &store.saved, &store.ids, &.{ "Alpha", "Beta" }));
    for ([_]*const Config{ &store.live, &store.saved }) |config| {
        try testing.expectEqual(2, config.characters.items.len);
        try testing.expectEqualStrings("Beta", config.characters.items[1].name);
        try testing.expectEqual(store.live.characters.items[1].id, config.characters.items[1].id);
    }
    try testing.expect(!store.isDirty());
}

test "a character created by a position has the same id in both copies" {
    var store = try testStore("{}");
    defer store.deinit();

    setCharacterPositionsInBoth(&store.live, &store.saved, &store.ids, &.{.{ .name = "Alpha", .position = .{ .x = 1, .y = 2 } }});
    try setWindowPositionInBoth(&store.live, &store.saved, &store.ids, "Beta", .{ .x = 3, .y = 4 }, null);
    for ([_][]const u8{ "Alpha", "Beta" }) |name| {
        const live_id = (store.live.findCharacterConst(name) orelse return error.MissingCharacter).id;
        const saved_id = (store.saved.findCharacterConst(name) orelse return error.MissingCharacter).id;
        try testing.expect(live_id != 0);
        try testing.expectEqual(live_id, saved_id);
    }
}

test "discard keeps the id of a character a position created" {
    var store = try testStore("{}");
    defer store.deinit();
    setCharacterPositionsInBoth(&store.live, &store.saved, &store.ids, &.{.{ .name = "Alpha", .position = .{ .x = 1, .y = 2 } }});
    const id = (store.live.findCharacterConst("Alpha") orelse return error.MissingCharacter).id;

    try store.discard();
    try testing.expectEqual(id, (store.live.findCharacterConst("Alpha") orelse return error.MissingCharacter).id);
}

test "a nested patch sets only the fields it names" {
    var store = try testStore("{}");
    defer store.deinit();
    const start_y = store.live.display.start_y;

    assign(Config, &store.live, .{ .display = .{ .start_x = 42 } });
    try testing.expectEqual(42, store.live.display.start_x);
    try testing.expectEqual(start_y, store.live.display.start_y);
}

test "a section preview sets only the fields it names, and only in the live copy" {
    var store = try testStore("{}");
    defer store.deinit();
    const width = store.live.history_panel.width;

    store.previewSection("history_panel", .{ .opacity = 90 });
    try testing.expectEqual(90, store.live.history_panel.opacity);
    try testing.expectEqual(width, store.live.history_panel.width);
    try testing.expect(store.saved.history_panel.opacity != 90);
}

test "a new store isn't dirty, a live edit makes it dirty, and discard undoes it" {
    var store = try testStore("{}");
    defer store.deinit();
    const start_x = store.live.display.start_x;
    try testing.expect(!store.isDirty());

    store.live.display.start_x = start_x + 5;
    try testing.expect(store.isDirty());

    try store.discard();
    try testing.expect(!store.isDirty());
    try testing.expectEqual(start_x, store.live.display.start_x);
}

test "discard keeps the characters' stand-ins" {
    var store = try testStore("{}");
    defer store.deinit();
    var book: NameBook = .{};
    defer book.deinit(testing.allocator);
    store.setNameBook(&book);

    try store.discard();
    try testing.expectEqual(&book, store.live.name_book.?);
}
