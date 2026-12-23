//! Which set of monitors is connected, whatever their order or arrangement, and the name it's known by.
const std = @import("std");
const ranges_mod = @import("ranges.zig");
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
    /// The monitor EVE starts on, as a fixed window filling it, e.g. "EA244WMi 1920x1200"; "#2" after it means the second from the left of those alike. Empty leaves it to EVE.
    game_monitor: []const u8 = "",
    /// EVE's UI Scaling there; 0 leaves it to EVE.
    game_ui_scale_percent: u16 = 0,

    pub const ranges = .{
        .game_ui_scale_percent = .{ 0, 500 },
    };

    pub fn validate(self: *MonitorSetup) void {
        ranges_mod.clamp(MonitorSetup, self);
    }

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

/// The setup to take a new one's game monitor from: the one sharing most of `monitors`, among those whose game monitor is one of them.
pub fn gameSetupLike(arena: std.mem.Allocator, setups: []const MonitorSetup, monitors: []const []const u8) !?*const MonitorSetup {
    var best: ?*const MonitorSetup = null;
    var best_count: usize = 0;
    for (setups) |*known| {
        if (known.game_monitor.len == 0 or !try hasGameMonitor(arena, monitors, known.game_monitor)) continue;
        var shared_count: usize = 0;
        for (known.monitors.items) |monitor| {
            if (contains(monitors, monitor)) shared_count += 1;
        }
        if (best != null and shared_count <= best_count) continue;
        best = known;
        best_count = shared_count;
    }
    return best;
}

/// The monitor's name and resolution without the "(1)" macOS adds to those alike, which can change places; in `arena`.
pub fn modelLabel(arena: std.mem.Allocator, monitor: Monitor) ![]const u8 {
    const resolution = try arena.print("{d}x{d}", .{ monitor.resolution.width, monitor.resolution.height });
    const name = withoutNumber(try cleaned(arena, monitor.name));
    return if (name.len > 0) arena.print("{s} {s}", .{ name, resolution }) else resolution;
}

/// `model` as the `number`th from the left of those alike; in `arena`.
pub fn numberedLabel(arena: std.mem.Allocator, model: []const u8, number: usize) ![]const u8 {
    return if (number == 1) model else arena.print("{s} #{d}", .{ model, number });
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

/// `monitors` are a setup's, still with macOS's numbers.
fn hasGameMonitor(arena: std.mem.Allocator, monitors: []const []const u8, game_monitor: []const u8) !bool {
    for (monitors, 0..) |monitor, index| {
        const model = try modelOf(arena, monitor);
        var alike_count: usize = 1;
        for (monitors[0..index]) |other| {
            if (std.mem.eql(u8, try modelOf(arena, other), model)) alike_count += 1;
        }
        if (std.mem.eql(u8, try numberedLabel(arena, model, alike_count), game_monitor)) return true;
    }
    return false;
}

/// modelLabel for one of a MonitorSetup's `monitors`.
fn modelOf(arena: std.mem.Allocator, monitor: []const u8) ![]const u8 {
    const space_index = std.mem.findScalarLast(u8, monitor, ' ') orelse return monitor;
    return std.mem.concat(arena, u8, &.{ withoutNumber(monitor[0..space_index]), monitor[space_index..] });
}

fn withoutNumber(name: []const u8) []const u8 {
    const unclosed = std.mem.cutSuffix(u8, name, ")") orelse return name;
    const index = std.mem.findLast(u8, unclosed, " (") orelse return name;
    const digits = unclosed[index + 2 ..];
    if (digits.len == 0) return name;
    for (digits) |char| {
        if (!std.ascii.isDigit(char)) return name;
    }
    return name[0..index];
}

fn contains(monitors: []const []const u8, wanted: []const u8) bool {
    for (monitors) |monitor| {
        if (std.mem.eql(u8, monitor, wanted)) return true;
    }
    return false;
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

test "a game monitor's label leaves out macOS's numbers" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    try testing.expectEqualStrings("EA244WMi 1920x1200", try modelLabel(arena.allocator(), .{ .name = "EA244WMi (2)", .resolution = NEC.resolution }));
    try testing.expectEqualStrings("Panel (new) 1920x1200", try modelLabel(arena.allocator(), .{ .name = "Panel (new)", .resolution = NEC.resolution }));
    try testing.expectEqualStrings("1920x1200", try modelLabel(arena.allocator(), .{ .name = "", .resolution = NEC.resolution }));
}

test "a new setup takes its game monitor from the closest one that has it" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var laptop = [_][]const u8{"Built-in 1800x1169"};
    var desk = [_][]const u8{ "Built-in 1800x1169", "NEC (1) 1920x1200", "NEC (2) 1920x1200", "Tablet 1920x1080" };
    const setups = [_]MonitorSetup{
        .{ .name = "Unset", .monitors = .fromOwnedSlice(&desk) },
        .{ .name = "Laptop", .monitors = .fromOwnedSlice(&laptop), .game_monitor = "Built-in 1800x1169" },
        .{ .name = "Desk", .monitors = .fromOwnedSlice(&desk), .game_monitor = "NEC 1920x1200 #2" },
    };
    try testing.expectEqualStrings("Desk", (try gameSetupLike(arena, &setups, desk[0..3])).?.name);
    try testing.expectEqualStrings("Laptop", (try gameSetupLike(arena, &setups, desk[0..2])).?.name);
    try testing.expectEqual(null, try gameSetupLike(arena, &setups, desk[1..2]));
}
