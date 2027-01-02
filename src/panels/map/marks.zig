//! The logged-in clients the Map Panel marks, and who's in which system and region; no I/O.
const std = @import("std");
const window_id = @import("../../platform/window_id.zig");
const universe = @import("../../map/universe.zig");

const RegionIndex = universe.RegionIndex;
const SystemIndex = universe.SystemIndex;

/// More clients than this go unmarked.
pub const MAX_MARKS = 64;

/// A logged-in client on the map.
pub const Mark = struct {
    system: SystemIndex,
    source_window: window_id.WindowId,
    /// Borrows from the roster, so it's only good until the next tick; rebuilt each render.
    character_name: []const u8,
    /// What the map shows for it: character_name, or its stand-in while names are hidden; borrows like character_name.
    label: []const u8,
    color: u32,
    is_active: bool,
};

pub const Marks = struct {
    items: [MAX_MARKS]Mark = undefined,
    count: usize = 0,

    pub fn slice(self: *const Marks) []const Mark {
        return self.items[0..self.count];
    }

    pub fn clear(self: *Marks) void {
        self.count = 0;
    }

    /// False once full, dropping `mark`.
    pub fn add(self: *Marks, mark: Mark) bool {
        if (self.count == MAX_MARKS) return false;
        self.items[self.count] = mark;
        self.count += 1;
        return true;
    }

    pub fn active(self: *const Marks) ?Mark {
        for (self.slice()) |mark| {
            if (mark.is_active) return mark;
        }
        return null;
    }

    /// Who a route is planned from and sent to: the active client, or the only one before any has had focus.
    pub fn routed(self: *const Marks) ?Mark {
        return self.active() orelse if (self.count == 1) self.items[0] else null;
    }

    pub fn countAt(self: *const Marks, system: SystemIndex) usize {
        var count: usize = 0;
        for (self.slice()) |mark| {
            if (mark.system == system) count += 1;
        }
        return count;
    }

    pub fn countIn(self: *const Marks, region: RegionIndex) usize {
        var count: usize = 0;
        for (self.slice()) |mark| {
            if (universe.systemInfo(mark.system).region == region) count += 1;
        }
        return count;
    }

    /// The one named for `system`: the active client if it's there, else the first; null with none there.
    pub fn leadOf(self: *const Marks, system: SystemIndex) ?Mark {
        var first: ?Mark = null;
        for (self.slice()) |mark| {
            if (mark.system != system) continue;
            if (mark.is_active) return mark;
            if (first == null) first = mark;
        }
        return first;
    }

    /// As leadOf, for a whole region.
    pub fn leadIn(self: *const Marks, region: RegionIndex) ?Mark {
        var first: ?Mark = null;
        for (self.slice()) |mark| {
            if (universe.systemInfo(mark.system).region != region) continue;
            if (mark.is_active) return mark;
            if (first == null) first = mark;
        }
        return first;
    }

    /// The labels of those in `system`, into `buffer`.
    pub fn labelsAt(self: *const Marks, system: SystemIndex, buffer: *[MAX_MARKS][]const u8) []const []const u8 {
        var label_count: usize = 0;
        for (self.slice()) |mark| {
            if (mark.system != system) continue;
            buffer[label_count] = mark.label;
            label_count += 1;
        }
        return buffer[0..label_count];
    }

    pub fn hash(self: *const Marks, hasher: *std.hash.Wyhash) void {
        for (self.slice()) |mark| {
            hasher.update(std.mem.asBytes(&mark.system));
            hasher.update(std.mem.asBytes(&mark.color));
            hasher.update(std.mem.asBytes(&mark.is_active));
            hasher.update(mark.label);
        }
    }
};

const testing = std.testing;

fn testMark(system_name: []const u8, character_name: []const u8, is_active: bool) Mark {
    return .{
        .system = universe.findSystem(system_name).?,
        .source_window = .fromInt(0x1000),
        .character_name = character_name,
        .label = character_name,
        .color = 0,
        .is_active = is_active,
    };
}

test "a full list drops the marks past it" {
    var marks: Marks = .{};
    for (0..MAX_MARKS) |_| try testing.expect(marks.add(testMark("Jita", "Alpha", false)));
    try testing.expect(!marks.add(testMark("Jita", "Beta", false)));
    try testing.expectEqual(MAX_MARKS, marks.slice().len);
}

test "a system's first client is named for it while none there is active" {
    var marks: Marks = .{};
    _ = marks.add(testMark("Jita", "Alpha", false));
    _ = marks.add(testMark("Jita", "Beta", false));
    _ = marks.add(testMark("Perimeter", "Gamma", false));
    try testing.expectEqualStrings("Alpha", marks.leadOf(universe.findSystem("Jita").?).?.character_name);
    try testing.expectEqualStrings("Gamma", marks.leadOf(universe.findSystem("Perimeter").?).?.character_name);
    try testing.expectEqual(null, marks.leadOf(universe.findSystem("Amarr").?));
}

test "the active client is named ahead of one listed before it, for its system and its region" {
    var marks: Marks = .{};
    _ = marks.add(testMark("Perimeter", "Gamma", false));
    _ = marks.add(testMark("Jita", "Alpha", false));
    _ = marks.add(testMark("Jita", "Beta", true));
    const jita = universe.findSystem("Jita").?;
    try testing.expectEqualStrings("Beta", marks.leadOf(jita).?.character_name);
    try testing.expectEqualStrings("Beta", marks.leadIn(universe.systemInfo(jita).region).?.character_name);
    try testing.expectEqualStrings("Beta", marks.active().?.character_name);
}

test "a route is for the active client, or for the only one, but never for one of several" {
    var marks: Marks = .{};
    try testing.expectEqual(null, marks.routed());
    _ = marks.add(testMark("Jita", "Alpha", false));
    try testing.expectEqualStrings("Alpha", marks.routed().?.character_name);
    _ = marks.add(testMark("Jita", "Beta", false));
    try testing.expectEqual(null, marks.routed());
    _ = marks.add(testMark("Perimeter", "Gamma", true));
    try testing.expectEqualStrings("Gamma", marks.routed().?.character_name);
}

test "clients are counted and named by the system they're in" {
    var marks: Marks = .{};
    _ = marks.add(testMark("Jita", "Alpha", false));
    _ = marks.add(testMark("Perimeter", "Beta", false));
    _ = marks.add(testMark("Jita", "Gamma", false));
    try testing.expectEqual(2, marks.countAt(universe.findSystem("Jita").?));
    try testing.expectEqual(1, marks.countAt(universe.findSystem("Perimeter").?));
    var buffer: [MAX_MARKS][]const u8 = undefined;
    const labels = marks.labelsAt(universe.findSystem("Jita").?, &buffer);
    try testing.expectEqual(2, labels.len);
    try testing.expectEqualStrings("Alpha", labels[0]);
    try testing.expectEqualStrings("Gamma", labels[1]);
}

test "clients in the same region are counted together" {
    var marks: Marks = .{};
    _ = marks.add(testMark("Jita", "Alpha", false));
    _ = marks.add(testMark("Perimeter", "Beta", false));
    _ = marks.add(testMark("Amarr", "Gamma", false));
    try testing.expectEqual(2, marks.countIn(universe.systemInfo(universe.findSystem("Jita").?).region));
    try testing.expectEqual(1, marks.countIn(universe.systemInfo(universe.findSystem("Amarr").?).region));
}
