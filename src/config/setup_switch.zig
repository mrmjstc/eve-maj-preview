//! Swaps a profile's places when the monitor setup changes: the sections, characters and spaces hold those of the setup in use, and each keeps the other setups' beside them.
const std = @import("std");
const config_mod = @import("../config.zig");
const characters = @import("characters.zig");
const spaces = @import("spaces.zig");

const Config = config_mod.Config;
const SetupId = config_mod.SetupId;
const SetupPlaces = config_mod.SetupPlaces;
const CharacterPlaces = characters.CharacterPlaces;
const SpacePlaces = spaces.SpacePlaces;

pub const Outcome = enum {
    /// The profile holds this setup's places already.
    unchanged,
    /// The profile's places belonged to no setup, and are now this one's.
    adopted,
    /// The profile had none for this setup, so it starts with those of the one before.
    copied,
    loaded,
};

/// Room for one more setup's places, so that `use` and `leave` can't fail half way.
pub fn reserve(config: *Config) !void {
    try config.setup_places.ensureUnusedCapacity(config.allocator, 1);
    for (config.characters.items) |*character| try character.setup_places.ensureUnusedCapacity(config.allocator, 1);
    for (config.thumbnail_spaces.items) |*space| try space.setup_places.ensureUnusedCapacity(config.allocator, 1);
}

/// Puts the places of the setup in use away and takes out those of `setup`; needs `reserve` first.
pub fn use(config: *Config, setup: SetupId) Outcome {
    const previous = config.places_setup orelse {
        // What's on screen wins over places kept from before setups were turned off.
        _ = forget(config, setup);
        config.places_setup = setup;
        return .adopted;
    };
    if (previous.eql(setup)) return .unchanged;
    putAway(config, previous);
    config.places_setup = setup;
    const has_places = copyFrom(config, setup);
    // In use, they're the profile's own fields.
    _ = forget(config, setup);
    return if (has_places) .loaded else .copied;
}

/// Stops keeping places per setup, leaving those in use where they are and a copy under their setup; needs `reserve` first.
pub fn leave(config: *Config) void {
    putAway(config, config.places_setup orelse return);
    config.places_setup = null;
}

/// Whether the profile keeps places for `setup` beside those in use.
pub fn hasPlaces(config: *const Config, setup: SetupId) bool {
    return indexOf(SetupPlaces, config.setup_places.items, setup) != null;
}

/// Gives the setup in use the places kept for `setup`, which keeps them too; false if there are none. What `setup` never held stays as it is.
pub fn copyFrom(config: *Config, setup: SetupId) bool {
    for (config.characters.items) |*character| {
        const index = indexOf(CharacterPlaces, character.setup_places.items, setup) orelse continue;
        const places = character.setup_places.items[index];
        character.position = places.thumbnail.position;
        character.thumbnail_size = places.thumbnail.size;
        character.window_position = places.window.position;
        character.window_size = places.window.size;
    }
    for (config.thumbnail_spaces.items) |*space| {
        const index = indexOf(SpacePlaces, space.setup_places.items, setup) orelse continue;
        const places = space.setup_places.items[index];
        space.x = places.x;
        space.y = places.y;
        space.width = places.width;
        space.height = places.height;
    }
    const index = indexOf(SetupPlaces, config.setup_places.items, setup) orelse return false;
    const places = config.setup_places.items[index];
    inline for (@typeInfo(SetupPlaces).@"struct".field_names) |section| {
        if (comptime std.mem.eql(u8, section, "setup")) continue;
        const kept = @field(places, section);
        inline for (@typeInfo(@TypeOf(kept)).@"struct".field_names) |field| @field(@field(config, section), field) = @field(kept, field);
    }
    return true;
}

/// Drops the places kept for `setup`; whether there were any.
pub fn forget(config: *Config, setup: SetupId) bool {
    var was_kept = remove(SetupPlaces, &config.setup_places, setup);
    for (config.characters.items) |*character| {
        if (remove(CharacterPlaces, &character.setup_places, setup)) was_kept = true;
    }
    for (config.thumbnail_spaces.items) |*space| {
        if (remove(SpacePlaces, &space.setup_places, setup)) was_kept = true;
    }
    return was_kept;
}

/// Every character and space gets an entry, even an empty one, so that having no place is remembered too.
fn putAway(config: *Config, setup: SetupId) void {
    _ = forget(config, setup);
    for (config.characters.items) |*character| character.setup_places.appendAssumeCapacity(.{
        .setup = setup,
        .thumbnail = .{ .position = character.position, .size = character.thumbnail_size },
        .window = .{ .position = character.window_position, .size = character.window_size },
    });
    for (config.thumbnail_spaces.items) |*space| space.setup_places.appendAssumeCapacity(.{
        .setup = setup,
        .x = space.x,
        .y = space.y,
        .width = space.width,
        .height = space.height,
    });
    var places: SetupPlaces = .{ .setup = setup };
    inline for (@typeInfo(SetupPlaces).@"struct".field_names) |section| {
        if (comptime std.mem.eql(u8, section, "setup")) continue;
        const kept = &@field(places, section);
        inline for (@typeInfo(@TypeOf(kept.*)).@"struct".field_names) |field| @field(kept, field) = @field(@field(config, section), field);
    }
    config.setup_places.appendAssumeCapacity(places);
}

fn indexOf(comptime Places: type, list: []const Places, setup: SetupId) ?usize {
    for (list, 0..) |places, index| {
        if (places.setup.eql(setup)) return index;
    }
    return null;
}

