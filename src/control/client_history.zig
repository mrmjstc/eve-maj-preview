//! The EVE clients most recently focused, for the previous-client hotkey; no I/O.
const std = @import("std");
const window_id = @import("../platform/window_id.zig");

const WindowId = window_id.WindowId;

/// Enough to step past a few clients that have since closed.
const MAX_CLIENTS = 8;

pub const ClientHistory = struct {
    windows: [MAX_CLIENTS]WindowId = undefined,
    count: usize = 0,

    /// Moves `window` to the front, dropping the oldest once full.
    pub fn noteFocused(self: *ClientHistory, window: WindowId) void {
        const end = std.mem.findScalar(WindowId, self.windows[0..self.count], window) orelse grow: {
            if (self.count < MAX_CLIENTS) self.count += 1;
            break :grow self.count - 1;
        };
        @memmove(self.windows[1 .. end + 1], self.windows[0..end]);
        self.windows[0] = window;
    }

    /// Most recent first; may name windows that have since closed.
    pub fn recent(self: *const ClientHistory) []const WindowId {
        return self.windows[0..self.count];
    }
};

const testing = std.testing;

fn expectRecent(expected: []const usize, history: *const ClientHistory) !void {
    var windows: [MAX_CLIENTS]WindowId = undefined;
    for (expected, 0..) |value, i| windows[i] = .fromInt(value);
    try testing.expectEqualSlices(WindowId, windows[0..expected.len], history.recent());
}

test "noteFocused puts the newest client first" {
    var history: ClientHistory = .{};
    history.noteFocused(.fromInt(1));
    history.noteFocused(.fromInt(2));
    history.noteFocused(.fromInt(3));
    try expectRecent(&.{ 3, 2, 1 }, &history);
}

test "noteFocused moves a client focused again to the front without repeating it" {
    var history: ClientHistory = .{};
    history.noteFocused(.fromInt(1));
    history.noteFocused(.fromInt(2));
    history.noteFocused(.fromInt(3));
    history.noteFocused(.fromInt(1));
    try expectRecent(&.{ 1, 3, 2 }, &history);
    history.noteFocused(.fromInt(1));
    try expectRecent(&.{ 1, 3, 2 }, &history);
}

test "noteFocused drops the oldest client once full" {
    var history: ClientHistory = .{};
    for (1..MAX_CLIENTS + 2) |value| history.noteFocused(.fromInt(value));
    try expectRecent(&.{ 9, 8, 7, 6, 5, 4, 3, 2 }, &history);
}
