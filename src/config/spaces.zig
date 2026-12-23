//! Thumbnail spaces: screen regions that the thumbnails of chosen hotkey groups, login-screen clients or unassigned characters auto-fit into.
const std = @import("std");
const types = @import("types.zig");
const wire = @import("wire.zig");
const ranges_mod = @import("ranges.zig");
const monitor_setups = @import("monitor_setups.zig");
const strings = @import("../util/strings.zig");

pub const LOGIN_SCREEN_NAME = "Login Screen";
const UNASSIGNED_NAME = "Unassigned";

const REGION_RANGES = .{
    .x = ranges_mod.SCREEN_X,
    .y = ranges_mod.SCREEN_Y,
    .width = .{ 1, ranges_mod.SCREEN_X[1] - ranges_mod.SCREEN_X[0] },
    .height = .{ 1, ranges_mod.SCREEN_Y[1] - ranges_mod.SCREEN_Y[0] },
};

/// A space's region on a monitor setup that isn't in use.
pub const SpacePlaces = struct {
    setup: monitor_setups.SetupId = .{},
    x: ?i32 = null,
    y: ?i32 = null,
    width: ?i32 = null,
    height: ?i32 = null,

    pub const ranges = REGION_RANGES;

    pub fn validate(self: *SpacePlaces) void {
        ranges_mod.clamp(SpacePlaces, self);
    }
};

pub const ThumbnailSpace = struct {
    name: []const u8 = "",
    enabled: bool = true,
    /// Hotkey group names, since a group's id isn't saved; a character in any of them belongs here.
    groups: std.ArrayList([]const u8) = .empty,
    /// Marks the Login Screen space, which holds clients still at the login screen.
    holds_login_screen: bool = false,
    /// Marks the Unassigned space, which holds characters no other active space holds.
    holds_unassigned: bool = false,
    /// Takes characters no space holds, after its own; the first such space wins, unless the Unassigned space is active.
    takes_unassigned: bool = false,
    /// Login-screen clients fill in last, in the first space with this on, unless the Login Screen space is active.
    takes_login_screen: bool = false,
    x: ?i32 = null,
    y: ?i32 = null,
    width: ?i32 = null,
    height: ?i32 = null,
    direction: types.RegionFitDirection = .RowFirst_LTR_TTB,
    order: types.RegionFitOrder = .characters,
    spacing: i32 = 0,
    /// Stops cells growing past the configured thumbnail size, leaving the rest of the region empty.
    limit_to_thumbnail_size: bool = false,
    /// Its regions on the other monitor setups; the fields above hold that of the one in use, see Config.places_setup.
    setup_places: std.ArrayList(SpacePlaces) = .empty,
    /// The dialog's handle across renames and reorders; 0 until assigned (see config/patch.zig).
    id: u32 = 0,

    pub const runtime_fields = .{"id"};

    pub const ranges = .{
        .x = REGION_RANGES.x,
        .y = REGION_RANGES.y,
        .width = REGION_RANGES.width,
        .height = REGION_RANGES.height,
        .spacing = .{ 0, 200 },
    };

    pub fn groupIndex(self: *const ThumbnailSpace, group_name: []const u8) ?usize {
        return strings.indexOfString(self.groups.items, group_name);
    }

    /// The English name of a special space, which it shows whatever name it was saved with; null for the rest.
    pub fn specialName(self: *const ThumbnailSpace) ?[]const u8 {
        if (self.holds_login_screen) return LOGIN_SCREEN_NAME;
        if (self.holds_unassigned) return UNASSIGNED_NAME;
        return null;
    }

    pub fn validate(self: *ThumbnailSpace) void {
        ranges_mod.clamp(ThumbnailSpace, self);
        for (self.setup_places.items) |*places| places.validate();
    }

    pub const Wire = wire.Wire(ThumbnailSpace);
};

