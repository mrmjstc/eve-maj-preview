//! The files that maps spread before are saved in: their names, and their JSON; no I/O.
const std = @import("std");
const layout = @import("layout.zig");
const universe_mod = @import("universe.zig");
const fixed_text = @import("../util/fixed_text.zig");

const FixedText = fixed_text.FixedText;
const Regions = layout.Regions;

/// Raise it when File changes, or when layout.zig starts the systems from other places.
const FILE_VERSION = 1;
/// Changes with any edit to how systems are spread, so a map spread the old way is spread again.
const METHOD: u64 = blk: {
    @setEvalBranchQuota(1_000_000);
    var hasher: std.hash.Wyhash = .init(0);
    for ([_][]const u8{ @embedFile("spreading.zig"), @embedFile("packing.zig") }) |source| hasher.update(source);
    break :blk hasher.final();
};
/// Far finer than a pixel, and what a u16 holds, so a damaged file can't put a system off the map.
const SHARE_STEPS: f32 = std.math.maxInt(u16);
/// More than MAX_SYSTEMS take up.
pub const MAX_FILE_SIZE = 64 * 1024;
const EXTENSION = ".json";
/// How long every region ID is.
const REGION_ID_DIGITS = 8;
/// A u64 in hex, padded.
const KEY_DIGITS = 16;

const Vector = @Vector(2, f32);

const File = struct {
    version: u32 = 0,
    /// universe_mod.fingerprint when it was saved.
    universe: u64 = 0,
    /// METHOD when it was saved.
    method: u64 = 0,
    systems: []const SavedPlace = &.{},
};

const SavedPlace = struct {
    /// CCP's.
    id: u32,
    /// Of the map's width, in SHARE_STEPS.
    x: u16,
    /// Of the map's height, in SHARE_STEPS.
    y: u16,
};

/// The regions' IDs, and with border systems showing, `border_key`, the map's Layout.spreadKey.
pub fn fileName(regions: *const Regions, border_key: ?u64) FixedText {
    var buffer: [layout.MAX_REGIONS]u32 = undefined;
    var name: FixedText = .{};
    var writer: std.Io.Writer = .fixed(&name.bytes);
    for (regions.sortedIds(&buffer), 0..) |id, index| {
        if (index > 0) writer.writeByte('-') catch unreachable;
        writer.print("{d}", .{id}) catch unreachable;
    }
    if (border_key) |key| writer.print("-{x:0>16}", .{key}) catch unreachable;
    writer.writeAll(EXTENSION) catch unreachable;
    name.length = writer.buffered().len;
    return name;
}

/// Whether fileName could have given `name`, so nothing else in the folder is taken for a saved map.
pub fn isFileName(name: []const u8) bool {
    if (!std.mem.endsWith(u8, name, EXTENSION)) return false;
    var parts = std.mem.splitScalar(u8, name[0 .. name.len - EXTENSION.len], '-');
    var region_count: usize = 0;
    while (parts.next()) |part| {
        if (part.len == KEY_DIGITS and region_count > 0) return parts.next() == null and isAll(part, std.ascii.isHex);
        if (part.len != REGION_ID_DIGITS or !isAll(part, std.ascii.isDigit)) return false;
        region_count += 1;
    }
    return region_count <= layout.MAX_REGIONS;
}

/// Caller frees.
/// `system_ids`: CCP's, in the order of `places`.
/// `places`: as Spread.places.
pub fn toJson(allocator: std.mem.Allocator, system_ids: []const u32, places: []const Vector) ![]u8 {
    const systems = try allocator.alloc(SavedPlace, system_ids.len);
    defer allocator.free(systems);
    for (systems, system_ids, places) |*system, id, place| system.* = .{ .id = id, .x = stepsOf(place[0]), .y = stepsOf(place[1]) };
    return std.json.Stringify.valueAlloc(allocator, File{
        .version = FILE_VERSION,
        .universe = universe_mod.fingerprint(),
        .method = METHOD,
        .systems = systems,
    }, .{});
}

/// Sets `places` from what toJson wrote; false, with `places` untouched, when it's out of date or of other systems.
/// `system_ids`: CCP's, in the order `places` are wanted.
pub fn readJson(allocator: std.mem.Allocator, json_text: []const u8, system_ids: []const u32, places: []Vector) !bool {
    const parsed = try std.json.parseFromSlice(File, allocator, json_text, .{ .ignore_unknown_fields = true });
    defer parsed.deinit();
    const file = &parsed.value;
    if (file.version != FILE_VERSION or file.method != METHOD or file.universe != universe_mod.fingerprint()) return false;
    if (file.systems.len != system_ids.len) return false;
    for (file.systems, system_ids) |system, id| {
        if (system.id != id) return false;
    }
    for (file.systems, places) |system, *place| {
        const steps: Vector = .{ @floatFromInt(system.x), @floatFromInt(system.y) };
        place.* = steps / @as(Vector, @splat(SHARE_STEPS));
    }
    return true;
}

fn stepsOf(share: f32) u16 {
    return @intFromFloat(@round(std.math.clamp(share, 0, 1) * SHARE_STEPS));
}

fn isAll(text: []const u8, is_one: *const fn (u8) bool) bool {
    for (text) |char| {
        if (!is_one(char)) return false;
    }
    return true;
}

