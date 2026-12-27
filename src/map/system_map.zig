//! What the map can show around one system in place of its regions: Range View or Jump Tree; no I/O.
const std = @import("std");
const jump_range = @import("jump_range.zig");
const jump_tree = @import("jump_tree.zig");
const universe = @import("universe.zig");

const JumpTree = jump_tree.JumpTree;
const Reach = jump_range.Reach;
const SystemIndex = universe.SystemIndex;

pub const SystemMap = union(enum) {
    /// Range View: what a ship can jump to, by true distance.
    range: Reach,
    /// Jump Tree: what's a few gate jumps out.
    tree: JumpTree,

    pub fn origin(self: *const SystemMap) SystemIndex {
        return switch (self.*) {
            .range => |*reach| reach.origin,
            .tree => |*tree| tree.origin,
        };
    }

    /// The origin included.
    pub fn covers(self: *const SystemMap, system: SystemIndex) bool {
        return switch (self.*) {
            .range => |*reach| reach.covers(system),
            .tree => |*tree| tree.covers(system),
        };
    }

    /// How many systems it shows around its origin.
    pub fn count(self: *const SystemMap) usize {
        return switch (self.*) {
            .range => |*reach| reach.count,
            .tree => |*tree| tree.count(),
        };
    }

    pub fn eql(self: *const SystemMap, other: *const SystemMap) bool {
        return switch (self.*) {
            .range => |*reach| other.* == .range and reach.eql(&other.range),
            .tree => |*tree| other.* == .tree and tree.eql(&other.tree),
        };
    }

    /// Only what picks the systems, as they follow from it.
    pub fn hash(self: *const SystemMap, hasher: *std.hash.Wyhash) void {
        hasher.update(std.mem.asBytes(&std.meta.activeTag(self.*)));
        hasher.update(std.mem.asBytes(&self.origin()));
        switch (self.*) {
            .range => |*reach| hasher.update(std.mem.asBytes(&reach.ship)),
            .tree => |*tree| hasher.update(std.mem.asBytes(&tree.jumps)),
        }
    }
};

const testing = std.testing;

fn hashOf(shown: *const SystemMap) u64 {
    var hasher: std.hash.Wyhash = .init(0);
    shown.hash(&hasher);
    return hasher.final();
}

test "a system map differs by its kind, its origin and how far it goes" {
    const jita = universe.findSystem("Jita").?;
    const amarr = universe.findSystem("Amarr").?;
    const maps = [_]SystemMap{
        .{ .range = .measure(jita, .titan) },
        .{ .range = .measure(jita, .black_ops) },
        .{ .tree = .measure(jita, 2) },
        .{ .tree = .measure(jita, 3) },
        .{ .tree = .measure(amarr, 2) },
    };
    for (&maps, 0..) |*first, first_index| {
        for (&maps, 0..) |*second, second_index| {
            try testing.expectEqual(first_index == second_index, first.eql(second));
            try testing.expectEqual(first_index == second_index, hashOf(first) == hashOf(second));
        }
    }
}

test "a system map covers its origin, but doesn't count it" {
    const jita = universe.findSystem("Jita").?;
    const tree: SystemMap = .{ .tree = .measure(jita, 1) };
    try testing.expect(tree.covers(jita));
    try testing.expect(tree.covers(universe.findSystem("Perimeter").?));
    try testing.expect(!tree.covers(universe.findSystem("Amarr").?));
    try testing.expectEqual(7, tree.count());
}
