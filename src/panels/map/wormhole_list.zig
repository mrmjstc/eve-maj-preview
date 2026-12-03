//! The Thera and Turnur card's list: one hub's connections by region and system; no I/O.
const std = @import("std");
const universe = @import("../../map/universe.zig");
const wormholes = @import("../../map/wormholes.zig");

const Connections = wormholes.Connections;
const Hub = wormholes.Hub;
const SystemIndex = universe.SystemIndex;

pub const MAX_ENTRIES = wormholes.MAX_CONNECTIONS;

pub const Entry = struct {
    /// Its place in the Connections it was built from.
    index: u16,
    system: SystemIndex,
};

/// `hub`'s connections; `buffer` holds what's returned.
pub fn build(connections: *const Connections, hub: Hub, buffer: *[MAX_ENTRIES]Entry) []const Entry {
    var count: usize = 0;
    for (connections.slice(), 0..) |connection, index| {
        if (connection.hub != hub) continue;
        buffer[count] = .{ .index = @intCast(index), .system = connection.system };
        count += 1;
    }
    std.mem.sort(Entry, buffer[0..count], {}, comesFirst);
    return buffer[0..count];
}

/// By region name, then system name.
fn comesFirst(_: void, first: Entry, second: Entry) bool {
    const order = std.mem.order(u8, universe.regionName(universe.systemInfo(first.system).region), universe.regionName(universe.systemInfo(second.system).region));
    if (order != .eq) return order == .lt;
    return std.mem.lessThan(u8, universe.systemName(first.system), universe.systemName(second.system));
}

const testing = std.testing;

test "build lists one hub's connections, sorted by region then system" {
    var connections: Connections = .{};
    try connections.add(testing.allocator, "[{\"in_system_id\":30002187},{\"in_system_id\":30000144},{\"in_system_id\":30000142}]", .thera);
    try connections.add(testing.allocator, "[{\"in_system_id\":30002187}]", .turnur);
    var buffer: [MAX_ENTRIES]Entry = undefined;
    const entries = build(&connections, .thera, &buffer);
    try testing.expectEqual(@as(usize, 3), entries.len);
    // Domain's Amarr, then The Forge's Jita and Perimeter.
    try testing.expectEqualStrings("Amarr", universe.systemName(entries[0].system));
    try testing.expectEqualStrings("Jita", universe.systemName(entries[1].system));
    try testing.expectEqualStrings("Perimeter", universe.systemName(entries[2].system));
    try testing.expectEqual(@as(u16, 1), entries[2].index);
    try testing.expectEqual(@as(usize, 1), build(&connections, .turnur, &buffer).len);
}