const testing = std.testing;
const spreading = @import("spreading.zig");

const TEST_IDS = [_]u32{ 30002187, 30000142, 30002659 };
const TEST_PLACES = [_]Vector{ .{ 0, 1 }, .{ 0.12345, 0.98765 }, .{ 0.5, 0.25 } };

fn regionsNamed(names: []const []const u8) !Regions {
    var regions: Regions = .{};
    for (names) |name| {
        for (0..universe_mod.REGION_COUNT) |index| {
            if (std.mem.eql(u8, universe_mod.regionName(.fromInt(index)), name)) try testing.expect(regions.add(.fromInt(index)));
        }
    }
    try testing.expectEqual(names.len, regions.count);
    return regions;
}

/// `file` as JSON; the caller frees it.
fn testJson(file: File) ![]u8 {
    return std.json.Stringify.valueAlloc(testing.allocator, file, .{});
}

test "a saved map comes back with every system in its place" {
    const json_text = try toJson(testing.allocator, &TEST_IDS, &TEST_PLACES);
    defer testing.allocator.free(json_text);
    var places: [TEST_IDS.len]Vector = undefined;
    try testing.expect(try readJson(testing.allocator, json_text, &TEST_IDS, &places));
    for (places, TEST_PLACES) |place, expected| try testing.expect(@reduce(.Max, @abs(place - expected)) <= 1 / SHARE_STEPS);
}

test "the largest map fits a file" {
    const ids: [spreading.MAX_SYSTEMS]u32 = @splat(std.math.maxInt(u32));
    const places: [spreading.MAX_SYSTEMS]Vector = @splat(@splat(1));
    const json_text = try toJson(testing.allocator, &ids, &places);
    defer testing.allocator.free(json_text);
    try testing.expect(json_text.len < MAX_FILE_SIZE);
}

test "a map saved by another version, for other map data or by another method is out of date" {
    const systems = [_]SavedPlace{.{ .id = TEST_IDS[0], .x = 1, .y = 1 }};
    const current: File = .{ .version = FILE_VERSION, .universe = universe_mod.fingerprint(), .method = METHOD, .systems = &systems };
    var files: [4]File = @splat(current);
    files[1].version += 1;
    files[2].universe +%= 1;
    files[3].method +%= 1;
    for (files, 0..) |file, index| {
        const json_text = try testJson(file);
        defer testing.allocator.free(json_text);
        var places: [1]Vector = undefined;
        try testing.expectEqual(index == 0, try readJson(testing.allocator, json_text, TEST_IDS[0..1], &places));
    }
}

test "a map of other systems, more or fewer is refused and sets nothing" {
    const json_text = try toJson(testing.allocator, &TEST_IDS, &TEST_PLACES);
    defer testing.allocator.free(json_text);
    const unset: Vector = @splat(-1);
    var places: [TEST_IDS.len + 1]Vector = @splat(unset);
    const swapped = [_]u32{ TEST_IDS[0], TEST_IDS[2], TEST_IDS[1] };
    const more = TEST_IDS ++ [_]u32{30002510};
    for ([_][]const u32{ &swapped, &more, TEST_IDS[0..2], &.{} }) |ids| {
        try testing.expect(!try readJson(testing.allocator, json_text, ids, places[0..ids.len]));
    }
    for (places) |place| try testing.expectEqual(unset, place);
}

test "a damaged file is an error rather than a map" {
    const json_text = try toJson(testing.allocator, &TEST_IDS, &TEST_PLACES);
    defer testing.allocator.free(json_text);
    var places: [TEST_IDS.len]Vector = undefined;
    for ([_][]const u8{ "", json_text[0 .. json_text.len / 2], "{\"systems\":[{\"id\":1,\"x\":70000,\"y\":0}]}", "{\"systems\":[{\"id\":1,\"x\":-1,\"y\":0}]}" }) |damaged| {
        try testing.expect(std.meta.isError(readJson(testing.allocator, damaged, &TEST_IDS, &places)));
    }
}

test "a file is named for its regions, whichever was picked first, and for the border systems they show with" {
    const regions = try regionsNamed(&.{ "The Forge", "Derelik" });
    const reversed = try regionsNamed(&.{ "Derelik", "The Forge" });
    try testing.expectEqualStrings("10000001-10000002.json", fileName(&regions, null).slice());
    try testing.expectEqualStrings("10000001-10000002.json", fileName(&reversed, null).slice());
    try testing.expectEqualStrings("10000001-10000002-0000000000abcdef.json", fileName(&regions, 0xABCDEF).slice());
}

test "only the app's own names are taken for saved maps" {
    const regions = try regionsNamed(&.{ "The Forge", "Derelik", "Delve", "Fountain" });
    try testing.expect(isFileName(fileName(&regions, null).slice()));
    try testing.expect(isFileName(fileName(&regions, std.math.maxInt(u64)).slice()));
    for ([_][]const u8{
        "",
        ".json",
        "notes.json",
        "2026-12-30.json",
        "10000001-10000002.txt",
        "10000001-10000002.json.1f.tmp",
        "0000000000abcdef.json",
        "10000001-0000000000abcdef-10000002.json",
        "10000001-10000002-10000003-10000004-10000005.json",
        "+1000001-10000002.json",
    }) |name| try testing.expect(!isFileName(name));
}
