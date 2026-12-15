//! The tray menu numbered as dbusmenu shows it: one ID per item and separator, and labels with their underscores kept; no I/O.
const std = @import("std");

/// One item of the numbered menu, at the index that is its dbusmenu ID.
pub fn Node(comptime Entry: type) type {
    return struct {
        /// Null for the root, at index 0, and for a separator.
        entry: ?*const Entry,
        /// Its children's IDs, in order; empty but for the root and an entry with a submenu.
        children: []const i32,
    };
}

/// Numbered depth first, with a separator after each `has_rule_below` entry but its list's last; allocated in `arena`.
/// `Entry`: has `submenu: ?[]const Entry` and `has_rule_below: bool`.
pub fn flatten(comptime Entry: type, arena: std.mem.Allocator, entries: []const Entry) ![]const Node(Entry) {
    var nodes: std.ArrayList(Node(Entry)) = .empty;
    try nodes.append(arena, .{ .entry = null, .children = &.{} });
    // appendList can move nodes.items, so the root is looked up after it returns.
    const children = try appendList(Entry, arena, &nodes, entries);
    nodes.items[0].children = children;
    return nodes.items;
}

/// dbusmenu reads a single underscore as a mnemonic, so each is doubled; allocated in `arena`.
pub fn escapeLabel(arena: std.mem.Allocator, label: []const u8) ![:0]const u8 {
    var escaped: std.ArrayList(u8) = .empty;
    for (label) |character| {
        if (character == '_') try escaped.append(arena, '_');
        try escaped.append(arena, character);
    }
    return escaped.toOwnedSliceSentinel(arena, 0);
}

/// The IDs `entries` were given.
fn appendList(comptime Entry: type, arena: std.mem.Allocator, nodes: *std.ArrayList(Node(Entry)), entries: []const Entry) ![]const i32 {
    var ids: std.ArrayList(i32) = .empty;
    for (entries, 0..) |*entry, index| {
        const id: i32 = @intCast(nodes.items.len);
        try ids.append(arena, id);
        try nodes.append(arena, .{ .entry = entry, .children = &.{} });
        if (entry.submenu) |submenu| {
            const children = try appendList(Entry, arena, nodes, submenu);
            nodes.items[@intCast(id)].children = children;
        }
        if (entry.has_rule_below and index + 1 < entries.len) {
            try ids.append(arena, @intCast(nodes.items.len));
            try nodes.append(arena, .{ .entry = null, .children = &.{} });
        }
    }
    return ids.items;
}

const testing = std.testing;

const TestEntry = struct {
    label: []const u8,
    has_rule_below: bool = false,
    submenu: ?[]const TestEntry = null,
};

test "flatten numbers a submenu's items before the entries after it" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const profiles = [_]TestEntry{ .{ .label = "Main" }, .{ .label = "Alt" } };
    const entries = [_]TestEntry{ .{ .label = "Settings" }, .{ .label = "Load Profile", .submenu = &profiles }, .{ .label = "Exit" } };
    const nodes = try flatten(TestEntry, arena.allocator(), &entries);
    try testing.expectEqual(6, nodes.len);
    try testing.expectEqualSlices(i32, &.{ 1, 2, 5 }, nodes[0].children);
    try testing.expectEqualSlices(i32, &.{ 3, 4 }, nodes[2].children);
    try testing.expectEqualStrings("Alt", nodes[4].entry.?.label);
    try testing.expectEqualStrings("Exit", nodes[5].entry.?.label);
}

test "flatten puts a separator after a ruled entry, but not after the last" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const entries = [_]TestEntry{ .{ .label = "Clear", .has_rule_below = true }, .{ .label = "Exit", .has_rule_below = true } };
    const nodes = try flatten(TestEntry, arena.allocator(), &entries);
    try testing.expectEqual(4, nodes.len);
    try testing.expectEqualSlices(i32, &.{ 1, 2, 3 }, nodes[0].children);
    try testing.expectEqual(null, nodes[2].entry);
    try testing.expectEqualStrings("Exit", nodes[3].entry.?.label);
}

test "flatten keeps the root's children when the menu outgrows its first allocation" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const entries: [40]TestEntry = @splat(.{ .label = "Item" });
    const nodes = try flatten(TestEntry, arena.allocator(), &entries);
    try testing.expectEqual(41, nodes.len);
    try testing.expectEqual(40, nodes[0].children.len);
}

test "escapeLabel doubles each underscore" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    try testing.expectEqualStrings("my__main__profile", try escapeLabel(arena.allocator(), "my_main_profile"));
    try testing.expectEqualStrings("Exit", try escapeLabel(arena.allocator(), "Exit"));
}
