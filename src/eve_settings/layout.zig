//! Which parts of EVE's settings files are the window layout and the overview: copying them between files, and telling when they changed; no I/O.
const std = @import("std");
const marshal = @import("marshal.zig");

const Dict = marshal.Dict;
const Sha256 = std.crypto.hash.sha2.Sha256;
const Value = marshal.Value;

/// Single settings, unlike the parts' whole sections, are picked out of this one.
const UI_SECTION = "ui";

pub const Part = enum {
    /// A character's windows, stacks and neocom, in core_char_<id>.dat.
    windows,
    /// An account's overview, which its characters share, in core_user_<id>.dat.
    overview,

    fn sections(self: Part) []const []const u8 {
        return switch (self) {
            .windows => &.{ "windows", "dockPanels" },
            .overview => &.{ "overview", "defaultoverview", "tabgroups" },
        };
    }

    fn hasUiSetting(self: Part, name: []const u8) bool {
        switch (self) {
            .windows => {
                if (std.mem.startsWith(u8, name, "InfoPanelModes_")) return true;
                for ([_][]const u8{ "neocomWidth", "neocomSizeLocked", "shipHudNew_dragOffset", "fightersDetachedPosition", "mapDirectionPanelEmbedded", "mapProbePanelEmbedded" }) |setting| {
                    if (std.mem.eql(u8, name, setting)) return true;
                }
                return false;
            },
            .overview => return std.mem.eql(u8, name, "overviewProfileName"),
        }
    }
};

/// Equal for two files whose `part` is the same, whenever each was saved.
pub const Fingerprint = [Sha256.digest_length]u8;

/// `to` with its `part` replaced by `from`'s and everything else kept; what `from` lacks stays too. Made in `arena`, borrowing from both.
pub fn copy(arena: std.mem.Allocator, part: Part, from: Dict, to: Dict) !Dict {
    var result = to;
    for (part.sections()) |section| {
        if (from.get(section)) |value| result = try result.with(arena, section, value);
    }
    const source_ui = contents(from.get(UI_SECTION) orelse return result) orelse return result;
    const ui = result.get(UI_SECTION) orelse return result;
    var target_ui = contents(ui) orelse return result;
    for (source_ui.entries) |entry| {
        const name = switch (entry.key) {
            .bytes => |name| name,
            else => continue,
        };
        if (part.hasUiSetting(name)) target_ui = try target_ui.with(arena, name, entry.value);
    }
    return result.with(arena, UI_SECTION, try withContents(arena, ui, target_ui));
}

/// `from`'s `part` alone, to copy into a file later. Made in `arena`, borrowing from `from`.
pub fn extract(arena: std.mem.Allocator, part: Part, from: Dict) !Dict {
    // copy fills a section of single settings only where there is one.
    return copy(arena, part, from, .{ .entries = &.{.{ .value = .{ .dict = .{ .entries = &.{} } }, .key = .{ .bytes = UI_SECTION } }} });
}

/// `arena`: scratch.
pub fn fingerprint(arena: std.mem.Allocator, part: Part, file: Dict) !Fingerprint {
    var hasher: Sha256 = .init(.{});
    for (part.sections()) |section| {
        try addValue(arena, &hasher, .{ .bytes = section });
        try addValue(arena, &hasher, file.get(section) orelse .none);
    }
    var settings: std.ArrayList(Dict.Entry) = .empty;
    if (file.get(UI_SECTION)) |section| {
        const ui: Dict = contents(section) orelse .{ .entries = &.{} };
        for (ui.entries) |entry| {
            const name = switch (entry.key) {
                .bytes => |name| name,
                else => continue,
            };
            if (part.hasUiSetting(name)) try settings.append(arena, entry);
        }
    }
    try addValue(arena, &hasher, .{ .dict = .{ .entries = settings.items } });
    return hasher.finalResult();
}

