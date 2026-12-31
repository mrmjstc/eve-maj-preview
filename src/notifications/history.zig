//! The recent notifications the History and Intel panels list.
const std = @import("std");
const window_id = @import("../platform/window_id.zig");
const clock = @import("../platform/clock.zig");
const notification = @import("notification.zig");
const template = @import("template.zig");
const linked_names_mod = @import("../map/linked_names.zig");
const universe = @import("../map/universe.zig");
const config = @import("../config.zig");

const WindowId = window_id.WindowId;

/// How many a history keeps however old they are; the History Panel's keeps no more, so its max_rows can't ask for more.
pub const MIN_KEPT = 30;
/// Longer names and texts are cut to fit.
pub const CHARACTER_NAME_MAX = 64;
const TEXT_MAX = 96;

comptime {
    if (config.HistoryPanel.max_rows_range[1] > MIN_KEPT) @compileError("historyPanel.maxRows reaches past the history's MIN_KEPT");
}

/// How far a report is from the nearest client, nearest first.
pub const Distance = enum {
    within_one,
    two_to_three,
    four_to_five,
    six_to_ten,
    over_ten,
    unknown,

    /// `jumps` is null when no client can reach the report's system.
    pub fn fromJumps(jumps: ?u8) Distance {
        const jump_count = jumps orelse return .unknown;
        return for (std.enums.values(Distance)) |distance| {
            const furthest = distance.furthestJumps() orelse continue;
            if (jump_count <= furthest) break distance;
        } else unreachable; // over_ten takes any u8
    }

    /// Null for an unknown distance.
    pub fn furthestJumps(self: Distance) ?u8 {
        return switch (self) {
            .within_one => 1,
            .two_to_three => 3,
            .four_to_five => 5,
            .six_to_ten => 10,
            .over_ten => std.math.maxInt(u8),
            .unknown => null,
        };
    }
};

/// What an intel report's entry knows besides its text.
pub const IntelFacts = struct {
    /// From the nearest client; null when none can reach its system.
    jumps: ?u8,
    /// The report calls its system clear.
    is_clear: bool,
    /// The names linked in the report that may be pilots', for the row's menu.
    linked_names: linked_names_mod.LinkedNames = .{},
};

/// One past notification a panel lists; fixed-size buffers avoid a heap allocation per notification.
pub const Entry = struct {
    source_window: WindowId,
    notification_type: notification.Kind,
    character_name_buffer: [CHARACTER_NAME_MAX]u8 = undefined,
    character_name_length: u8 = 0,
    text_buffer: [TEXT_MAX]u8 = undefined,
    text_length: u8 = 0,
    timestamp: clock.Ticks = .{},
    /// Fixed at push time, so the panel doesn't re-resolve it every render.
    character_color: ?u32 = null,
    /// A chat rule's own text colour, which its type's settings don't hold.
    text_color: ?u32 = null,
    /// Within text().
    lead: ?notification.Lead = null,
    /// The system an Intel Panel row opens on the map.
    system: ?universe.SystemIndex = null,
    /// Intel only.
    intel: ?IntelFacts = null,

    pub fn characterName(self: *const Entry) []const u8 {
        return self.character_name_buffer[0..self.character_name_length];
    }

    pub fn text(self: *const Entry) []const u8 {
        return self.text_buffer[0..self.text_length];
    }

    /// From the nearest client to a report's system; null when none can reach it, and for anything but intel.
    pub fn jumps(self: *const Entry) ?u8 {
        return if (self.intel) |*facts| facts.jumps else null;
    }

    /// Unknown for anything but intel.
    pub fn distance(self: *const Entry) Distance {
        return .fromJumps(self.jumps());
    }
};

/// What push records.
pub const NewEntry = struct {
    source_window: WindowId,
    /// Borrowed for the call; push copies it.
    character_name: []const u8,
    /// Borrowed for the call; push copies it.
    text: []const u8,
    notification_type: notification.Kind,
    timestamp: clock.Ticks,
    character_color: ?u32 = null,
    text_color: ?u32 = null,
    /// Within `text`.
    lead: ?notification.Lead = null,
    system: ?universe.SystemIndex = null,
    intel: ?IntelFacts = null,
};

