//! Imports settings from other preview tools and other EVE-Maj profiles: `analyze` lists a file's sections, `build` turns the chosen ones into edits.
const std = @import("std");
const values = @import("values.zig");
const draft_mod = @import("draft.zig");
const eve_x = @import("eve_x.zig");
const eve_apm = @import("eve_apm.zig");
const eve_o = @import("eve_o.zig");
const own = @import("own.zig");
const patch = @import("../patch.zig");
const profiles = @import("../profiles.zig");
const config = @import("../../config.zig");
const log = @import("../../log.zig");

const Value = std.json.Value;
const Draft = draft_mod.Draft;
const slog = log.Scoped("import");

pub const Text = draft_mod.Text;
pub const Section = draft_mod.Section;

/// The byte-order mark EVE-X Preview writes.
const UTF8_BOM = "\xEF\xBB\xBF";

/// The changes an import makes; borrows from build's `arena` and `text`.
pub const Built = struct {
    /// On the profile.
    operations: []const patch.Operation,
    /// On the global settings: Log Monitoring, which every profile shares.
    global_operations: []const patch.Operation,
    notes: []const Text,
    /// See Draft.skipped.
    skipped: []const []const u8,
};

const Source = union(enum) {
    maj: Value,
    evex: Value,
    eveo: Value,
    apm: eve_apm.Ini,
};

/// The file formats analyze recognises.
pub const Format = std.meta.Tag(Source);

/// What a settings file offers to import; borrows from analyze's `arena` and `text`.
pub const Analysis = struct {
    format: Format,
    /// EVE-X Preview's profiles, to choose the one imported; empty for the other formats.
    profile_names: []const []const u8 = &.{},
    /// The EVE-X Preview profile the sections are from; null for the other formats.
    source_profile: ?[]const u8 = null,
    default_name: []const u8,
    sections: []const Section,
};

/// Null for a file that isn't recognised.
pub fn analyze(arena: std.mem.Allocator, text: []const u8, file_name: []const u8, source_profile: ?[]const u8) !?Analysis {
    var draft: Draft = .init(arena);
    const source = try detect(arena, text) orelse return null;

    var analysis: Analysis = .{ .format = source, .default_name = "", .sections = &.{} };
    var name_source = std.Io.Dir.path.stem(file_name);
    analysis.sections = switch (source) {
        .maj => |root| try own.sections(&draft, root),
        .eveo => |root| try eve_o.sections(&draft, root),
        .apm => |*ini| try eve_apm.sections(&draft, ini),
        .evex => |root| blk: {
            const profile = evexProfile(root, source_profile) orelse "";
            analysis.profile_names = try eve_x.profileNames(arena, root);
            analysis.source_profile = profile;
            name_source = profile;
            break :blk try eve_x.sections(&draft, root, profile);
        },
    };

    const default_name = try values.profileName(arena, name_source, profiles.MAX_NAME_LENGTH);
    analysis.default_name = if (default_name.len > 0) default_name else "Imported";
    return analysis;
}

/// `cycle_group_name` names EVE-O Preview's unnamed groups ("Cycle Group {n}").
pub fn build(arena: std.mem.Allocator, text: []const u8, source_profile: ?[]const u8, chosen: []const []const u8, cycle_group_name: []const u8, target: *const config.Config) !Built {
    var draft: Draft = .init(arena);
    const source = try detect(arena, text) orelse return error.InvalidSettingsFile;
    switch (source) {
        .maj => |root| try own.build(&draft, textOf(text), root, chosen),
        .evex => |root| try eve_x.build(&draft, root, evexProfile(root, source_profile) orelse return error.MissingProfile, chosen),
        .eveo => |root| try eve_o.build(&draft, root, chosen, cycle_group_name),
        .apm => |*ini| try eve_apm.build(&draft, ini, chosen),
    }
    // Imported positions come from a different setup, so ghost outlines of them would only clutter drags.
    if (chosen.len > 0) try draft.setBool("snapping.showGhostPositionBorders", false);
    const chatlog = draft.root.fetchOrderedRemove("chatlog");
    return .{
        .operations = try draft_mod.toOperations(arena, &draft, target),
        .global_operations = if (chatlog) |entry| try draft_mod.sectionOperations(arena, config.Global, entry.key, entry.value) else &.{},
        .notes = draft.notes.items,
        .skipped = draft.skipped.items,
    };
}

