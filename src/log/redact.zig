//! Swaps character names, profile names and private folders in log lines for codes, so a log is safe to post publicly.
const std = @import("std");

const SipHash = std.crypto.auth.siphash.SipHash64(2, 4);

pub const MAX_ENTRIES = 512;
/// Room for every entry's text and replacement, back to back.
const TEXT_CAPACITY = 32 * 1024;

pub const Key = [SipHash.key_length]u8;

pub const Kind = enum {
    character,
    character_id,
    profile,

    fn prefix(self: Kind) []const u8 {
        return switch (self) {
            .character => "Pilot",
            .character_id => "Id",
            .profile => "Profile",
        };
    }
};

pub const Hidden = union(enum) {
    /// Shown as a code such as Pilot-3FA9C1, the same for the same name under the same key.
    coded: Kind,
    /// Shown as this text, such as "%USERPROFILE%"; copied by add.
    replaced: []const u8,
};

/// Fixed-size, so the logger can keep one without an allocator.
pub const List = struct {
    /// Longest text first, so a name is never cut short by a shorter one it starts with.
    entries: [MAX_ENTRIES]Entry = undefined,
    entry_count: usize = 0,
    text: [TEXT_CAPACITY]u8 = undefined,
    text_length: usize = 0,
    /// The entries' lowercased first bytes, so most of a line is passed over without comparing.
    first_bytes: std.bit_set.Static(256) = .empty,

    /// Does nothing for empty text or text already listed, in any case.
    pub fn add(self: *List, text: []const u8, hidden: Hidden) error{ListFull}!void {
        if (text.len == 0) return;
        for (self.entries[0..self.entry_count]) |entry| {
            if (std.ascii.eqlIgnoreCase(self.slice(entry.text), text)) return;
        }
        const replacement_length = switch (hidden) {
            .coded => 0,
            .replaced => |replacement| replacement.len,
        };
        if (self.entry_count == MAX_ENTRIES or text.len + replacement_length > TEXT_CAPACITY - self.text_length) return error.ListFull;

        const entry: Entry = .{
            .text = self.store(text),
            .shown_as = switch (hidden) {
                .coded => |kind| .{ .coded = kind },
                .replaced => |replacement| .{ .replaced = self.store(replacement) },
            },
        };
        var index = self.entry_count;
        while (index > 0 and self.entries[index - 1].text.length < text.len) : (index -= 1) {
            self.entries[index] = self.entries[index - 1];
        }
        self.entries[index] = entry;
        self.entry_count += 1;
        self.first_bytes.set(std.ascii.toLower(text[0]));
    }

    /// Fails rather than cut a line short, so a caller can't write out part of a name.
    pub fn redact(self: *const List, key: *const Key, line: []const u8, output: []u8) error{WriteFailed}![]const u8 {
        var writer: std.Io.Writer = .fixed(output);
        var uncopied_index: usize = 0;
        var index: usize = 0;
        while (index < line.len) {
            const entry = self.matchAt(line, index) orelse {
                index += 1;
                continue;
            };
            try writer.writeAll(line[uncopied_index..index]);
            switch (entry.shown_as) {
                .coded => |kind| try writeCode(&writer, key, kind, self.slice(entry.text)),
                .replaced => |replacement| try writer.writeAll(self.slice(replacement)),
            }
            index += entry.text.length;
            uncopied_index = index;
        }
        try writer.writeAll(line[uncopied_index..]);
        return writer.buffered();
    }

    /// Only whole words: a name doesn't match inside a longer word, such as "Ra" in "Rain".
    fn matchAt(self: *const List, line: []const u8, index: usize) ?Entry {
        if (!self.first_bytes.isSet(std.ascii.toLower(line[index]))) return null;
        if (index > 0 and isWordByte(line[index - 1]) and isWordByte(line[index])) return null;
        for (self.entries[0..self.entry_count]) |entry| {
            const text = self.slice(entry.text);
            if (text.len > line.len - index) continue;
            if (!std.ascii.eqlIgnoreCase(line[index..][0..text.len], text)) continue;
            const end = index + text.len;
            if (end < line.len and isWordByte(line[end]) and isWordByte(line[end - 1])) continue;
            return entry;
        }
        return null;
    }

    fn store(self: *List, bytes: []const u8) Span {
        const span: Span = .{ .start = @intCast(self.text_length), .length = @intCast(bytes.len) };
        @memcpy(self.text[self.text_length..][0..bytes.len], bytes);
        self.text_length += bytes.len;
        return span;
    }

    fn slice(self: *const List, span: Span) []const u8 {
        return self.text[span.start..][0..span.length];
    }
};

/// A run of List.text.
const Span = struct { start: u16, length: u16 };

comptime {
    std.debug.assert(TEXT_CAPACITY <= std.math.maxInt(@FieldType(Span, "start")));
}

const Entry = struct {
    text: Span,
    shown_as: union(enum) { coded: Kind, replaced: Span },
};

/// `path` with each backslash doubled, as JSON writes it.
pub fn jsonEscaped(buffer: []u8, path: []const u8) error{WriteFailed}![]const u8 {
    var writer: std.Io.Writer = .fixed(buffer);
    for (path) |c| {
        if (c == '\\') try writer.writeAll("\\\\") else try writer.writeByte(c);
    }
    return writer.buffered();
}

