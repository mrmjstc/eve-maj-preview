//! Characters kept by name until the app exits: those excluded from cycling, and those given a check mark.
const std = @import("std");
const strings = @import("../util/strings.zig");

/// Not saved, and independent of the hotkey manager and profile, so a Save or profile switch keeps them.
pub const Exclusions = struct {
    allocator: std.mem.Allocator,
    /// In the order they were added, which Next/Previous Excluded follows for exclusions; owned.
    names: std.ArrayList([]const u8) = .empty,

    pub fn init(allocator: std.mem.Allocator) Exclusions {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *Exclusions) void {
        for (self.names.items) |name| self.allocator.free(name);
        self.names.deinit(self.allocator);
    }

    pub fn contains(self: *const Exclusions, character_name: []const u8) bool {
        return strings.indexOfString(self.names.items, character_name) != null;
    }

    pub fn clear(self: *Exclusions) void {
        for (self.names.items) |name| self.allocator.free(name);
        self.names.clearRetainingCapacity();
    }

    /// Returns whether the character was listed.
    pub fn remove(self: *Exclusions, character_name: []const u8) bool {
        const index = strings.indexOfString(self.names.items, character_name) orelse return false;
        self.allocator.free(self.names.orderedRemove(index));
        return true;
    }

    /// Returns whether the character is now listed.
    pub fn toggle(self: *Exclusions, character_name: []const u8) !bool {
        if (self.remove(character_name)) return false;
        const owned = try self.allocator.dupe(u8, character_name);
        errdefer self.allocator.free(owned);
        try self.names.append(self.allocator, owned);
        return true;
    }
};

const testing = std.testing;

test "toggle excludes a character, then includes them again" {
    var exclusions: Exclusions = .init(testing.allocator);
    defer exclusions.deinit();

    try testing.expect(try exclusions.toggle("Pilot A"));
    try testing.expect(exclusions.contains("Pilot A"));
    try testing.expect(!try exclusions.toggle("Pilot A"));
    try testing.expect(!exclusions.contains("Pilot A"));
}

test "names keep the order characters were excluded in" {
    var exclusions: Exclusions = .init(testing.allocator);
    defer exclusions.deinit();

    _ = try exclusions.toggle("Pilot B");
    _ = try exclusions.toggle("Pilot A");
    _ = try exclusions.toggle("Pilot C");
    _ = try exclusions.toggle("Pilot A");

    try testing.expectEqual(2, exclusions.names.items.len);
    try testing.expectEqualStrings("Pilot B", exclusions.names.items[0]);
    try testing.expectEqualStrings("Pilot C", exclusions.names.items[1]);
}

test "remove only reports a character that was excluded" {
    var exclusions: Exclusions = .init(testing.allocator);
    defer exclusions.deinit();

    _ = try exclusions.toggle("Pilot A");
    try testing.expect(exclusions.remove("Pilot A"));
    try testing.expect(!exclusions.contains("Pilot A"));
    try testing.expect(!exclusions.remove("Pilot A"));
}
