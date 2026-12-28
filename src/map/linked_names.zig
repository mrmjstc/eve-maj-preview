//! The names an intel message links, as far as its log line gives them away; no I/O.
const std = @import("std");
const universe = @import("universe.zig");

/// Of one message; later parts are left out.
pub const MAX_PARTS = 10;
/// How long EVE lets a character's name be.
const NAME_LENGTH_MIN = 3;
const NAME_LENGTH_MAX = 37;
const NAME_WORD_MAX = 3;
const TEXT_MAX = 240;
/// EVE's log puts two spaces after a dragged link, and marks it in no other way.
const LINK_GAP = "  ";
const PART_SEPARATOR = '\n';

/// What intel channels type beside a link that is also some pilot's name, or could be; matched in any case.
const SLANG = [_][]const u8{
    "afk",      "alt",     "and",     "any",     "back",    "blue",   "blues",    "bridge",   "bubble",  "bubbles",
    "camp",     "camped",  "camping", "clear",   "cloaked", "cloaky", "clr",      "combat",   "cyno",    "dock",
    "docked",   "drones",  "dropped", "dscan",   "ess",     "eyes",   "faction",  "fast",     "fleet",   "friendly",
    "from",     "gang",    "gate",    "going",   "gone",    "help",   "hostile",  "hostiles", "hunting", "inbound",
    "incoming", "intel",   "jumped",  "just",    "kill",    "killed", "last",     "left",     "local",   "logged",
    "logoff",   "moving",  "navy",    "near",    "neut",    "neuts",  "neutral",  "now",      "passing", "planet",
    "probes",   "red",     "reds",    "roaming", "safe",    "same",   "scan",     "scout",    "seen",    "small",
    "solo",     "spike",   "station", "status",  "still",   "stop",   "sun",      "tackle",   "tackled", "the",
    "undocked", "unknown", "update",  "visual",  "warp",    "warped", "wormhole",
};

/// Where a message may name pilots; fixed-size, so a report can carry it between threads.
pub const LinkedNames = struct {
    bytes: [TEXT_MAX]u8 = undefined,
    length: u8 = 0,

    pub fn isEmpty(self: *const LinkedNames) bool {
        return self.length == 0;
    }

    /// The first words of each linked part, for `candidates` to find a name in; borrows from `self`.
    pub fn parts(self: *const LinkedNames) std.mem.TokenIterator(u8, .scalar) {
        return std.mem.tokenizeScalar(u8, self.bytes[0..self.length], PART_SEPARATOR);
    }

    /// One that doesn't fit is left out.
    fn append(self: *LinkedNames, part: []const u8) void {
        const end = self.length + part.len + 1;
        if (end > self.bytes.len) return;
        @memcpy(self.bytes[self.length..][0..part.len], part);
        self.bytes[end - 1] = PART_SEPARATOR;
        self.length = @intCast(end);
    }
};

/// The names a part may start with, longest first, as nothing marks where a name ends and typed text begins.
pub const Candidates = struct {
    /// The next one to consider; borrows from the part.
    rest: []const u8,

    pub fn next(self: *Candidates) ?[]const u8 {
        while (self.rest.len > 0) {
            const name = self.rest;
            const last_space = std.mem.findScalarLast(u8, name, ' ');
            self.rest = name[0 .. last_space orelse 0];
            if (name.len < NAME_LENGTH_MIN or name.len > NAME_LENGTH_MAX) continue;
            if (last_space == null and isSlang(name)) continue;
            return name;
        }
        return null;
    }
};

pub fn candidates(part: []const u8) Candidates {
    return .{ .rest = part };
}

/// `body`: as logged, since collapsing its spaces loses the links.
/// `own_characters`: the user's, left out so that their names are never looked up.
pub fn parse(body: []const u8, own_characters: *const std.StringHashMapUnmanaged(void)) LinkedNames {
    var names: LinkedNames = .{};
    // Without a link it's all typed text, where any word might be a name.
    if (std.mem.find(u8, body, LINK_GAP) == null) return names;
    var part_count: usize = 0;
    var parts = std.mem.splitSequence(u8, body, LINK_GAP);
    while (parts.next()) |part| {
        const words = leadingWords(std.mem.trim(u8, part, " "));
        if (startsWithSystem(words) or startsWithOwnCharacter(words, own_characters)) continue;
        var part_candidates = candidates(words);
        if (part_candidates.next() == null) continue;
        names.append(words);
        part_count += 1;
        if (part_count == MAX_PARTS) break;
    }
    return names;
}