/// Hashes the lowercased text, so any spelling of one name gets one code; the key keeps anyone from confirming a guessed name by hashing it.
fn writeCode(writer: *std.Io.Writer, key: *const Key, kind: Kind, text: []const u8) error{WriteFailed}!void {
    var hasher: SipHash = .init(key);
    hasher.update(&.{@backingInt(kind)});
    var lowered: [64]u8 = undefined;
    var rest = text;
    while (rest.len > 0) {
        const chunk = rest[0..@min(rest.len, lowered.len)];
        hasher.update(std.ascii.lowerString(&lowered, chunk));
        rest = rest[chunk.len..];
    }
    const code: u24 = @truncate(hasher.finalInt() >> 40);
    try writer.print("{s}-{X:0>6}", .{ kind.prefix(), code });
}

/// UTF-8 bytes count, so a match never ends inside a non-ASCII letter; an underscore doesn't, as file names join IDs with one.
fn isWordByte(byte: u8) bool {
    return std.ascii.isAlphanumeric(byte) or byte >= 0x80;
}

const testing = std.testing;
const TEST_KEY: Key = @splat(7);

fn redactForTest(list: *const List, line: []const u8, output: []u8) ![]const u8 {
    return list.redact(&TEST_KEY, line, output);
}

test "a character's name becomes the same code everywhere it appears, in any case" {
    var list: List = .{};
    try list.add("Mr Majestic", .{ .coded = .character });
    var output: [128]u8 = undefined;
    const line = try redactForTest(&list, "Cycling to: Mr Majestic, after mr majestic", &output);
    try testing.expect(std.mem.find(u8, line, "ajestic") == null);
    const first = std.mem.find(u8, line, "Pilot-").?;
    const second = std.mem.findLast(u8, line, "Pilot-").?;
    try testing.expect(first != second);
    try testing.expectEqualStrings(line[first..][0..12], line[second..][0..12]);
}

test "a name's code changes with the key" {
    var list: List = .{};
    try list.add("Crixik", .{ .coded = .character });
    var first_output: [64]u8 = undefined;
    var second_output: [64]u8 = undefined;
    const other_key: Key = @splat(8);
    const first = try list.redact(&TEST_KEY, "Crixik", &first_output);
    const second = try list.redact(&other_key, "Crixik", &second_output);
    try testing.expect(!std.mem.eql(u8, first, second));
}

test "a name inside a longer word is left alone" {
    var list: List = .{};
    try list.add("Ra", .{ .coded = .character });
    var output: [64]u8 = undefined;
    try testing.expectEqualStrings("Rain, Terra", try redactForTest(&list, "Rain, Terra", &output));
}

test "a character ID joined to a file name by an underscore is hidden, but not inside a longer number" {
    var list: List = .{};
    try list.add("1590681075", .{ .replaced = "Id" });
    var output: [64]u8 = undefined;
    try testing.expectEqualStrings("Local_20261218_Id.txt, 21590681075", try redactForTest(&list, "Local_20261218_1590681075.txt, 21590681075", &output));
}

test "the longest listed name wins over one it starts with" {
    var list: List = .{};
    try list.add("Mr Majestic", .{ .replaced = "short" });
    try list.add("Mr Majestic Alt", .{ .replaced = "long" });
    var output: [64]u8 = undefined;
    try testing.expectEqualStrings("'long' and 'short'", try redactForTest(&list, "'Mr Majestic Alt' and 'Mr Majestic'", &output));
}

test "a folder becomes its replacement, and a longer folder inside it its own" {
    var list: List = .{};
    try list.add("C:\\Users\\live", .{ .replaced = "%USERPROFILE%" });
    try list.add("C:\\Users\\live\\Documents", .{ .replaced = "%DOCUMENTS%" });
    var output: [128]u8 = undefined;
    try testing.expectEqualStrings(
        "Watching '%DOCUMENTS%\\EVE\\logs' and '%USERPROFILE%\\x', not 'C:\\Users\\lively'",
        try redactForTest(&list, "Watching 'C:\\Users\\live\\Documents\\EVE\\logs' and 'C:\\Users\\live\\x', not 'C:\\Users\\lively'", &output),
    );
}

test "jsonEscaped doubles each backslash" {
    var buffer: [32]u8 = undefined;
    try testing.expectEqualStrings("C:\\\\Users\\\\live", try jsonEscaped(&buffer, "C:\\Users\\live"));
}

test "a name listed twice in different case is kept once" {
    var list: List = .{};
    try list.add("dannyboost", .{ .coded = .character });
    try list.add("DannyBoost", .{ .coded = .character });
    try testing.expectEqual(1, list.entry_count);
}

test "a line that grows past the output fails rather than come out cut" {
    var list: List = .{};
    try list.add("Ra", .{ .replaced = "a much longer replacement" });
    var output: [16]u8 = undefined;
    try testing.expectError(error.WriteFailed, redactForTest(&list, "Ra Ra", &output));
}

test "a full list refuses another name" {
    var list: List = .{};
    var name_buffer: [8]u8 = undefined;
    for (0..MAX_ENTRIES) |i| try list.add(std.mem.print(&name_buffer, "n{d}", .{i}) catch unreachable, .{ .coded = .character });
    try testing.expectError(error.ListFull, list.add("one more", .{ .coded = .character }));
}