/// Adds the Login Screen and Unassigned spaces, off, when missing, so every profile has both.
pub fn ensureSpecialSpaces(allocator: std.mem.Allocator, list: *std.ArrayList(ThumbnailSpace)) !void {
    if (!hasSpace(list.items, "holds_login_screen")) {
        const name = try allocator.dupe(u8, LOGIN_SCREEN_NAME);
        errdefer allocator.free(name);
        try list.insert(allocator, 0, .{ .name = name, .enabled = false, .holds_login_screen = true });
    }
    if (!hasSpace(list.items, "holds_unassigned")) {
        const name = try allocator.dupe(u8, UNASSIGNED_NAME);
        errdefer allocator.free(name);
        try list.insert(allocator, @min(1, list.items.len), .{ .name = name, .enabled = false, .holds_unassigned = true });
    }
}

/// Login Screen, then Unassigned, then the rest in their order.
pub fn keepSpecialSpacesFirst(list: []ThumbnailSpace) void {
    var front: usize = 0;
    inline for (.{ "holds_login_screen", "holds_unassigned" }) |mark| {
        if (indexOfSpace(list[front..], mark)) |offset| {
            std.mem.rotate(ThumbnailSpace, list[front .. front + offset + 1], offset);
            front += 1;
        }
    }
}

/// Only the first space marked as each special space keeps the mark, and a space is at most one of them.
pub fn keepOneOfEachSpecialSpace(list: []ThumbnailSpace) void {
    var has_login_screen = false;
    var has_unassigned = false;
    for (list) |*space| {
        if (space.holds_login_screen) {
            if (has_login_screen) space.holds_login_screen = false;
            has_login_screen = true;
            space.holds_unassigned = false;
        }
        if (space.holds_unassigned) {
            if (has_unassigned) space.holds_unassigned = false;
            has_unassigned = true;
        }
    }
}

fn hasSpace(items: []const ThumbnailSpace, comptime mark: []const u8) bool {
    return indexOfSpace(items, mark) != null;
}

fn indexOfSpace(items: []const ThumbnailSpace, comptime mark: []const u8) ?usize {
    for (items, 0..) |space, i| {
        if (@field(space, mark)) return i;
    }
    return null;
}

const testing = std.testing;

test "a list missing the special spaces gets Login Screen first and Unassigned second, both off" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var list: std.ArrayList(ThumbnailSpace) = .empty;
    try list.append(arena.allocator(), .{ .name = "Miners" });
    try ensureSpecialSpaces(arena.allocator(), &list);
    try testing.expectEqual(3, list.items.len);
    try testing.expect(list.items[0].holds_login_screen and !list.items[0].enabled);
    try testing.expectEqualStrings(LOGIN_SCREEN_NAME, list.items[0].name);
    try testing.expect(list.items[1].holds_unassigned and !list.items[1].enabled);
    try testing.expectEqualStrings(UNASSIGNED_NAME, list.items[1].name);
    try testing.expectEqualStrings("Miners", list.items[2].name);
    try testing.expectEqual(null, list.items[2].specialName());

    try ensureSpecialSpaces(arena.allocator(), &list);
    try testing.expectEqual(3, list.items.len);
}

test "a special space saved under an old name shows its current one" {
    const space: ThumbnailSpace = .{ .name = "Unassigned Characters", .holds_unassigned = true };
    try testing.expectEqualStrings(UNASSIGNED_NAME, space.specialName().?);
}

test "special spaces move to the top with the other spaces kept in order" {
    var list = [_]ThumbnailSpace{
        .{ .name = "A" },
        .{ .name = "Unassigned", .holds_unassigned = true },
        .{ .name = "B" },
        .{ .name = "Login", .holds_login_screen = true },
        .{ .name = "C" },
    };
    keepSpecialSpacesFirst(&list);
    const expected = [_][]const u8{ "Login", "Unassigned", "A", "B", "C" };
    for (expected, list) |name, space| try testing.expectEqualStrings(name, space.name);
}

test "only the first space marked as each special space keeps the mark" {
    var list = [_]ThumbnailSpace{
        .{ .name = "A", .holds_login_screen = true, .holds_unassigned = true },
        .{ .name = "B", .holds_login_screen = true },
        .{ .name = "C", .holds_unassigned = true },
        .{ .name = "D", .holds_unassigned = true },
    };
    keepOneOfEachSpecialSpace(&list);
    try testing.expect(list[0].holds_login_screen and !list[0].holds_unassigned);
    try testing.expect(!list[1].holds_login_screen);
    try testing.expect(list[2].holds_unassigned);
    try testing.expect(!list[3].holds_unassigned);
}
