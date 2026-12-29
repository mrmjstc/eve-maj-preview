//! When a pointer resting on an intel row opens a peek at its system on the map, and when that ends; no I/O.
const std = @import("std");
const universe = @import("../map/universe.zig");

const SystemIndex = universe.SystemIndex;

/// Long enough that a pointer crossing the rows, or about to click one, opens nothing.
const OPEN_DELAY_MS: u32 = 500;
/// From one row to the next while a peek is open.
const SWITCH_DELAY_MS: u32 = 150;

/// What following the pointer asks of the window with the rows.
pub const Step = union(enum) {
    none,
    /// Call finish after this long, in place of any wait under way.
    wait_ms: u32,
    /// Drop any wait, and end any peek.
    end,
};

/// One per window with intel rows.
pub const PeekWait = struct {
    /// The system of the row under the pointer; null off the rows.
    system: ?SystemIndex = null,
    /// Stays set from one row to the next, as the first row's peek shows until the second's.
    is_open: bool = false,

    /// `system`: what the row under the pointer names; null off the rows.
    pub fn follow(self: *PeekWait, system: ?SystemIndex) Step {
        if (system == self.system) return .none;
        self.system = system;
        if (system == null) {
            self.is_open = false;
            return .end;
        }
        return .{ .wait_ms = if (self.is_open) SWITCH_DELAY_MS else OPEN_DELAY_MS };
    }

    /// The system to peek at, once the wait is over.
    pub fn finish(self: *PeekWait) ?SystemIndex {
        self.is_open = self.system != null;
        return self.system;
    }

    /// For a peek ended by a click or key; the same system's rows open no other until the pointer has been off them.
    pub fn settle(self: *PeekWait) void {
        self.is_open = false;
    }
};

const testing = std.testing;
const JITA: SystemIndex = .fromInt(1);
const AMARR: SystemIndex = .fromInt(2);

test "resting on a row opens a peek after the wait, and leaving the rows ends it" {
    var wait: PeekWait = .{};
    try testing.expectEqual(Step{ .wait_ms = OPEN_DELAY_MS }, wait.follow(JITA));
    try testing.expectEqual(.none, wait.follow(JITA));
    try testing.expectEqual(JITA, wait.finish());
    try testing.expectEqual(.end, wait.follow(null));
    try testing.expectEqual(null, wait.finish());
    try testing.expectEqual(Step{ .wait_ms = OPEN_DELAY_MS }, wait.follow(JITA));
}

test "the next row waits less while a peek is open" {
    var wait: PeekWait = .{};
    _ = wait.follow(JITA);
    try testing.expectEqual(Step{ .wait_ms = OPEN_DELAY_MS }, wait.follow(AMARR));
    _ = wait.finish();
    try testing.expectEqual(Step{ .wait_ms = SWITCH_DELAY_MS }, wait.follow(JITA));
}

test "a clicked row opens no peek until the pointer has been off it" {
    var wait: PeekWait = .{};
    _ = wait.follow(JITA);
    _ = wait.finish();
    wait.settle();
    try testing.expectEqual(.none, wait.follow(JITA));
    try testing.expectEqual(Step{ .wait_ms = OPEN_DELAY_MS }, wait.follow(AMARR));
}
