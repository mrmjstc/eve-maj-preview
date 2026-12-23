//! Changes the window EVE starts with in the text of core_public__.yaml, leaving every other line byte for byte.
const std = @import("std");

const WINDOW_KEY = "FixedWindowSettings";
const MODE_KEY = "WindowMode";
const SCALE_KEY = "UIScaleWindowed";
const AUTOMATIC_SCALE_KEY = "UIScaleWindowedSetAutomatically";
/// EVE's Fixed Window: borderless over a whole monitor.
const FIXED_WINDOW_MODE = "2";
/// From 1601, where EVE's times start, to 1970.
const SECONDS_TO_UNIX_EPOCH = 11_644_473_600;
const TICKS_PER_SECOND = 10_000_000;

/// The window every client of a settings profile starts with.
pub const WindowPlan = struct {
    /// The monitor's index as EVE counts them.
    adapter: usize,
    width: i32,
    height: i32,
    /// 0 leaves the scale to EVE.
    ui_scale_percent: u16,
};

const Range = struct { start: usize, end: usize };

const Document = struct {
    arena: std.mem.Allocator,
    /// Each without its "\n", but with its "\r".
    lines: std.ArrayList([]const u8),
    /// "\r" or nothing, for lines added.
    line_ending: []const u8,
    timestamp: i64,
    is_changed: bool = false,

    fn init(arena: std.mem.Allocator, text: []const u8, now_unix_seconds: i64) !Document {
        var lines: std.ArrayList([]const u8) = .empty;
        var it = std.mem.splitScalar(u8, text, '\n');
        while (it.next()) |line| try lines.append(arena, line);
        return .{
            .arena = arena,
            .lines = lines,
            .line_ending = if (std.mem.find(u8, text, "\r\n") != null) "\r" else "",
            .timestamp = (now_unix_seconds + SECONDS_TO_UNIX_EPOCH) * TICKS_PER_SECOND,
        };
    }

    /// The lines under `device:`.
    fn device(self: *const Document) ?Range {
        const lines = self.lines.items;
        const start = for (lines, 1..) |line, next_index| {
            if (std.mem.eql(u8, withoutEnding(line), "device:")) break next_index;
        } else return null;
        var end = start;
        while (end < lines.len and (withoutEnding(lines[end]).len == 0 or lines[end][0] == ' ')) end += 1;
        return .{ .start = start, .end = end };
    }

    /// The key's line and those its value goes on for.
    fn entry(self: *const Document, key: []const u8) ?Range {
        const section = self.device() orelse return null;
        const lines = self.lines.items;
        const start = for (lines[section.start..section.end], section.start..) |line, index| {
            const unindented = std.mem.cutPrefix(u8, line, "  ") orelse continue;
            const rest = std.mem.cutPrefix(u8, unindented, key) orelse continue;
            if (std.mem.startsWith(u8, rest, ":")) break index;
        } else return null;
        var end = start + 1;
        while (end < section.end and (std.mem.startsWith(u8, lines[end], "  - ") or std.mem.startsWith(u8, lines[end], "    "))) end += 1;
        return .{ .start = start, .end = end };
    }

    /// The value of a `key: [time, value]` entry.
    fn value(self: *const Document, key: []const u8) ?[]const u8 {
        const found = self.entry(key) orelse return null;
        const line = std.mem.cutSuffix(u8, withoutEnding(self.lines.items[found.start]), "]") orelse return null;
        const comma_index = std.mem.findScalarLast(u8, line, ',') orelse return null;
        return std.mem.trim(u8, line[comma_index + 1 ..], " ");
    }

    /// The number `name` in an entry's `{adapter: 0, height: 1200, …}`, which may span lines.
    fn number(self: *const Document, key: []const u8, name: []const u8) ?i64 {
        const found = self.entry(key) orelse return null;
        for (self.lines.items[found.start..found.end]) |line| {
            var it = std.mem.tokenizeAny(u8, line, "{},\r");
            while (it.next()) |field| {
                const rest = std.mem.cutPrefix(u8, std.mem.trim(u8, field, " "), name) orelse continue;
                const digits = std.mem.cutPrefix(u8, rest, ":") orelse continue;
                return std.fmt.parseInt(i64, std.mem.trim(u8, digits, " "), 10) catch null;
            }
        }
        return null;
    }

    /// Replaces the key's entry, or adds one at the top of the section.
    fn put(self: *Document, key: []const u8, new_lines: []const []const u8) !void {
        const top = (self.device() orelse return).start;
        const found: Range = self.entry(key) orelse .{ .start = top, .end = top };
        const ended = try self.arena.alloc([]const u8, new_lines.len);
        for (new_lines, ended) |line, *out| out.* = try std.mem.concat(self.arena, u8, &.{ line, self.line_ending });
        try self.lines.replaceRange(self.arena, found.start, found.end - found.start, ended);
        self.is_changed = true;
    }

    fn putValue(self: *Document, key: []const u8, new_value: []const u8) !void {
        try self.put(key, &.{try self.arena.print("  {s}: [{d}, {s}]", .{ key, self.timestamp, new_value })});
    }

    fn setValue(self: *Document, key: []const u8, wanted: []const u8) !void {
        if (self.value(key)) |current| {
            if (std.ascii.eqlIgnoreCase(current, wanted)) return;
        }
        try self.putValue(key, wanted);
    }
};