/// Every save dates each section and setting anew, and may reorder a dictionary, so neither counts.
fn addValue(arena: std.mem.Allocator, hasher: *Sha256, value: Value) std.mem.Allocator.Error!void {
    if (withoutTime(value)) |dated| return addValue(arena, hasher, dated);
    hasher.update(&.{@backingInt(std.meta.activeTag(value))});
    switch (value) {
        .none => {},
        .boolean => |boolean| hasher.update(&.{@intFromBool(boolean)}),
        .int => |int| hasher.update(std.mem.asBytes(&std.mem.nativeToLittle(i64, int))),
        .float => |bits| hasher.update(std.mem.asBytes(&std.mem.nativeToLittle(u64, bits))),
        .var_int, .token, .bytes, .utf8, .utf16 => |content| {
            addCount(hasher, content.len);
            hasher.update(content);
        },
        .tuple, .list => |items| {
            addCount(hasher, items.len);
            for (items) |item| try addValue(arena, hasher, item);
        },
        .dict => |dict| {
            const hashes = try arena.alloc(Fingerprint, dict.entries.len);
            for (dict.entries, hashes) |entry, *hash| hash.* = try pairFingerprint(arena, entry.key, entry.value);
            std.mem.sortUnstable(Fingerprint, hashes, {}, struct {
                fn lessThan(_: void, first: Fingerprint, second: Fingerprint) bool {
                    return std.mem.lessThan(u8, &first, &second);
                }
            }.lessThan);
            addCount(hasher, hashes.len);
            for (hashes) |*hash| hasher.update(hash);
        },
        .instance => |instance| {
            try addValue(arena, hasher, instance.class);
            try addValue(arena, hasher, instance.state);
        },
        .substructure => |inner| try addValue(arena, hasher, inner.*),
        .reduce => |reduce| {
            hasher.update(&.{@intFromBool(reduce.is_new_object)});
            try addValue(arena, hasher, reduce.header);
            try addValue(arena, hasher, .{ .list = reduce.items });
            addCount(hasher, reduce.pairs.len);
            for (reduce.pairs) |pair| {
                for (pair) |item| try addValue(arena, hasher, item);
            }
        },
    }
}

fn pairFingerprint(arena: std.mem.Allocator, key: Value, value: Value) !Fingerprint {
    var hasher: Sha256 = .init(.{});
    try addValue(arena, &hasher, key);
    try addValue(arena, &hasher, value);
    return hasher.finalResult();
}

fn addCount(hasher: *Sha256, count: usize) void {
    hasher.update(std.mem.asBytes(&std.mem.nativeToLittle(u64, count)));
}

/// What a pair of a save time and a value holds; null for anything else.
fn withoutTime(value: Value) ?Value {
    return switch (value) {
        .tuple => |pair| if (pair.len == 2 and pair[0] == .var_int) pair[1] else null,
        else => null,
    };
}

/// A section's settings: usually the second of a pair, after when it was saved.
fn contents(section: Value) ?Dict {
    switch (section) {
        .dict => |dict| return dict,
        .tuple => |pair| {
            if (pair.len != 2) return null;
            return switch (pair[1]) {
                .dict => |dict| dict,
                else => null,
            };
        },
        else => return null,
    }
}

/// `section` as `contents` reads it, holding `dict` instead.
fn withContents(arena: std.mem.Allocator, section: Value, dict: Dict) !Value {
    switch (section) {
        .tuple => |pair| return .{ .tuple = try arena.dupe(Value, &.{ pair[0], .{ .dict = dict } }) },
        else => return .{ .dict = dict },
    }
}

const testing = std.testing;

fn testFile(arena: std.mem.Allocator, width: i64, notes: []const u8, section: []const u8) !Dict {
    var ui: Dict = .{ .entries = &.{} };
    ui = try ui.with(arena, "neocomWidth", .{ .int = width });
    ui = try ui.with(arena, "overviewProfileName", .{ .int = width });
    ui = try ui.with(arena, "notes", .{ .bytes = notes });
    var root: Dict = .{ .entries = &.{} };
    root = try root.with(arena, section, .{ .tuple = try arena.dupe(Value, &.{ .{ .var_int = &.{1} }, .{ .int = width } }) });
    root = try root.with(arena, UI_SECTION, .{ .tuple = try arena.dupe(Value, &.{ .{ .var_int = try arena.dupe(u8, &.{@intCast(width)}) }, .{ .dict = ui } }) });
    return root;
}

