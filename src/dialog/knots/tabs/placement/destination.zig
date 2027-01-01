//! Which thumbnail space takes the characters no other holds, and the clients still at the login screen; no I/O.
const std = @import("std");
const config = @import("../../../../config.zig");
const spaces = @import("../../../../layout/spaces.zig");

const ThumbnailSpace = config.ThumbnailSpace;

/// Who a built-in space holds and other spaces can take.
pub const Destination = enum {
    unassigned,
    login_screen,

    /// Null for a space of the user's own.
    pub fn heldBy(space: *const ThumbnailSpace) ?Destination {
        if (space.holds_login_screen) return .login_screen;
        return if (space.holds_unassigned) .unassigned else null;
    }

    /// The index of the space that places them; null while they're placed by hand.
    pub fn spaceIn(self: Destination, items: []const ThumbnailSpace) ?usize {
        return switch (self) {
            .unassigned => spaces.unassignedSpaceIn(items),
            .login_screen => spaces.loginScreenSpaceIn(items),
        };
    }

    /// Whether `space` offers to take them: not while their own space holds them, unless it's set to already.
    pub fn isOfferedBy(self: Destination, space: *const ThumbnailSpace, items: []const ThumbnailSpace) bool {
        if (self.isTakenBy(space)) return true;
        const winner = self.spaceIn(items) orelse return true;
        return heldBy(&items[winner]) != self;
    }

    fn isTakenBy(self: Destination, space: *const ThumbnailSpace) bool {
        return switch (self) {
            .unassigned => space.takes_unassigned,
            .login_screen => space.takes_login_screen,
        };
    }
};

const testing = std.testing;

test "a space offers to take characters until another one's own space holds them" {
    const items = [_]ThumbnailSpace{
        .{ .holds_unassigned = true, .x = 0, .y = 0, .width = 100, .height = 100 },
        .{ .x = 0, .y = 0, .width = 100, .height = 100 },
    };
    try testing.expectEqual(0, Destination.unassigned.spaceIn(&items));
    try testing.expect(!Destination.unassigned.isOfferedBy(&items[1], &items));
    try testing.expect(Destination.login_screen.isOfferedBy(&items[1], &items));
}

test "a space already set to take characters still offers it, so it can be switched off" {
    const items = [_]ThumbnailSpace{
        .{ .holds_unassigned = true, .x = 0, .y = 0, .width = 100, .height = 100 },
        .{ .takes_unassigned = true, .x = 0, .y = 0, .width = 100, .height = 100 },
    };
    try testing.expect(Destination.unassigned.isOfferedBy(&items[1], &items));
}
