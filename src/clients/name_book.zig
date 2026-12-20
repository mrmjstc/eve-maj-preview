//! The stand-ins Hide Character Names shows for the user's characters, Pilot 1, Pilot 2 and on, in the order the app first meets them; no I/O.
const std = @import("std");
const utf8 = @import("../util/utf8.zig");

pub const NameBook = struct {
    /// Owned; a name's number is its position, from 1.
    names: std.ArrayList([]const u8) = .empty,
    /// Owned; "Pilot N" for the name at the same position.
    labels: std.ArrayList([]const u8) = .empty,

    pub fn deinit(self: *NameBook, allocator: std.mem.Allocator) void {
        for (self.names.items) |name| allocator.free(name);
        for (self.labels.items) |label| allocator.free(label);
        self.names.deinit(allocator);
        self.labels.deinit(allocator);
    }

    /// Numbers `name` next, unless it has a number already in any case; copies it.
    pub fn add(self: *NameBook, allocator: std.mem.Allocator, name: []const u8) !void {
        if (name.len == 0 or self.indexOf(name) != null) return;
        try self.names.ensureUnusedCapacity(allocator, 1);
        try self.labels.ensureUnusedCapacity(allocator, 1);
        const label = try allocator.print("Pilot {d}", .{self.names.items.len + 1});
        errdefer allocator.free(label);
        const copy = try allocator.dupe(u8, name);
        self.names.appendAssumeCapacity(copy);
        self.labels.appendAssumeCapacity(label);
    }

    /// Null for a name never added.
    pub fn labelFor(self: *const NameBook, name: []const u8) ?[]const u8 {
        return self.labels.items[self.indexOf(name) orelse return null];
    }

    /// `text`, or a copy in `buffer` with each added name as a whole word swapped for its label, cut short if `buffer` fills but never inside a name.
    pub fn redact(self: *const NameBook, text: []const u8, buffer: []u8) []const u8 {
        if (self.nextMatch(text, 0) == null) return text;
        var writer: std.Io.Writer = .fixed(buffer);
        var copied_index: usize = 0;
        var search_index: usize = 0;
        while (self.nextMatch(text, search_index)) |match| {
            writer.writeAll(text[copied_index..match.start]) catch return cut(&writer);
            writer.writeAll(self.labels.items[match.name_index]) catch return cut(&writer);
            copied_index = match.start + self.names.items[match.name_index].len;
            search_index = copied_index;
        }
        writer.writeAll(text[copied_index..]) catch return cut(&writer);
        return writer.buffered();
    }

    fn indexOf(self: *const NameBook, name: []const u8) ?usize {
        for (self.names.items, 0..) |known, index| {
            if (std.ascii.eqlIgnoreCase(known, name)) return index;
        }
        return null;
    }

    /// The first name in `text` from `from` on, the longest where several start at one place.
    fn nextMatch(self: *const NameBook, text: []const u8, from: usize) ?Match {
        var start = from;
        while (start < text.len) : (start += 1) {
            if (start > 0 and isWordByte(text[start - 1]) and isWordByte(text[start])) continue;
            var best: ?Match = null;
            for (self.names.items, 0..) |name, index| {
                if (name.len > text.len - start) continue;
                if (best) |found| {
                    if (name.len <= self.names.items[found.name_index].len) continue;
                }
                if (!std.ascii.eqlIgnoreCase(text[start..][0..name.len], name)) continue;
                const end = start + name.len;
                if (end < text.len and isWordByte(text[end]) and isWordByte(text[end - 1])) continue;
                best = .{ .start = start, .name_index = index };
            }
            if (best) |found| return found;
        }
        return null;
    }
};

const Match = struct { start: usize, name_index: usize };

/// What a full `writer` holds, cut at a character's start so no character is left split.
fn cut(writer: *std.Io.Writer) []const u8 {
    const written = writer.buffered();
    if (written.len == 0) return written;
    return written[0..utf8.prefixLength(written, written.len - 1)];
}

/// As log/redact.zig's: UTF-8 bytes count, so a match never ends inside a non-ASCII letter.
fn isWordByte(byte: u8) bool {
    return std.ascii.isAlphanumeric(byte) or byte >= 0x80;
}

const testing = std.testing;

fn testBook(names: []const []const u8) !NameBook {
    var book: NameBook = .{};
    errdefer book.deinit(testing.allocator);
    for (names) |name| try book.add(testing.allocator, name);
    return book;
}

test "add numbers names in the order they come, once each in any case" {
    var book = try testBook(&.{ "Mr Majestic", "Scout Alt", "mr majestic" });
    defer book.deinit(testing.allocator);
    try testing.expectEqualStrings("Pilot 1", book.labelFor("Mr Majestic").?);
    try testing.expectEqualStrings("Pilot 2", book.labelFor("SCOUT ALT").?);
    try testing.expectEqual(null, book.labelFor("Someone Else"));
}

test "redact swaps whole names for their labels and leaves other text alone" {
    var book = try testBook(&.{ "Mr Majestic", "Ra" });
    defer book.deinit(testing.allocator);
    var buffer: [128]u8 = undefined;
    try testing.expectEqualStrings("Fleet invite from Pilot 1, then Pilot 2 in Rain", book.redact("Fleet invite from mr majestic, then Ra in Rain", &buffer));
}

test "redact prefers the longer of two names starting at one place" {
    var book = try testBook(&.{ "Bob", "Bob Jr" });
    defer book.deinit(testing.allocator);
    var buffer: [64]u8 = undefined;
    try testing.expectEqualStrings("Pilot 2 and Pilot 1", book.redact("Bob Jr and Bob", &buffer));
}

test "redact returns text without a name as it is" {
    var book = try testBook(&.{"Mr Majestic"});
    defer book.deinit(testing.allocator);
    var buffer: [8]u8 = undefined;
    const text = "Warp scrambled by a Gist Seraphim";
    try testing.expectEqual(text.ptr, book.redact(text, &buffer).ptr);
}

test "redact cuts the text short rather than write part of a name" {
    var book = try testBook(&.{"Mr Majestic"});
    defer book.deinit(testing.allocator);
    var buffer: [10]u8 = undefined;
    const redacted = book.redact("Hello Mr Majestic", &buffer);
    try testing.expect(std.mem.find(u8, redacted, "Maj") == null);
    try testing.expect(std.mem.startsWith(u8, redacted, "Hello "));
}

test "redact cuts a full buffer at a character's start" {
    var book = try testBook(&.{"Mr Majestic"});
    defer book.deinit(testing.allocator);
    var buffer: [9]u8 = undefined;
    const redacted = book.redact("Pilot ëë Mr Majestic", &buffer);
    try testing.expect(std.unicode.utf8ValidateSlice(redacted));
}
