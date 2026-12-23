//! Which set of monitors is connected, whatever their order or arrangement, and the name it's known by.
const std = @import("std");
const wire = @import("wire.zig");
const geometry = @import("../util/geometry.zig");

const Sha256 = std.crypto.hash.sha2.Sha256;

/// The same for the same monitors at the same resolutions, on any PC and in any version; saved as 16 hex digits.
pub const SetupId = struct {
    value: u64 = 0,

    pub fn eql(self: SetupId, other: SetupId) bool {
        return self.value == other.value;
    }

    pub fn jsonStringify(self: SetupId, json_writer: anytype) !void {
        var buffer: [16]u8 = undefined;
        const text = std.mem.print(&buffer, "{x:0>16}", .{self.value}) catch unreachable;
        try json_writer.write(text);
    }

    pub fn jsonParse(allocator: std.mem.Allocator, source: anytype, options: std.json.ParseOptions) !SetupId {
        return jsonParseFromValue(allocator, try std.json.innerParse(std.json.Value, allocator, source, options), options);
    }

    pub fn jsonParseFromValue(_: std.mem.Allocator, source: std.json.Value, _: std.json.ParseOptions) !SetupId {
        if (source != .string) return error.UnexpectedToken;
        return .{ .value = std.fmt.parseInt(u64, source.string, 16) catch return error.UnexpectedToken };
    }
};

/// A set of monitors the app has seen, with the name its user gave it.
pub const MonitorSetup = struct {
    setup: SetupId = .{},
    name: []const u8 = "",
    /// Each monitor's name and resolution, sorted, e.g. "NEC EA244WMi 1920x1200"; only to show.
    monitors: std.ArrayList([]const u8) = .empty,

    pub const Wire = wire.Wire(MonitorSetup);
};

pub const Monitor = struct {
    /// Empty if it has none.
    name: []const u8,
    resolution: geometry.Size,
};

/// What a set of monitors is until its user renames it.
pub const Description = struct {
    setup: SetupId,
    /// The monitors' names, or resolutions for those without one, e.g. "Built-in Retina Display + NEC EA244WMi".
    name: []const u8,
    /// As MonitorSetup's.
    monitors: []const []const u8,
};

/// All of it in `arena`; `monitors` holds at least one.
pub fn describe(arena: std.mem.Allocator, monitors: []const Monitor) !Description {
    const names = try arena.alloc([]const u8, monitors.len);
    const labels = try arena.alloc([]const u8, monitors.len);
    for (monitors, names, labels) |monitor, *name, *label| {
        const own_name = try cleaned(arena, monitor.name);
        const resolution = try arena.print("{d}x{d}", .{ monitor.resolution.width, monitor.resolution.height });
        name.* = if (own_name.len > 0) own_name else resolution;
        label.* = if (own_name.len > 0) try arena.print("{s} {s}", .{ own_name, resolution }) else resolution;
    }
    std.mem.sort([]const u8, names, {}, isBefore);
    std.mem.sort([]const u8, labels, {}, isBefore);
    return .{ .setup = idOf(labels), .name = try std.mem.join(arena, " + ", names), .monitors = labels };
}

/// `name`, numbered if one of `setups` has it already; in `arena`.
pub fn freeName(arena: std.mem.Allocator, setups: []const MonitorSetup, name: []const u8) ![]const u8 {
    var candidate = name;
    var number: usize = 2;
    while (hasName(setups, candidate)) : (number += 1) candidate = try arena.print("{s} {d}", .{ name, number });
    return candidate;
}

/// E.g. "2 × NEC EA244WMi 1920x1200"; `monitors` are a MonitorSetup's, sorted, so equal ones are neighbours. In `arena`.
pub fn summary(arena: std.mem.Allocator, monitors: []const []const u8) ![]const u8 {
    var parts: std.ArrayList([]const u8) = .empty;
    var index: usize = 0;
    while (index < monitors.len) {
        const monitor = monitors[index];
        const first = index;
        while (index < monitors.len and std.mem.eql(u8, monitors[index], monitor)) index += 1;
        const count = index - first;
        try parts.append(arena, if (count == 1) monitor else try arena.print("{d} \u{00D7} {s}", .{ count, monitor }));
    }
    return std.mem.join(arena, " + ", parts.items);
}

pub fn indexOf(setups: []const MonitorSetup, id: SetupId) ?usize {
    for (setups, 0..) |known, index| {
        if (known.setup.eql(id)) return index;
    }
    return null;
}