test "copying the windows leaves every other setting alone" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const from = try testFile(arena.allocator(), 5, "main", "windows");
    const to = try testFile(arena.allocator(), 1, "alt", "windows");
    const copied = try copy(arena.allocator(), .windows, from, to);
    try testing.expectEqualDeep(from.get("windows"), copied.get("windows"));
    const ui = contents(copied.get(UI_SECTION).?).?;
    try testing.expectEqual(5, ui.get("neocomWidth").?.int);
    try testing.expectEqual(1, ui.get("overviewProfileName").?.int);
    try testing.expectEqualStrings("alt", ui.get("notes").?.bytes);
    // When the section was saved stays the target's.
    try testing.expectEqualSlices(u8, &.{1}, copied.get(UI_SECTION).?.tuple[0].var_int);
    try testing.expectEqual(1, to.get("windows").?.tuple[1].int);
}

test "copying the overview takes the overview's sections and profile name" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const from = try testFile(arena.allocator(), 5, "main", "overview");
    const to = try testFile(arena.allocator(), 1, "alt", "windows");
    const copied = try copy(arena.allocator(), .overview, from, to);
    try testing.expectEqualDeep(from.get("overview"), copied.get("overview"));
    try testing.expectEqualDeep(to.get("windows"), copied.get("windows"));
    const ui = contents(copied.get(UI_SECTION).?).?;
    try testing.expectEqual(5, ui.get("overviewProfileName").?.int);
    try testing.expectEqual(1, ui.get("neocomWidth").?.int);
}

test "an extracted part holds nothing else, and counts as the same" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const from = try testFile(arena, 5, "main", "windows");
    const extracted = try extract(arena, .windows, from);
    try testing.expectEqual(try fingerprint(arena, .windows, from), try fingerprint(arena, .windows, extracted));
    try testing.expectEqual(1, contents(extracted.get(UI_SECTION).?).?.entries.len);
    const to = try testFile(arena, 1, "alt", "windows");
    try testing.expectEqualDeep(try copy(arena, .windows, from, to), try copy(arena, .windows, extracted, to));
}

test "a file with nothing to copy changes nothing" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const to = try testFile(arena.allocator(), 1, "alt", "windows");
    try testing.expectEqualDeep(to, try copy(arena.allocator(), .windows, .{ .entries = &.{} }, to));
}

test "a section saved without a time is copied into too" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const from = try testFile(arena.allocator(), 5, "main", "windows");
    const to: Dict = .{ .entries = &.{.{ .value = .{ .dict = .{ .entries = &.{} } }, .key = .{ .bytes = UI_SECTION } }} };
    const copied = try copy(arena.allocator(), .windows, from, to);
    try testing.expectEqual(5, contents(copied.get(UI_SECTION).?).?.get("neocomWidth").?.int);
    try testing.expectEqual(1, contents(copied.get(UI_SECTION).?).?.entries.len);
}

test "a fingerprint follows its own part, not when it was saved or in what order" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const file = try testFile(arena, 5, "main", "windows");
    const saved_later = blk: {
        var ui: Dict = .{ .entries = &.{} };
        ui = try ui.with(arena, "notes", .{ .bytes = "other notes" });
        ui = try ui.with(arena, "overviewProfileName", .{ .int = 9 });
        ui = try ui.with(arena, "neocomWidth", .{ .tuple = &.{ .{ .var_int = &.{7} }, .{ .int = 5 } } });
        var root: Dict = .{ .entries = &.{} };
        root = try root.with(arena, UI_SECTION, .{ .tuple = try arena.dupe(Value, &.{ .{ .var_int = &.{99} }, .{ .dict = ui } }) });
        break :blk try root.with(arena, "windows", .{ .tuple = &.{ .{ .var_int = &.{2} }, .{ .int = 5 } } });
    };
    const before = try fingerprint(arena, .windows, file);
    try testing.expectEqual(before, try fingerprint(arena, .windows, saved_later));
    try testing.expect(!std.mem.eql(u8, &before, &try fingerprint(arena, .windows, try testFile(arena, 6, "main", "windows"))));
    try testing.expect(!std.mem.eql(u8, &try fingerprint(arena, .overview, file), &try fingerprint(arena, .overview, saved_later)));
}
