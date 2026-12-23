//! Which parts of EVE's settings files are the window layout and the overview, and copying them between files; no I/O.
const std = @import("std");
const marshal = @import("marshal.zig");

const Dict = marshal.Dict;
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
