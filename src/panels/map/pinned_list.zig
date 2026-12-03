//! The Pinned card's list: the systems pinned from the map, in the order pinned; no I/O.
const std = @import("std");
const panels = @import("../../config/panels.zig");
const universe = @import("../../map/universe.zig");

const SystemIndex = universe.SystemIndex;

pub const MAX_ENTRIES = panels.MapPanelConfig.MAX_PINNED_SYSTEMS;

/// The systems `ids` name, leaving out any the map no longer has and any past MAX_ENTRIES; `buffer` holds what's returned.
pub fn build(ids: []const u32, buffer: *[MAX_ENTRIES]SystemIndex) []const SystemIndex {
    var count: usize = 0;
    for (ids) |id| {
        if (count == MAX_ENTRIES) break;
        buffer[count] = universe.findSystemById(id) orelse continue;
        count += 1;
    }
    return buffer[0..count];
}

pub fn isPinned(ids: []const u32, system: SystemIndex) bool {
    return std.mem.findScalar(u32, ids, universe.systemInfo(system).id) != null;
}

const testing = std.testing;

const JITA_ID = 30000142;
const AMARR_ID = 30002187;

test "build keeps the order pinned and leaves out an ID the map no longer has" {
    var buffer: [MAX_ENTRIES]SystemIndex = undefined;
    const entries = build(&.{ AMARR_ID, 1, JITA_ID }, &buffer);
    try testing.expectEqual(@as(usize, 2), entries.len);
    try testing.expectEqualStrings("Amarr", universe.systemName(entries[0]));
    try testing.expectEqualStrings("Jita", universe.systemName(entries[1]));
}

test "a system is pinned only while its ID is listed" {
    const jita = universe.findSystem("Jita").?;
    try testing.expect(isPinned(&.{ AMARR_ID, JITA_ID }, jita));
    try testing.expect(!isPinned(&.{AMARR_ID}, jita));
}
