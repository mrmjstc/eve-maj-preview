//! Which names intel reports link are pilots, going by ESI's answers; no I/O.
const std = @import("std");
const history = @import("../notifications/history.zig");
const linked_names = @import("linked_names.zig");

const History = history.History;
const LinkedNames = linked_names.LinkedNames;

/// Names one request asks about; ESI takes more, but a report links few.
pub const MAX_REQUEST_NAMES = 100;
/// Past this many answers the book starts afresh, so a long session can't grow it without end.
const MAX_ANSWERS = 8000;
/// The most names looked at in one set of reports, newest first, so they can't fill the book and have it start afresh over and over.
const MAX_REPORT_NAMES = MAX_ANSWERS / 2;

/// What ESI knows a name as.
pub const Answer = union(enum) {
    nobody,
    /// A ship or another item, which wins over a pilot of the same name.
    item,
    /// The pilot's character ID.
    pilot: u64,
};

pub const Pilot = struct {
    /// Borrows from the linked names it was found in.
    name: []const u8,
    id: u64,
};

/// The pilots one report names.
pub const Found = struct {
    /// Only the first `count` are set.
    items: [linked_names.MAX_PARTS]Pilot = undefined,
    count: usize = 0,
    /// Some of its names are still unanswered.
    is_incomplete: bool = false,

    pub fn slice(self: *const Found) []const Pilot {
        return self.items[0..self.count];
    }

    fn add(self: *Found, pilot: Pilot) void {
        for (self.slice()) |known| {
            if (known.id == pilot.id) return;
        }
        self.items[self.count] = pilot;
        self.count += 1;
    }
};

/// The parts of ESI's /universe/ids/ reply read here.
const IdsReply = struct {
    characters: []const NamedId = &.{},
    inventory_types: []const NamedId = &.{},

    const NamedId = struct { id: u64, name: []const u8 };
};

/// ESI's answers so far; main thread only.
pub const PilotBook = struct {
    /// By name, as reports spell it; each key is owned, freed in deinit.
    answers: std.StringHashMapUnmanaged(Answer) = .empty,

    pub fn deinit(self: *PilotBook, allocator: std.mem.Allocator) void {
        self.clear(allocator);
        self.answers.deinit(allocator);
    }

    pub fn isFull(self: *const PilotBook) bool {
        return self.answers.count() >= MAX_ANSWERS;
    }

    pub fn clear(self: *PilotBook, allocator: std.mem.Allocator) void {
        var names = self.answers.keyIterator();
        while (names.next()) |name| allocator.free(name.*);
        self.answers.clearRetainingCapacity();
    }

    /// `name` is copied.
    pub fn record(self: *PilotBook, allocator: std.mem.Allocator, name: []const u8, answer: Answer) !void {
        if (self.answers.getPtr(name)) |known| {
            known.* = answer;
            return;
        }
        const owned_name = try allocator.dupe(u8, name);
        errdefer allocator.free(owned_name);
        try self.answers.put(allocator, owned_name, answer);
    }

    /// One pilot for each part at most: the longest name ESI knows, unless that's an item's.
    pub fn find(self: *const PilotBook, names: *const LinkedNames) Found {
        var found: Found = .{};
        var parts = names.parts();
        while (parts.next()) |part| {
            var candidates = linked_names.candidates(part);
            while (candidates.next()) |name| {
                const answer = self.answers.get(name) orelse {
                    found.is_incomplete = true;
                    break;
                };
                switch (answer) {
                    .nobody => continue,
                    .item => {},
                    .pilot => |id| found.add(.{ .name = name, .id = id }),
                }
                break;
            }
        }
        return found;
    }

    /// The names in `reports` without an answer, newest first, each once and MAX_REQUEST_NAMES at most; the list and its names are in `arena`.
    pub fn unansweredNames(self: *const PilotBook, arena: std.mem.Allocator, reports: *const History) ![]const []const u8 {
        var unanswered: std.array_hash_map.String(void) = .empty;
        var looked_at_count: usize = 0;
        for (reports.entries.items) |*entry| {
            const facts = if (entry.intel) |*intel| intel else continue;
            var parts = facts.linked_names.parts();
            while (parts.next()) |part| {
                var candidates = linked_names.candidates(part);
                while (candidates.next()) |name| {
                    if (looked_at_count == MAX_REPORT_NAMES) return unanswered.keys();
                    looked_at_count += 1;
                    if (self.answers.contains(name) or unanswered.contains(name)) continue;
                    if (unanswered.count() == MAX_REQUEST_NAMES) return unanswered.keys();
                    try unanswered.put(arena, try arena.dupe(u8, name), {});
                }
            }
        }
        return unanswered.keys();
    }
};

/// ESI's reply to a /universe/ids/ request for `names`, as one answer for each; the result is in `arena`.
pub fn readReply(arena: std.mem.Allocator, body: []const u8, names: []const []const u8) ![]const Answer {
    const reply = try std.json.parseFromSliceLeaky(IdsReply, arena, body, .{ .ignore_unknown_fields = true });
    const answers = try arena.alloc(Answer, names.len);
    for (names, answers) |name, *answer| answer.* = answerFor(&reply, name);
    return answers;
}

