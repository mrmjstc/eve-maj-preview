//! Copy rules: which characters get another's EVE window layout and overview, and whether they get it by themselves.
const std = @import("std");
const wire = @import("wire.zig");
const hotkeys = @import("hotkeys.zig");
const strings = @import("../util/strings.zig");

const HotkeyGroup = hotkeys.HotkeyGroup;

pub const CopyRule = struct {
    name: []const u8 = "",
    enabled: bool = true,
    /// Copies whenever `source` changes, rather than only on Copy Now.
    automatic: bool = true,
    /// The character copied from, by name, or by ID while its name isn't known; empty until one is picked.
    source: []const u8 = "",
    /// Every character with settings, whatever `groups` and `characters` list.
    copies_to_everyone: bool = true,
    /// Hotkey group names, since a group's id isn't saved; every member gets the copy.
    groups: std.ArrayList([]const u8) = .empty,
    /// Named as `source` is, beside the groups' members.
    characters: std.ArrayList([]const u8) = .empty,
    /// Never copied to, even as a member of a group.
    left_out_characters: std.ArrayList([]const u8) = .empty,
    copies_overview: bool = true,
    copies_window_layout: bool = true,
    /// An automatic rule's source gets back the window layout it had on the monitors now connected, which the rule then copies.
    keeps_layout_per_setup: bool = true,
    /// In each of the server's EVE settings profiles, rather than only the one the source last played with.
    copies_to_all_profiles: bool = false,
    /// The dialog's handle across renames and reorders; 0 until assigned (see config/patch.zig).
    id: u32 = 0,

    pub const runtime_fields = .{"id"};

    pub const Wire = wire.Wire(CopyRule);

    pub fn groupIndex(self: *const CopyRule, group_name: []const u8) ?usize {
        return strings.indexOfString(self.groups.items, group_name);
    }

    /// Whom it lists, each once: its groups' current members, then its own characters; empty while it copies to everyone. In `arena`, borrowing the names.
    pub fn listedTargets(self: *const CopyRule, arena: std.mem.Allocator, hotkey_groups: []const HotkeyGroup) ![]const []const u8 {
        if (self.copies_to_everyone) return &.{};
        var names: std.array_hash_map.String(void) = .empty;
        for (hotkey_groups) |group| {
            if (self.groupIndex(group.name) == null) continue;
            for (group.characters.items) |name| try names.put(arena, name, {});
        }
        for (self.characters.items) |name| try names.put(arena, name, {});
        return names.keys();
    }
};

const testing = std.testing;

fn testList(items: []const []const u8) std.ArrayList([]const u8) {
    return .fromOwnedSlice(@constCast(items));
}

test "a rule lists its groups' members and its own characters, each once" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const groups = [_]HotkeyGroup{
        .{ .name = "Miners", .characters = testList(&.{ "Alpha", "Beta" }) },
        .{ .name = "Scouts", .characters = testList(&.{"Gamma"}) },
        .{ .name = "Haulers", .characters = testList(&.{ "Beta", "Delta" }) },
    };
    const rule: CopyRule = .{ .copies_to_everyone = false, .groups = testList(&.{ "Haulers", "Miners", "Gone" }), .characters = testList(&.{ "Alpha", "Echo" }) };
    const names = try rule.listedTargets(arena.allocator(), &groups);
    try testing.expectEqualDeep(@as([]const []const u8, &.{ "Alpha", "Beta", "Delta", "Echo" }), names);
}

test "a rule for everyone lists nobody" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const groups = [_]HotkeyGroup{.{ .name = "Miners", .characters = testList(&.{"Alpha"}) }};
    const rule: CopyRule = .{ .groups = testList(&.{"Miners"}) };
    try testing.expectEqual(0, (try rule.listedTargets(arena.allocator(), &groups)).len);
}