/// `text` with the window in it, in `arena`; null when it has it already, or has no device settings yet.
pub fn withWindow(arena: std.mem.Allocator, text: []const u8, plan: WindowPlan, now_unix_seconds: i64) !?[]const u8 {
    var document: Document = try .init(arena, text, now_unix_seconds);
    if (document.device() == null) return null;
    const is_window_set = document.number(WINDOW_KEY, "adapter") == @as(i64, @intCast(plan.adapter)) and
        document.number(WINDOW_KEY, "width") == plan.width and document.number(WINDOW_KEY, "height") == plan.height;
    if (!is_window_set) {
        const present_interval = document.number(WINDOW_KEY, "presentInterval") orelse 1;
        try document.put(WINDOW_KEY, &.{
            "  " ++ WINDOW_KEY ++ ":",
            try arena.print("  - {d}", .{document.timestamp}),
            try arena.print("  - {{adapter: {d}, height: {d}, presentInterval: {d}, width: {d}}}", .{ plan.adapter, plan.height, present_interval, plan.width }),
        });
    }
    try document.setValue(MODE_KEY, FIXED_WINDOW_MODE);
    if (plan.ui_scale_percent == 0) {
        try document.setValue(AUTOMATIC_SCALE_KEY, "true");
    } else {
        if (percentOf(document.value(SCALE_KEY)) != plan.ui_scale_percent) try document.putValue(SCALE_KEY, try scaleText(arena, plan.ui_scale_percent));
        try document.setValue(AUTOMATIC_SCALE_KEY, "false");
    }
    return if (document.is_changed) try std.mem.join(arena, "\n", document.lines.items) else null;
}

fn percentOf(scale: ?[]const u8) ?i64 {
    const parsed = std.fmt.parseFloat(f64, scale orelse return null) catch return null;
    if (!(parsed > 0 and parsed < 100)) return null;
    return @trunc(@round(parsed * 100));
}

/// Always with a decimal, as EVE writes a scale: 0.9, 1.0 or 1.25.
fn scaleText(arena: std.mem.Allocator, percent: u16) ![]const u8 {
    const text = try arena.print("{d}.{d:0>2}", .{ percent / 100, percent % 100 });
    return std.mem.cutSuffix(u8, text, "0") orelse text;
}

fn withoutEnding(line: []const u8) []const u8 {
    return std.mem.trimEnd(u8, line, " \r");
}

const testing = std.testing;

const TEST_SETTINGS =
    \\audio:
    \\  masterVolume: [134423551951720437, 0.5]
    \\device:
    \\  FixedWindowSettings:
    \\  - 134423945332633800
    \\  - {adapter: 0, height: 2338, presentInterval: 0, width: 3600}
    \\  UIScaleWindowed: [134423551953922362, 1.5]
    \\  UIScaleWindowedSetAutomatically: [134423945332633800, true]
    \\  WindowMode: [134423551894837336, 1]
    \\  WindowedSettings:
    \\  - 134423551894837336
    \\  - {adapter: 0, height: 2206, left: 0, presentInterval: 1, showState: 1, top: 0,
    \\    width: 3600}
    \\generic: {}
    \\
;
const TEST_PLAN: WindowPlan = .{ .adapter = 1, .width = 1920, .height = 1200, .ui_scale_percent = 90 };

fn expectWindow(expected: []const u8, text: []const u8, plan: WindowPlan) !void {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const changed = (try withWindow(arena.allocator(), text, plan, 0)).?;
    try testing.expectEqualStrings(expected, changed);
    try testing.expectEqual(null, try withWindow(arena.allocator(), changed, plan, 5));
}

test "only the window's lines change, and only once" {
    try expectWindow(
        \\audio:
        \\  masterVolume: [134423551951720437, 0.5]
        \\device:
        \\  FixedWindowSettings:
        \\  - 116444736000000000
        \\  - {adapter: 1, height: 1200, presentInterval: 0, width: 1920}
        \\  UIScaleWindowed: [116444736000000000, 0.9]
        \\  UIScaleWindowedSetAutomatically: [116444736000000000, false]
        \\  WindowMode: [116444736000000000, 2]
        \\  WindowedSettings:
        \\  - 134423551894837336
        \\  - {adapter: 0, height: 2206, left: 0, presentInterval: 1, showState: 1, top: 0,
        \\    width: 3600}
        \\generic: {}
        \\
    , TEST_SETTINGS, TEST_PLAN);
}

test "missing entries are added, with the file's line endings" {
    try expectWindow("device:\r\n  UIScaleWindowedSetAutomatically: [116444736000000000, true]\r\n  WindowMode: [116444736000000000, 2]\r\n  FixedWindowSettings:\r\n  - 116444736000000000\r\n  - {adapter: 0, height: 100, presentInterval: 1, width: 200}\r\nui: {}\r\n", "device:\r\n  FixedWindowSettings: [1, null]\r\nui: {}\r\n", .{ .adapter = 0, .width = 200, .height = 100, .ui_scale_percent = 0 });
}

test "a file without device settings is left alone" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    try testing.expectEqual(null, try withWindow(arena.allocator(), "ui: {}\n", TEST_PLAN, 0));
}

test "a scale is written as EVE writes it" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    try testing.expectEqualStrings("0.9", try scaleText(arena.allocator(), 90));
    try testing.expectEqualStrings("1.0", try scaleText(arena.allocator(), 100));
    try testing.expectEqualStrings("1.25", try scaleText(arena.allocator(), 125));
    try testing.expectEqual(110, percentOf("1.1"));
    try testing.expectEqual(null, percentOf("null"));
}