fn detect(arena: std.mem.Allocator, raw_text: []const u8) !?Source {
    const text = textOf(raw_text);
    const root = std.json.parseFromSliceLeaky(Value, arena, text, .{ .duplicate_field_behavior = .use_last }) catch |err| {
        const ini: eve_apm.Ini = try .parse(arena, text);
        if (ini.sections.count() > 0) return .{ .apm = ini };
        slog.warn("Failed to read a settings file as JSON, and it isn't EVE-APM Preview's: {}", .{err});
        return null;
    };
    if (root != .object) return null;
    if (own.isFile(root)) return .{ .maj = root };
    if (eve_x.isFile(root)) return .{ .evex = root };
    if (eve_o.isFile(root)) return .{ .eveo = root };
    return null;
}

fn textOf(raw_text: []const u8) []const u8 {
    return if (std.mem.startsWith(u8, raw_text, UTF8_BOM)) raw_text[UTF8_BOM.len..] else raw_text;
}

/// EVE-X keeps several profiles; the one to import is `requested` if it has it.
fn evexProfile(root: Value, requested: ?[]const u8) ?[]const u8 {
    if (requested) |name| {
        if (values.objectAt(values.objectAt(root, "_Profiles"), name) != null) return name;
    }
    return eve_x.defaultProfile(root);
}

const testing = std.testing;

test "detect tells each format apart and skips EVE-X's byte-order mark" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    try testing.expect((try detect(arena, "{\"app\":\"" ++ config.PROFILE_FORMAT_IDENTIFIER ++ "\"}")).? == .maj);
    try testing.expect((try detect(arena, UTF8_BOM ++ "{\"_Profiles\":{\"Default\":{}}}")).? == .evex);
    try testing.expect((try detect(arena, "{\"FlatLayout\":{}}")).? == .eveo);
    try testing.expect((try detect(arena, "[ui]\nhighlightColor=#FF0000\n")).? == .apm);
}

test "detect rejects JSON of no known tool and text with no INI sections" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    try testing.expect(try detect(arena, "{\"something\":1}") == null);
    try testing.expect(try detect(arena, "[1, 2, 3]") == null);
    try testing.expect(try detect(arena, "just some text") == null);
    try testing.expect(try detect(arena, "") == null);
}

test "evexProfile takes the requested profile only when the file has it" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const root = try std.json.parseFromSliceLeaky(Value, arena_state.allocator(), "{\"_Profiles\":{\"Default\":{},\"Mining\":{}}}", .{});
    try testing.expectEqualStrings("Mining", evexProfile(root, "Mining").?);
    try testing.expectEqualStrings("Default", evexProfile(root, "Deleted").?);
    try testing.expectEqualStrings("Default", evexProfile(root, null).?);
}

test "analyze lists an EVE-X file's profiles and names the import after the one chosen" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const analysis = (try analyze(arena_state.allocator(), "{\"_Profiles\":{\"Default\":{},\"Mining\":{}}}", "settings.json", "Mining")) orelse return error.TestExpectedAnalysis;
    try testing.expectEqual(Format.evex, analysis.format);
    try testing.expectEqual(2, analysis.profile_names.len);
    try testing.expectEqualStrings("Mining", analysis.source_profile.?);
    try testing.expectEqualStrings("Mining", analysis.default_name);
    try testing.expect(analysis.sections.len > 0);
}

test "analyze names another format's import after the file and finds nothing in an unknown one" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const analysis = (try analyze(arena_state.allocator(), "{\"FlatLayout\":{}}", "My Setup.json", null)) orelse return error.TestExpectedAnalysis;
    try testing.expectEqual(Format.eveo, analysis.format);
    try testing.expectEqual(null, analysis.source_profile);
    try testing.expectEqualStrings("My Setup", analysis.default_name);
    try testing.expectEqual(null, try analyze(arena_state.allocator(), "{\"unknown\":true}", "x.json", null));
}