/// The notifications a panel lists, across all characters; main thread only.
pub const History = struct {
    /// Newest first; owned, freed in deinit.
    entries: std.ArrayList(Entry) = .empty,
    /// How long those past the newest MIN_KEPT stay; at 0 they go at once.
    lifetime_ms: u64 = 0,
    /// Bumped on every change so a panel can cheaply detect one.
    revision: u32 = 0,

    pub fn deinit(self: *History, allocator: std.mem.Allocator) void {
        self.entries.deinit(allocator);
    }

    pub fn push(self: *History, allocator: std.mem.Allocator, new_entry: NewEntry) !void {
        var entry: Entry = .{
            .source_window = new_entry.source_window,
            .notification_type = new_entry.notification_type,
            .timestamp = new_entry.timestamp,
            .character_color = new_entry.character_color,
            .text_color = new_entry.text_color,
            .system = new_entry.system,
            .intel = new_entry.intel,
        };

        const name_length = @min(new_entry.character_name.len, entry.character_name_buffer.len);
        @memcpy(entry.character_name_buffer[0..name_length], new_entry.character_name[0..name_length]);
        entry.character_name_length = @intCast(name_length);

        entry.text_length = @intCast(template.oneLine(new_entry.text, &entry.text_buffer).len);
        if (new_entry.lead) |shown| entry.lead = .{ .length = @min(shown.length, entry.text_length), .color = shown.color };

        try self.entries.insert(allocator, 0, entry);
        self.dropOld();
        self.revision +%= 1;
    }

    /// Swaps the user's characters' names for their stand-ins in every entry, as entries pushed while names are hidden already have them.
    pub fn hideNames(self: *History, shown: *const config.Config) void {
        for (self.entries.items) |*entry| {
            const name = shown.shownName(entry.characterName());
            const name_length = @min(name.len, entry.character_name_buffer.len);
            @memmove(entry.character_name_buffer[0..name_length], name[0..name_length]);
            entry.character_name_length = @intCast(name_length);

            var text_buffer: @FieldType(Entry, "text_buffer") = undefined;
            const text = shown.withHiddenNames(entry.text(), &text_buffer);
            @memmove(entry.text_buffer[0..text.len], text);
            entry.text_length = @intCast(text.len);
            if (entry.lead) |*lead| lead.length = @min(lead.length, entry.text_length);
        }
        self.revision +%= 1;
    }

    pub fn clear(self: *History) void {
        self.entries.clearRetainingCapacity();
        self.revision +%= 1;
    }

    /// Only as an entry comes in, so a quiet history keeps what it has.
    fn dropOld(self: *History) void {
        const entries = &self.entries;
        const newest = entries.items[0].timestamp;
        while (entries.items.len > MIN_KEPT and newest.elapsedSince(entries.items[entries.items.len - 1].timestamp) >= self.lifetime_ms) _ = entries.pop();
    }
};

const testing = std.testing;
const name_book = @import("../clients/name_book.zig");

fn pushText(history: *History, text: []const u8, timestamp_ms: u64) !void {
    try history.push(testing.allocator, .{
        .source_window = .fromInt(1),
        .character_name = "Alpha",
        .text = text,
        .notification_type = .fleet_invite,
        .timestamp = .{ .ms = timestamp_ms },
    });
}

test "every jump count is at one distance, and a system no client can reach at an unknown one" {
    try testing.expectEqual(.within_one, Distance.fromJumps(0));
    try testing.expectEqual(.within_one, Distance.fromJumps(1));
    try testing.expectEqual(.two_to_three, Distance.fromJumps(2));
    try testing.expectEqual(.four_to_five, Distance.fromJumps(5));
    try testing.expectEqual(.six_to_ten, Distance.fromJumps(6));
    try testing.expectEqual(.six_to_ten, Distance.fromJumps(10));
    try testing.expectEqual(.over_ten, Distance.fromJumps(11));
    try testing.expectEqual(.over_ten, Distance.fromJumps(255));
    try testing.expectEqual(.unknown, Distance.fromJumps(null));
}