/// `labels` sorted, so the order monitors are listed in doesn't matter.
fn idOf(labels: []const []const u8) SetupId {
    var hasher: Sha256 = .init(.{});
    for (labels) |label| {
        hasher.update(label);
        hasher.update("\n");
    }
    const digest = hasher.finalResult();
    return .{ .value = std.mem.readInt(u64, digest[0..8], .big) };
}

/// Without control characters or outer spaces; empty when it isn't UTF-8, which JSON couldn't hold.
fn cleaned(arena: std.mem.Allocator, name: []const u8) ![]const u8 {
    if (!std.unicode.utf8ValidateSlice(name)) return "";
    const copy = try arena.dupe(u8, name);
    for (copy) |*char| {
        if (std.ascii.isControl(char.*)) char.* = ' ';
    }
    return std.mem.trim(u8, copy, " ");
}

fn hasName(setups: []const MonitorSetup, name: []const u8) bool {
    for (setups) |known| {
        if (std.mem.eql(u8, known.name, name)) return true;
    }
    return false;
}

fn isBefore(_: void, first: []const u8, second: []const u8) bool {
    return std.mem.lessThan(u8, first, second);
}

const testing = std.testing;

const NEC: Monitor = .{ .name = "NEC EA244WMi", .resolution = .{ .width = 1920, .height = 1200 } };
const LAPTOP: Monitor = .{ .name = "Built-in Retina Display", .resolution = .{ .width = 1512, .height = 982 } };

fn testId(monitors: []const Monitor) !SetupId {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    return (try describe(arena.allocator(), monitors)).setup;
}

test "the same monitors are the same setup in any order" {
    try testing.expectEqual(try testId(&.{ NEC, LAPTOP }), try testId(&.{ LAPTOP, NEC }));
}

test "another monitor, count or resolution is another setup" {
    const one = try testId(&.{NEC});
    try testing.expect(!one.eql(try testId(&.{ NEC, NEC })));
    try testing.expect(!one.eql(try testId(&.{LAPTOP})));
    try testing.expect(!one.eql(try testId(&.{.{ .name = NEC.name, .resolution = .{ .width = 1200, .height = 1920 } }})));
}

test "a setup's id never changes, since profiles are saved with it" {
    try testing.expectEqual(0x2cbe7fb0888916d3, (try testId(&.{ NEC, NEC })).value);
}

test "a setup is named after its monitors, by resolution for those without a name" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const necs = try describe(arena.allocator(), &.{ NEC, NEC });
    try testing.expectEqualStrings("NEC EA244WMi + NEC EA244WMi", necs.name);
    try testing.expectEqualStrings("NEC EA244WMi 1920x1200", necs.monitors[1]);

    const mixed = try describe(arena.allocator(), &.{ .{ .name = " \n", .resolution = .{ .width = 2560, .height = 1440 } }, .{ .name = "\xFF", .resolution = .{ .width = 800, .height = 600 } } });
    try testing.expectEqualStrings("2560x1440 + 800x600", mixed.name);
    try testing.expectEqualStrings("2560x1440", mixed.monitors[0]);
}

test "a taken name is numbered" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const setups = [_]MonitorSetup{ .{ .name = "Desk" }, .{ .name = "Desk 2" } };
    try testing.expectEqualStrings("Desk 3", try freeName(arena.allocator(), &setups, "Desk"));
    try testing.expectEqualStrings("Laptop", try freeName(arena.allocator(), &setups, "Laptop"));
}

test "a setup's id reads back as it was saved" {
    const saved = try std.json.Stringify.valueAlloc(testing.allocator, SetupId{ .value = 0xAB }, .{});
    defer testing.allocator.free(saved);
    try testing.expectEqualStrings("\"00000000000000ab\"", saved);
    const parsed = try wire.parse(SetupId, testing.allocator, saved);
    defer parsed.deinit();
    try testing.expectEqual(0xAB, parsed.value.value);
}

test "equal monitors are counted rather than repeated" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    try testing.expectEqualStrings("Built-in Retina Display 1512x982 + 2 \u{00D7} NEC EA244WMi 1920x1200", try summary(arena.allocator(), &.{ "Built-in Retina Display 1512x982", "NEC EA244WMi 1920x1200", "NEC EA244WMi 1920x1200" }));
    try testing.expectEqualStrings("", try summary(arena.allocator(), &.{}));
}