/// The first NAME_WORD_MAX words, or fewer where one can't be part of a name.
fn leadingWords(part: []const u8) []const u8 {
    var end: usize = 0;
    var words = std.mem.tokenizeScalar(u8, part, ' ');
    for (0..NAME_WORD_MAX) |_| {
        const word = words.next() orelse break;
        for (word) |byte| {
            if (!isNameByte(byte)) return part[0..end];
        }
        end = words.index;
    }
    return part[0..end];
}

/// What EVE allows in a character's name, spaces aside.
fn isNameByte(byte: u8) bool {
    return std.ascii.isAlphanumeric(byte) or byte == '\'' or byte == '-' or byte == '.';
}

fn startsWithSystem(words: []const u8) bool {
    var rest = words;
    while (rest.len > 0) {
        if (universe.mentionedSystem(rest) != null) return true;
        rest = rest[0 .. std.mem.findScalarLast(u8, rest, ' ') orelse 0];
    }
    return false;
}

fn startsWithOwnCharacter(words: []const u8, own_characters: *const std.StringHashMapUnmanaged(void)) bool {
    var names = candidates(words);
    while (names.next()) |name| {
        if (own_characters.contains(name)) return true;
    }
    return false;
}

fn isSlang(word: []const u8) bool {
    for (SLANG) |slang| {
        if (std.ascii.eqlIgnoreCase(slang, word)) return true;
    }
    return false;
}

const testing = std.testing;

fn expectParts(expected: []const []const u8, body: []const u8) !void {
    const names = parse(body, &.empty);
    var parts = names.parts();
    for (expected) |part| try testing.expectEqualStrings(part, parts.next() orelse return error.TestUnexpectedResult);
    try testing.expect(parts.next() == null);
}

test "a pilot linked after a system is found, up to the words that may be its name" {
    try expectParts(&.{"Hatsashin Purvanen hecate"}, "WMH-SO  Hatsashin Purvanen hecate on gate");
    try expectParts(&.{ "Hatsashin Purvanen", "Ormu Tash" }, "Hatsashin Purvanen  Ormu Tash  WMH-SO");
}

test "a message without a link names no one" {
    try expectParts(&.{}, "WMH-SO Hatsashin Purvanen hecate");
}

test "systems, slang and words no name can have are left out" {
    try expectParts(&.{}, "WMH-SO  clr");
    try expectParts(&.{}, "Old Man Star  +5  nv");
    try expectParts(&.{}, "Jita  Kill: Hatsashin Purvanen (Hecate)");
}

test "the user's own characters are never candidates, whatever is typed after them" {
    var own_characters: std.StringHashMapUnmanaged(void) = .empty;
    defer own_characters.deinit(testing.allocator);
    try own_characters.put(testing.allocator, "Hatsashin Purvanen", {});
    const names = parse("WMH-SO  Hatsashin Purvanen hecate  Ormu Tash", &own_characters);
    var parts = names.parts();
    try testing.expectEqualStrings("Ormu Tash", parts.next().?);
    try testing.expect(parts.next() == null);
}

test "candidates run from the longest name to the first word, without slang or names too short or long" {
    var names = candidates("Ormu Tash hecate");
    try testing.expectEqualStrings("Ormu Tash hecate", names.next().?);
    try testing.expectEqualStrings("Ormu Tash", names.next().?);
    try testing.expectEqualStrings("Ormu", names.next().?);
    try testing.expect(names.next() == null);

    var typed = candidates("Spike in 1234567890123456789012345678901234567");
    try testing.expectEqualStrings("Spike in", typed.next().?);
    try testing.expect(typed.next() == null);
}

test "a message past the limits keeps what fits" {
    var body: [1000]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&body);
    for (0..MAX_PARTS + 2) |i| try writer.print("Pilot{d}  ", .{i});
    const many = parse(writer.buffered(), &.empty);
    var part_count: usize = 0;
    var parts = many.parts();
    while (parts.next()) |_| part_count += 1;
    try testing.expectEqual(MAX_PARTS, part_count);

    writer = .fixed(&body);
    for (0..MAX_PARTS) |i| try writer.print("Hatsashin Purvanen{d} of A Long Name{d}  ", .{ i, i });
    try testing.expect(!parse(writer.buffered(), &.empty).isEmpty());
}