test "entries are kept newest first, and past MIN_KEPT each push drops the oldest" {
    var history: History = .{};
    defer history.deinit(testing.allocator);
    for (0..MIN_KEPT + 3) |timestamp_ms| try pushText(&history, "Fleet invite", timestamp_ms);

    const entries = history.entries.items;
    try testing.expectEqual(MIN_KEPT, entries.len);
    try testing.expectEqual(MIN_KEPT + 2, entries[0].timestamp.ms);
    try testing.expectEqual(3, entries[entries.len - 1].timestamp.ms);
}

test "with a lifetime every entry younger than that is kept, and MIN_KEPT however old" {
    var history: History = .{ .lifetime_ms = 1000 };
    defer history.deinit(testing.allocator);
    for (0..10 * MIN_KEPT) |timestamp_ms| try pushText(&history, "Fleet invite", timestamp_ms);
    try testing.expectEqual(10 * MIN_KEPT, history.entries.items.len);

    try pushText(&history, "Fleet invite", 1004);
    try testing.expectEqual(10 * MIN_KEPT + 1 - 5, history.entries.items.len);
    try testing.expectEqual(5, history.entries.items[history.entries.items.len - 1].timestamp.ms);

    try pushText(&history, "Fleet invite", 100_000);
    try testing.expectEqual(MIN_KEPT, history.entries.items.len);
}

test "clear empties the history and bumps its revision" {
    var history: History = .{};
    defer history.deinit(testing.allocator);
    try pushText(&history, "gone", 1);
    const revision = history.revision;
    history.clear();

    try testing.expectEqual(0, history.entries.items.len);
    try testing.expect(history.revision != revision);
}

test "push cuts a long name and text to fit, flattens line breaks, and keeps the lead within the text" {
    var history: History = .{};
    defer history.deinit(testing.allocator);
    const long_name: [CHARACTER_NAME_MAX + 6]u8 = @splat('N');
    const long_text = "line one\nline two " ++ @as([TEXT_MAX]u8, @splat('x'));
    try history.push(testing.allocator, .{
        .source_window = .fromInt(1),
        .character_name = &long_name,
        .text = long_text,
        .notification_type = .fleet_invite,
        .timestamp = .{ .ms = 1 },
        .lead = .{ .length = 500, .color = 0xFF00FF00 },
    });

    const entry = &history.entries.items[0];
    try testing.expectEqualStrings(long_name[0..CHARACTER_NAME_MAX], entry.characterName());
    try testing.expectEqual(TEXT_MAX, entry.text().len);
    try testing.expect(std.mem.startsWith(u8, entry.text(), "line one line two "));
    try testing.expectEqual(TEXT_MAX, entry.lead.?.length);
    try testing.expectEqual(0xFF00FF00, entry.lead.?.color);
}

test "hideNames swaps the user's characters for their stand-ins in each entry's name and text" {
    var book: name_book.NameBook = .{};
    defer book.deinit(testing.allocator);
    try book.add(testing.allocator, "Alpha");
    try book.add(testing.allocator, "Bravo");
    var shown: config.Config = try .buildConfigFromJson(testing.allocator, "{}", "Test");
    defer shown.deinit();
    shown.name_book = &book;
    var history: History = .{};
    defer history.deinit(testing.allocator);
    try pushText(&history, "Fleet invite from Bravo", 1);
    const revision = history.revision;

    history.hideNames(&shown);
    const entry = &history.entries.items[0];
    try testing.expectEqualStrings("Pilot 1", entry.characterName());
    try testing.expectEqualStrings("Fleet invite from Pilot 2", entry.text());
    try testing.expect(history.revision != revision);
}