/// ESI matches in any case, but a linked pilot is spelled as ESI has it, which tells "gate" from the pilot GATE.
fn answerFor(reply: *const IdsReply, name: []const u8) Answer {
    for (reply.inventory_types) |item| {
        if (std.ascii.eqlIgnoreCase(item.name, name)) return .item;
    }
    for (reply.characters) |character| {
        if (std.mem.eql(u8, character.name, name)) return .{ .pilot = character.id };
    }
    return .nobody;
}

const testing = std.testing;
const EMPTY_CHARACTERS: std.StringHashMapUnmanaged(void) = .empty;

test "a reply tells pilots from items and from names spelled another way" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const body =
        \\{"characters":[{"id":90000001,"name":"Ormu Tash"},{"id":90000002,"name":"GATE"},{"id":90000003,"name":"Hecate"}],
        \\"inventory_types":[{"id":35683,"name":"Hecate"}],"systems":[{"id":30000142,"name":"Jita"}]}
    ;
    const answers = try readReply(arena_state.allocator(), body, &.{ "Ormu Tash", "gate", "Hecate", "Ormu" });
    try testing.expectEqualDeep(&[_]Answer{ .{ .pilot = 90000001 }, .nobody, .item, .nobody }, answers);
}

test "a reply that matches nothing is an empty object" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const answers = try readReply(arena_state.allocator(), "{}", &.{"Ormu Tash"});
    try testing.expectEqualDeep(&[_]Answer{.nobody}, answers);
}

test "find takes each part's longest known name, and none from a part that starts with an item" {
    var book: PilotBook = .{};
    defer book.deinit(testing.allocator);
    const names = linked_names.parse("WMH-SO  Ormu Tash hecate  Caldari Navy Hookbill  Ormu Tash", &EMPTY_CHARACTERS);
    try testing.expect(book.find(&names).is_incomplete);

    try book.record(testing.allocator, "Ormu Tash hecate", .nobody);
    try book.record(testing.allocator, "Ormu Tash", .{ .pilot = 1 });
    try book.record(testing.allocator, "Ormu", .{ .pilot = 2 });
    try book.record(testing.allocator, "Caldari Navy Hookbill", .item);
    try book.record(testing.allocator, "Caldari Navy", .nobody);
    try book.record(testing.allocator, "Caldari", .{ .pilot = 3 });
    const found = book.find(&names);
    try testing.expect(!found.is_incomplete);
    try testing.expectEqual(1, found.count);
    try testing.expectEqualStrings("Ormu Tash", found.slice()[0].name);
    try testing.expectEqual(1, found.slice()[0].id);
}

test "unansweredNames lists each name once, leaving out the answered" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var reports: History = .{};
    defer reports.deinit(testing.allocator);
    for (0..2) |_| {
        try reports.push(testing.allocator, .{
            .source_window = .fromInt(1),
            .character_name = "Alpha",
            .text = "WMH-SO",
            .notification_type = .chat_intel,
            .timestamp = .{ .ms = 1 },
            .intel = .{ .jumps = 1, .is_clear = false, .linked_names = linked_names.parse("WMH-SO  Ormu Tash", &EMPTY_CHARACTERS) },
        });
    }
    var book: PilotBook = .{};
    defer book.deinit(testing.allocator);
    const both = try book.unansweredNames(arena_state.allocator(), &reports);
    try testing.expectEqual(2, both.len);
    try testing.expectEqualStrings("Ormu Tash", both[0]);

    try book.record(testing.allocator, "Ormu Tash", .{ .pilot = 1 });
    const rest = try book.unansweredNames(arena_state.allocator(), &reports);
    try testing.expectEqual(1, rest.len);
    try testing.expectEqualStrings("Ormu", rest[0]);
}

test "more names than a book holds are asked about until the newest are answered, and never over again" {
    var reports: History = .{ .lifetime_ms = 1 };
    defer reports.deinit(testing.allocator);
    // Two names each, "Pilot1 Tash" and "Pilot1", so past MAX_ANSWERS in all.
    for (0..MAX_ANSWERS * 5 / 8) |index| {
        var text_buffer: [32]u8 = undefined;
        const text = std.mem.print(&text_buffer, "WMH-SO  Pilot{d} Tash", .{index}) catch unreachable;
        try reports.push(testing.allocator, .{
            .source_window = .fromInt(1),
            .character_name = "Alpha",
            .text = text,
            .notification_type = .chat_intel,
            .timestamp = .{},
            .intel = .{ .jumps = 1, .is_clear = false, .linked_names = linked_names.parse(text, &EMPTY_CHARACTERS) },
        });
    }
    var book: PilotBook = .{};
    defer book.deinit(testing.allocator);
    for (0..MAX_ANSWERS / MAX_REQUEST_NAMES) |_| {
        var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena_state.deinit();
        const names = try book.unansweredNames(arena_state.allocator(), &reports);
        if (names.len == 0) break;
        for (names) |name| try book.record(testing.allocator, name, .nobody);
    } else return error.TestAskedOverAgain;
    try testing.expect(!book.isFull());
    try testing.expect(!book.find(&reports.entries.items[0].intel.?.linked_names).is_incomplete);
}