/// Every one, should a file edited by hand hold several.
fn remove(comptime Places: type, list: *std.ArrayList(Places), setup: SetupId) bool {
    var was_kept = false;
    while (indexOf(Places, list.items, setup)) |index| {
        _ = list.orderedRemove(index);
        was_kept = true;
    }
    return was_kept;
}

const testing = std.testing;

const DESK: SetupId = .{ .value = 1 };
const LAPTOP: SetupId = .{ .value = 2 };

fn testConfig(json_text: []const u8) !Config {
    return .buildConfigFromJson(testing.allocator, json_text, "Test");
}

fn switchTo(config: *Config, setup: SetupId) !Outcome {
    try reserve(config);
    return use(config, setup);
}

test "each setup gets back the places it had" {
    var config = try testConfig(
        \\{"characters": [{"name": "Alpha", "position": {"x": 100, "y": 200}, "windowPosition": {"x": 0, "y": 5}, "windowSize": {"width": 800, "height": 600}, "thumbnailSize": {"width": 300}}],
        \\ "thumbnailSpaces": [{"name": "Miners", "x": 1, "y": 2, "width": 30, "height": 40}],
        \\ "thumbnail": {"width": 400, "height": 225}, "display": {"startX": 11, "monitorIndex": 1},
        \\ "listView": {"x": 21, "columns": 3, "columnWidth": 300}, "historyPanel": {"x": 31, "width": 310},
        \\ "mapPanel": {"y": 41, "height": 410}, "intelPanel": {"x": 51, "y": 52}}
    );
    defer config.deinit();
    const before = try config.toJsonString(testing.allocator);
    defer testing.allocator.free(before);
    try testing.expectEqual(.adopted, try switchTo(&config, DESK));

    try testing.expectEqual(.copied, try switchTo(&config, LAPTOP));
    try testing.expectEqual(100, config.characters.items[0].position.?.x);
    config.characters.items[0].position = null;
    config.characters.items[0].thumbnail_size = null;
    config.characters.items[0].window_position = .{ .x = 9, .y = 9 };
    config.characters.items[0].window_size = null;
    for (config.thumbnail_spaces.items) |*space| space.x = 99;
    config.thumbnail.width = 200;
    config.display.start_x = 0;
    config.display.monitor_index = null;
    config.list_view.x = 0;
    config.list_view.columns = 1;
    config.list_view.column_width = 200;
    config.history_panel.x = 0;
    config.map_panel.height = 300;
    config.intel_panel.y = 0;

    try testing.expectEqual(.loaded, try switchTo(&config, DESK));
    try testing.expect(forget(&config, LAPTOP));
    config.places_setup = null;
    const after = try config.toJsonString(testing.allocator);
    defer testing.allocator.free(after);
    try testing.expectEqualStrings(before, after);
}

test "having no place is remembered, and a character added since keeps the one it has" {
    var config = try testConfig(
        \\{"characters": [{"name": "Alpha"}]}
    );
    defer config.deinit();
    _ = try switchTo(&config, DESK);
    _ = try switchTo(&config, LAPTOP);
    config.characters.items[0].position = .{ .x = 5, .y = 5 };
    (try config.findOrCreateCharacter("Beta")).position = .{ .x = 7, .y = 7 };

    _ = try switchTo(&config, DESK);
    try testing.expectEqual(null, config.characters.items[0].position);
    try testing.expectEqual(7, config.characters.items[1].position.?.x);
}

test "the setup already in use changes nothing" {
    var config = try testConfig("{}");
    defer config.deinit();
    _ = try switchTo(&config, DESK);
    try testing.expectEqual(.unchanged, try switchTo(&config, DESK));
    try testing.expectEqual(0, config.setup_places.items.len);
}

test "turned off, the places stay put, and turned on again they become those of the setup in use" {
    var config = try testConfig("{}");
    defer config.deinit();
    _ = try switchTo(&config, DESK);
    config.thumbnail.width = 300;
    try reserve(&config);
    leave(&config);
    try testing.expectEqual(null, config.places_setup);
    try testing.expectEqual(300, config.thumbnail.width);
    try testing.expect(hasPlaces(&config, DESK));

    config.thumbnail.width = 350;
    try testing.expectEqual(.adopted, try switchTo(&config, DESK));
    try testing.expectEqual(350, config.thumbnail.width);
    try testing.expect(!hasPlaces(&config, DESK));
}

test "places copied from another setup leave that one's alone" {
    var config = try testConfig("{}");
    defer config.deinit();
    _ = try switchTo(&config, DESK);
    config.map_panel.x = 111;
    _ = try switchTo(&config, LAPTOP);
    config.map_panel.x = 222;
    try testing.expect(copyFrom(&config, DESK));
    try testing.expectEqual(111, config.map_panel.x);
    try testing.expect(hasPlaces(&config, DESK));
    try testing.expect(!copyFrom(&config, .{ .value = 3 }));
}

test "kept places are saved and read back, and clamped" {
    var config = try testConfig(
        \\{"placesSetup": "0000000000000001", "characters": [{"name": "Alpha", "position": {"x": 1, "y": 1}}]}
    );
    defer config.deinit();
    _ = try switchTo(&config, LAPTOP);
    const json = try config.toJsonString(testing.allocator);
    defer testing.allocator.free(json);
    var loaded = try testConfig(json);
    defer loaded.deinit();
    try testing.expectEqual(LAPTOP, loaded.places_setup.?);
    try testing.expectEqual(1, loaded.characters.items[0].setup_places.items[0].thumbnail.position.?.x);

    var wild = try testConfig(
        \\{"setupPlaces": [{"setup": "0000000000000001", "mapPanel": {"width": -5}}]}
    );
    defer wild.deinit();
    try testing.expect(wild.setup_places.items[0].map_panel.width > 0);
}
