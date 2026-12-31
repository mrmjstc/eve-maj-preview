//! What EVE's log lines and file names say, with no I/O.
const std = @import("std");
const time_mod = @import("../util/time.zig");
const log_template = @import("log_template.zig");
const log_strings = @import("log_strings.zig");

/// Longer lines are dropped; combat lines with colour tags run to 2-3KB.
pub const MAX_LINE_LENGTH = 4000;
/// Its logs are the ones every character follows for its system; they're named this in every client language.
pub const LOCAL_CHANNEL = "Local";
/// What the names of its logs start with.
pub const LOCAL_FILE_PREFIX = LOCAL_CHANNEL ++ "_";
/// A full-width colon, which Chinese and Japanese text uses.
const WIDE_COLON = "\u{FF1A}";
/// "YYYYMMDD" in a log's name.
const STAMP_DATE_LENGTH = 8;
/// "YYYYMMDD_HHMMSS" in a log's name.
const STAMP_LENGTH = 15;
/// "_YYYYMMDD_HHMMSS_" between a channel and a character ID.
const FILE_STAMP_LENGTH = STAMP_LENGTH + 2;
/// Puts YYYYMMDD above HHMMSS in one timestamp number.
const DATE_SHIFT = 1000000;
/// EVE's tag on jump and undock lines.
const NONE_TAG = "(None) ";

pub const SystemSource = enum { chatlog, jump, undock, conduit };

/// `system` borrows from the parsed line or the static name table.
pub const SystemChange = struct { system: []const u8, source: SystemSource };

pub const Activity = enum { event, mining, bounty };

pub const GameLine = struct {
    system: ?SystemChange = null,
    activity: ?Activity = null,
};

pub const ChatMessage = struct {
    /// Borrows from the parsed line.
    speaker: []const u8,
    /// Borrows from the parsed line.
    body: []const u8,
};

const SpokenLine = struct {
    /// Borrows from the line.
    speaker: []const u8,
    /// Borrows from the line.
    text: []const u8,
};

pub const ChannelFile = struct {
    /// Borrows from the file name.
    channel: []const u8,
    /// See logFileTimestamp.
    timestamp: u64,
};

/// With its line's timestamp, so chatlog and gamelog finds can be compared for recency.
pub const SystemMatch = struct {
    /// Borrows from the scanned text or the static name table.
    system: []const u8,
    /// See leadingTimestamp; 0 if it couldn't be read.
    event_timestamp: u64,
};

/// Joins lines split across reads, holding a trailing incomplete one until its newline arrives.
pub const LineAssembler = struct {
    partial: std.ArrayList(u8) = .empty,
    /// Set once a held line outgrows max_length; the rest of it is dropped up to its newline.
    is_skipping: bool = false,
    max_length: usize = MAX_LINE_LENGTH,

    pub fn deinit(self: *LineAssembler, allocator: std.mem.Allocator) void {
        self.partial.deinit(allocator);
    }

    pub fn reset(self: *LineAssembler) void {
        self.partial.clearRetainingCapacity();
        self.is_skipping = false;
    }

    /// Calls `handler.onLine` per complete line, valid only during the call, and `handler.onLongLine` per line too long to keep.
    pub fn feed(self: *LineAssembler, allocator: std.mem.Allocator, text: []const u8, handler: anytype) !void {
        var rest = text;
        while (std.mem.findScalar(u8, rest, '\n')) |newline| {
            const piece = rest[0..newline];
            rest = rest[newline + 1 ..];
            if (self.partial.items.len == 0 and !self.is_skipping) {
                handler.onLine(piece);
                continue;
            }
            try self.hold(allocator, piece, handler);
            if (!self.is_skipping) handler.onLine(self.partial.items);
            self.reset();
        }
        if (rest.len > 0) try self.hold(allocator, rest, handler);
    }

    /// `handler` has `onLine([]const u8)` and `onLongLine(usize)`.
    fn hold(self: *LineAssembler, allocator: std.mem.Allocator, bytes: []const u8, handler: anytype) !void {
        if (self.is_skipping) return;
        if (self.partial.items.len + bytes.len > self.max_length) {
            handler.onLongLine(self.partial.items.len + bytes.len);
            self.partial.clearRetainingCapacity();
            self.is_skipping = true;
            return;
        }
        try self.partial.appendSlice(allocator, bytes);
    }
};

/// "[ time ] EVE System > Channel changed to Local : Jita" gives "Jita", in any client language; a player typing the same text doesn't match.
pub fn parseChatLine(line: []const u8) ?[]const u8 {
    const said = spokenLine(line) orelse return null;
    if (!isSystemSpeaker(said.speaker)) return null;
    const channel = log_template.captureAny(&log_strings.LOCAL_CHANGES, untilLineEnd(said.text)) orelse return null;
    const system = afterLastColon(channel) orelse return null;
    return log_template.resolveSystemName(system);
}

/// "[ time ] Some Pilot > text"; null for EVE's own lines, or an empty message.
pub fn parseChatMessage(line: []const u8) ?ChatMessage {
    const said = spokenLine(line) orelse return null;
    if (isSystemSpeaker(said.speaker)) return null;
    const body = std.mem.trim(u8, said.text, " \t");
    if (said.speaker.len == 0 or body.len == 0) return null;
    return .{ .speaker = said.speaker, .body = body };
}

/// EVE pads linked items with two spaces; cut to `out`'s length, and the result points into it.
pub fn collapseSpaces(text: []const u8, out: []u8) []const u8 {
    var length: usize = 0;
    for (text, 0..) |byte, index| {
        if (length == out.len) break;
        if (byte == ' ' and index > 0 and text[index - 1] == ' ') continue;
        out[length] = byte;
        length += 1;
    }
    return out[0..length];
}

/// Dispatches on the message's first characters, so each line is scanned once.
pub fn parseGameLine(line: []const u8) GameLine {
    const close = std.mem.find(u8, line, "] ") orelse return .{};
    const message = line[close + "] ".len ..];
    if (message.len < 2) return .{};

    if (message[0] != '(' or std.mem.startsWith(u8, message, NONE_TAG)) {
        // EVE tags jumps and undocks "(None)"; untagged ones are accepted too.
        const untagged = untilLineEnd(if (std.mem.startsWith(u8, message, NONE_TAG)) message[NONE_TAG.len..] else message);
        if (jumpDestination(untagged)) |system| return .{ .system = .{ .system = system, .source = .jump } };
        // An event too, so an undock also raises a generic notification.
        if (undockDestination(untagged)) |system| return .{ .system = .{ .system = system, .source = .undock }, .activity = .event };
        return if (message[0] == '(') .{ .activity = .event } else .{};
    }

    const tag = message[0 .. (std.mem.findScalar(u8, message, ')') orelse return .{}) + 1];
    if (std.mem.eql(u8, tag, "(notify)")) {
        // A conduit jump moves the character as well as showing a notification.
        const conduit: ?SystemChange = if (conduitDestination(message[tag.len..])) |system| .{ .system = system, .source = .conduit } else null;
        return .{ .system = conduit, .activity = .event };
    }
    // Info lines are the game's titled messages, a few of which alert.
    if (std.mem.eql(u8, tag, "(question)") or std.mem.eql(u8, tag, "(combat)") or std.mem.eql(u8, tag, "(info)")) return .{ .activity = .event };
    if (std.mem.eql(u8, tag, "(mining)")) return .{ .activity = .mining };
    if (std.mem.eql(u8, tag, "(bounty)")) return .{ .activity = .bounty };
    return .{};
}

/// A stargate jump's destination, in any client language; `text` is the message after its tag.
pub fn jumpDestination(text: []const u8) ?[]const u8 {
    const system = log_template.captureAny(&log_strings.JUMPS, text) orelse return null;
    return log_template.resolveSystemName(system);
}

/// A conduit jump's destination, in any client language; `text` is the message after its tag.
pub fn conduitDestination(text: []const u8) ?[]const u8 {
    const message = untilLineEnd(text);
    if (looseConduitDestination(message)) |system| return system;
    const system = log_template.captureAny(&log_strings.CONDUITS, message) orelse return null;
    return log_template.resolveSystemName(system);
}

/// The latest genuine Local change, skipping any a player typed.
pub fn lastSystemInChat(text: []const u8) ?SystemMatch {
    var lines_backward = std.mem.splitBackwardsScalar(u8, text, '\n');
    while (lines_backward.next()) |line| {
        if (parseChatLine(line)) |system| return .{ .system = system, .event_timestamp = leadingTimestamp(line) };
    }
    return null;
}

/// The latest jump, undock or conduit jump, skipping a line cut off before its timestamp.
pub fn lastSystemInGame(text: []const u8) ?SystemMatch {
    var lines_backward = std.mem.splitBackwardsScalar(u8, text, '\n');
    while (lines_backward.next()) |line| {
        if (!std.mem.startsWith(u8, std.mem.trimStart(u8, line, "\u{FEFF}"), "[ ")) continue;
        const change = parseGameLine(line).system orelse continue;
        return .{ .system = change.system, .event_timestamp = leadingTimestamp(line) };
    }
    return null;
}

/// YYYYMMDDHHMMSS from "[Local_]YYYYMMDD_HHMMSS[_<id>].txt", or 0 for any other name, such as a sync client's conflict copy.
pub fn logFileTimestamp(file_name: []const u8, is_chatlog: bool) u64 {
    if (!std.mem.endsWith(u8, file_name, ".txt")) return 0;
    var stamp = withoutTxt(file_name);
    if (is_chatlog) {
        if (!std.mem.startsWith(u8, stamp, LOCAL_FILE_PREFIX)) return 0;
        stamp = stamp[LOCAL_FILE_PREFIX.len..];
    }
    if (stamp.len < STAMP_LENGTH or stamp[STAMP_DATE_LENGTH] != '_') return 0;
    if (stamp.len > STAMP_LENGTH and (stamp[STAMP_LENGTH] != '_' or characterIdFromFileName(stamp) == null)) return 0;
    const date = std.fmt.parseInt(u64, stamp[0..STAMP_DATE_LENGTH], 10) catch return 0;
    const time = std.fmt.parseInt(u64, stamp[STAMP_DATE_LENGTH + 1 .. STAMP_LENGTH], 10) catch return 0;
    return date * DATE_SHIFT + time;
}

/// "<channel>_YYYYMMDD_HHMMSS_<id>.txt", read from its end, since a channel's name can hold anything; null for any other name.
pub fn channelFile(file_name: []const u8) ?ChannelFile {
    const id = characterIdFromFileName(file_name) orelse return null;
    const stem_length = withoutTxt(file_name).len;
    if (stem_length <= id.len + FILE_STAMP_LENGTH) return null;
    const channel_end = stem_length - id.len - FILE_STAMP_LENGTH;
    if (file_name[channel_end] != '_') return null;
    const timestamp = logFileTimestamp(file_name[channel_end + 1 ..], false);
    if (timestamp == 0) return null;
    return .{ .channel = file_name[0..channel_end], .timestamp = timestamp };
}

/// UTC Unix seconds for a logFileTimestamp; null for 0, or a month, day or time that's out of range.
pub fn logTimestampToUnixSeconds(timestamp: u64) ?i64 {
    const date: i64 = @intCast(timestamp / DATE_SHIFT);
    const time: i64 = @intCast(timestamp % DATE_SHIFT);
    const year = @divTrunc(date, 10000);
    const month = @mod(@divTrunc(date, 100), 100);
    const day = @mod(date, 100);
    const hour = @divTrunc(time, 10000);
    const minute = @mod(@divTrunc(time, 100), 100);
    const second = @mod(time, 100);
    if (month < 1 or month > 12 or day < 1 or day > 31 or hour > 23 or minute > 59 or second > 59) return null;
    return time_mod.unixSeconds(.{ .year = year, .month = month, .day = day, .hour = hour, .minute = minute, .second = second });
}

/// YYYYMMDD, as in a log's name.
pub fn logDate(unix_seconds: u64) u64 {
    const seconds: std.time.epoch.EpochSeconds = .{ .secs = unix_seconds };
    const year_day = seconds.getEpochDay().calculateYearDay();
    const month_day = year_day.calculateMonthDay();
    return @as(u64, year_day.year) * 10000 + @as(u64, month_day.month.numeric()) * 100 + month_day.day_index + 1;
}

/// logFileTimestamp's date, as logDate has it.
pub fn dateOfTimestamp(timestamp: u64) u64 {
    return timestamp / DATE_SHIFT;
}

/// The 8-13 digit character ID the name ends in, with or without ".txt"; null if there isn't one.
pub fn characterIdFromFileName(file_name: []const u8) ?[]const u8 {
    const name = withoutTxt(file_name);
    const underscore = std.mem.findScalarLast(u8, name, '_') orelse return null;
    const id = name[underscore + 1 ..];
    if (id.len < 8 or id.len > 13) return null;
    for (id) |c| if (!std.ascii.isDigit(c)) return null;
    return id;
}

/// YYYYMMDDHHMMSS from the "[ time ]" a whole line starts with, or 0.
pub fn leadingTimestamp(line: []const u8) u64 {
    const close = std.mem.findScalar(u8, line, ']') orelse return 0;
    const open = std.mem.findScalarLast(u8, line[0..close], '[') orelse return 0;
    const inner = std.mem.trim(u8, line[open + 1 .. close], " \t");

    if (inner.len < 19) return 0;
    if (inner[4] != '.' or inner[7] != '.' or inner[10] != ' ' or inner[13] != ':' or inner[16] != ':') return 0;

    const year = std.fmt.parseInt(u64, inner[0..4], 10) catch return 0;
    const month = std.fmt.parseInt(u64, inner[5..7], 10) catch return 0;
    const day = std.fmt.parseInt(u64, inner[8..10], 10) catch return 0;
    const hour = std.fmt.parseInt(u64, inner[11..13], 10) catch return 0;
    const minute = std.fmt.parseInt(u64, inner[14..16], 10) catch return 0;
    const second = std.fmt.parseInt(u64, inner[17..19], 10) catch return 0;
    return (year * 10000 + month * 100 + day) * DATE_SHIFT + (hour * 10000 + minute * 100 + second);
}

/// The character a log's header names, labelled in any client language; chatlogs label it in English whatever the language.
pub fn listenerName(header: []const u8) ?[]const u8 {
    for (log_strings.LISTENER_LABELS) |label| {
        var search_start: usize = 0;
        while (std.mem.findPos(u8, header, search_start, label)) |match_index| {
            search_start = match_index + label.len;
            const after = header[search_start..];
            const value = if (std.mem.startsWith(u8, after, ":")) after[1..] else if (std.mem.startsWith(u8, after, WIDE_COLON)) after[WIDE_COLON.len..] else continue;
            return nonEmpty(untilLineEnd(value));
        }
    }
    return null;
}

/// "[ time ] speaker > text", split at the first arrow: pilot names can't hold one, but a message can.
fn spokenLine(line: []const u8) ?SpokenLine {
    const stamped = std.mem.trimStart(u8, line, "\u{FEFF}");
    if (!std.mem.startsWith(u8, stamped, "[ ")) return null;
    const close = std.mem.find(u8, stamped, " ] ") orelse return null;
    const rest = stamped[close + " ] ".len ..];
    const arrow = std.mem.find(u8, rest, " > ") orelse return null;
    return .{ .speaker = rest[0..arrow], .text = rest[arrow + " > ".len ..] };
}

/// EVE's own lines, such as a channel's MOTD on joining, which are never someone talking.
fn isSystemSpeaker(speaker: []const u8) bool {
    for (log_strings.SYSTEM_SPEAKERS) |name| {
        if (std.mem.eql(u8, speaker, name)) return true;
    }
    return false;
}

/// "Local : Jita" gives "Jita".
fn afterLastColon(text: []const u8) ?[]const u8 {
    const narrow = if (std.mem.findScalarLast(u8, text, ':')) |index| index + 1 else 0;
    const wide = if (std.mem.findLast(u8, text, WIDE_COLON)) |index| index + WIDE_COLON.len else 0;
    const start = @max(narrow, wide);
    if (start == 0) return null;
    return nonEmpty(std.mem.trim(u8, text[start..], " \t"));
}

fn undockDestination(text: []const u8) ?[]const u8 {
    const system = log_template.captureAny(&log_strings.UNDOCKS, text) orelse return null;
    return log_template.resolveSystemName(system);
}

/// English wording, tried first since the game writes some that no localization table holds, e.g. "The Conduit Field jumps you to [System]."
fn looseConduitDestination(text: []const u8) ?[]const u8 {
    if (std.mem.find(u8, text, "Conduit Field") == null) return null;
    const needle = "jumps you to ";
    const match_index = std.mem.find(u8, text, needle) orelse return null;
    const after = text[match_index + needle.len ..];
    const end = std.mem.findAny(u8, after, "\r\n.,") orelse after.len;
    return nonEmpty(std.mem.trim(u8, after[0..end], " \t"));
}

fn untilLineEnd(text: []const u8) []const u8 {
    const end = std.mem.findAny(u8, text, "\r\n\x00") orelse text.len;
    return std.mem.trim(u8, text[0..end], " \t");
}

fn nonEmpty(text: []const u8) ?[]const u8 {
    return if (text.len == 0) null else text;
}

fn withoutTxt(file_name: []const u8) []const u8 {
    return if (std.mem.endsWith(u8, file_name, ".txt")) file_name[0 .. file_name.len - ".txt".len] else file_name;
}

const testing = std.testing;

const Collector = struct {
    lines: *std.ArrayList([]const u8),
    long_lines: *usize,

    /// Test only: an out-of-memory here fails the run, as a handler can't return an error.
    fn onLine(self: Collector, line: []const u8) void {
        self.lines.append(testing.allocator, testing.allocator.dupe(u8, line) catch unreachable) catch unreachable;
    }

    fn onLongLine(self: Collector, _: usize) void {
        self.long_lines.* += 1;
    }
};

fn freeLines(lines: *std.ArrayList([]const u8)) void {
    for (lines.items) |line| testing.allocator.free(line);
    lines.deinit(testing.allocator);
}

test "parseChatLine reads the system from a Local channel change" {
    try testing.expectEqualStrings("Jita", parseChatLine("\u{FEFF}[ 2026.09.21 21:10:31 ] EVE System > Channel changed to Local : Jita").?);
    try testing.expect(parseChatLine("[ 2026.09.21 21:10:31 ] Someone > Channel changed to Local : Jita") == null);
}

test "parseChatLine reads a Local change in every client language" {
    try testing.expectEqualStrings("Jita", parseChatLine("[ 2026.09.21 21:10:31 ] EVE-System > Chatkanal geändert zu Lokal : Jita").?);
    try testing.expectEqualStrings("Jita", parseChatLine("[ 2026.09.21 21:10:31 ] Sistema EVE > El canal ha cambiado a Local : Jita.").?);
    try testing.expectEqualStrings("Jita", parseChatLine("[ 2026.09.21 21:10:31 ] EVE システム > チャンネル名が ローカル : ジタ に変更されました").?);
    try testing.expectEqualStrings("Jita", parseChatLine("[ 2026.09.21 21:10:31 ] 이브 시스템 > 지역 : 지타 채널로 변경").?);
    try testing.expectEqualStrings("Jita", parseChatLine("[ 2026.09.21 21:10:31 ] Система EVE > Канал изменен на Локальный : Jita").?);
    try testing.expectEqualStrings("Jita", parseChatLine("[ 2026.07.13 03:39:16 ] EVE系统 > 频道更换为本地：吉他").?);
}

test "parseChatLine reads a Local change written as the prefix and then the channel" {
    try testing.expectEqualStrings("Jita", parseChatLine("[ 2026.09.21 21:10:31 ] EVE システム > 変更後のチャンネル名 : ローカル : ジタ").?);
    try testing.expectEqualStrings("Jita", parseChatLine("[ 2026.09.21 21:10:31 ] 이브 시스템 > 채널 이름 변경됨 지역 : 지타").?);
    try testing.expectEqualStrings("Jita", parseChatLine("[ 2026.09.21 21:10:31 ] Sistema EVE > El canal ha cambiado a Local : Jita").?);
}

test "parseChatLine reads Local changes copied from real German and Russian logs" {
    try testing.expectEqualStrings("Jita", parseChatLine("\u{FEFF}[ 2017.04.20 13:49:01 ] EVE-System > Chatkanal geändert zu Lokal: Jita*").?);
    try testing.expectEqualStrings("0-GZX9", parseChatLine("\u{FEFF}[ 2016.12.24 07:35:08 ] Система EVE > Канал изменен на Локальный: 0-GZX9").?);
    try testing.expectEqualStrings("Jita", parseChatLine("[ 2026.11.20 11:33:46 ] EVE系统 > 频道更换为本地：吉他*").?);
}

test "parseChatLine ignores a Local change typed by a player" {
    try testing.expect(parseChatLine("\u{FEFF}[ 2026.09.21 21:10:31 ] Some Pilot > EVE System > Channel changed to Local : Jita") == null);
    try testing.expect(parseChatLine("\u{FEFF}[ 2026.09.21 21:10:31 ] Some Pilot > [ 2099.01.01 00:00:00 ] EVE System > Channel changed to Local : Jita") == null);
}

test "parseChatMessage splits a pilot's line at the first arrow" {
    const message = parseChatMessage("\u{FEFF}[ 2026.10.29 21:27:13 ] Some Pilot > C-J6MT > MR4-MY hostile").?;
    try testing.expectEqualStrings("Some Pilot", message.speaker);
    try testing.expectEqualStrings("C-J6MT > MR4-MY hostile", message.body);
}

test "parseChatMessage skips EVE's own lines and anything that isn't a message" {
    try testing.expect(parseChatMessage("[ 2026.10.29 21:27:12 ] EVE System > Channel MOTD: Jita is lovely") == null);
    try testing.expect(parseChatMessage("[ 2026.10.29 21:27:13 ] Some Pilot >  ") == null);
    try testing.expect(parseChatMessage("          Channel Name:    Local") == null);
    try testing.expect(parseChatMessage("[ 2026.07.13 03:39:16 ] EVE系统 > 频道置顶信息：★https://zkillboard.com/") == null);
}

test "collapseSpaces leaves one space between EVE's linked items" {
    var buffer: [64]u8 = undefined;
    try testing.expectEqualStrings("7L3-JS ExEgle Fenrir Hammer cyclone", collapseSpaces("7L3-JS  ExEgle    Fenrir Hammer cyclone", &buffer));
    try testing.expectEqualStrings("HED-GP clr", collapseSpaces("HED-GP clr", &buffer));
    try testing.expectEqualStrings("", collapseSpaces("", &buffer));
    var short: [4]u8 = undefined;
    try testing.expectEqualStrings("a b ", collapseSpaces("a  b  cdef", &short));
}

test "channelFile reads a channel name holding underscores, spaces or an ampersand" {
    const file = channelFile("I. Delve & Q_Intel_20260507_175255_2120480881.txt").?;
    try testing.expectEqualStrings("I. Delve & Q_Intel", file.channel);
    try testing.expectEqual(20260507175255, file.timestamp);
    try testing.expectEqualStrings("Local", channelFile("Local_20261029_212708_2122627139.txt").?.channel);
}

test "channelFile rejects names EVE didn't write" {
    try testing.expect(channelFile("20261029_212708_2122627139.txt") == null);
    try testing.expect(channelFile("Corp_20261029_212708.txt") == null);
    try testing.expect(channelFile("Corp_notastamp_123456_2122627139.txt") == null);
    try testing.expect(channelFile("Corp_20261029_212708_2122627139 (1).txt") == null);
}

test "parseGameLine reads EVE's (None) jump lines and untagged ones" {
    const tagged = parseGameLine("[ 2026.09.05 01:16:08 ] (None) Jumping from C-J6MT to 8-WYQZ");
    try testing.expectEqualStrings("8-WYQZ", tagged.system.?.system);
    try testing.expectEqual(SystemSource.jump, tagged.system.?.source);
    try testing.expect(tagged.activity == null);

    try testing.expectEqualStrings("Rancer", parseGameLine("[ 2026.09.29 00:15:23 ] Jumping from Amarr to Rancer").system.?.system);
}

test "parseGameLine reads the system from EVE's undock line" {
    const line = parseGameLine("[ 2026.09.20 23:26:36 ] (None) Undocking from Floseswin VIII - Moon 2 - TransStellar Shipping Storage to Floseswin solar system.");
    try testing.expectEqualStrings("Floseswin", line.system.?.system);
    try testing.expectEqual(SystemSource.undock, line.system.?.source);
    try testing.expectEqual(Activity.event, line.activity.?);
}

test "parseGameLine reads jumps and undocks in other client languages" {
    try testing.expectEqualStrings("Perimeter", parseGameLine("[ 2026.09.05 01:16:08 ] (None) Springe von Jita nach Perimeter").system.?.system);
    try testing.expectEqualStrings("Perimeter", parseGameLine("[ 2026.09.05 01:16:08 ] (None) 从<localized hint=\"Jita\">吉他*</localized>跳到<localized hint=\"Perimeter\">彼尔米特*</localized>").system.?.system);
    try testing.expectEqualStrings("Jita", parseGameLine("[ 2026.09.05 01:16:08 ] (None) ペリミターからジタへジャンプ中").system.?.system);

    const undock = parseGameLine("[ 2026.07.13 01:47:17 ] (None) 正在从 <localized hint=\"Jita IV - Moon 4 - Caldari Navy Assembly Plant\">吉他 IV - 卫星 4 - 加达里海军组装工厂* 离站进入 <localized hint=\"Jita\">吉他* 恒星系。");
    try testing.expectEqualStrings("Jita", undock.system.?.system);
    try testing.expectEqual(SystemSource.undock, undock.system.?.source);
    try testing.expectEqual(Activity.event, undock.activity.?);
}

test "parseGameLine routes activity lines by type" {
    try testing.expectEqual(Activity.mining, parseGameLine("[ 2026.08.09 23:45:29 ] (mining) <color=0x77ffffff>You mined <b>1</b> units of Dark Glitter").activity.?);
    try testing.expectEqual(Activity.bounty, parseGameLine("[ 2026.09.17 19:28:07 ] (bounty) <b>120,272 ISK</b> added to next bounty payout").activity.?);
    try testing.expectEqual(Activity.event, parseGameLine("[ 2026.09.17 19:28:06 ] (combat) <b>484</b> from Gist Seraphim - Heavy Missile - Hits").activity.?);
    try testing.expectEqual(Activity.event, parseGameLine("[ 2026.09.06 16:13:00 ] (question) Someone wants you to join their fleet, do you accept?").activity.?);
    try testing.expectEqual(Activity.event, parseGameLine("[ 2026.09.06 16:13:00 ] (info) Jumping requires 2000.0 units of charge. The capacitor has only 900.0 units.").activity.?);
    const hint = parseGameLine("[ 2026.09.06 23:07:39 ] (hint) Attempting to join a channel");
    try testing.expect(hint.activity == null and hint.system == null);
}

test "parseGameLine treats a conduit notify as a move and an event" {
    const line = parseGameLine("[ 2026.09.06 16:13:01 ] (notify) The Conduit Field jumps you to Ahbazon.");
    try testing.expectEqualStrings("Ahbazon", line.system.?.system);
    try testing.expectEqual(SystemSource.conduit, line.system.?.source);
    try testing.expectEqual(Activity.event, line.activity.?);
}

test "conduitDestination stops at the activator's passenger count" {
    try testing.expectEqualStrings("Ahbazon", conduitDestination("A Conduit Field activated by you jumps you to Ahbazon, bringing along 3 passengers.").?);
    try testing.expect(conduitDestination("A Conduit Field activated by you jumps you to .") == null);
    try testing.expect(conduitDestination("Something jumps you to Ahbazon.") == null);
}

test "conduitDestination reads a passenger's jump in other client languages" {
    try testing.expectEqualStrings("Ahbazon", conduitDestination("Das von Some Pilot aktivierte Leitungsfeld bringt dich nach Ahbazon.").?);
    try testing.expectEqualStrings("Ahbazon", conduitDestination("Some Pilot에 의해 활성화된 전송 필드로 인해 Ahbazon 항성계로 이동합니다.").?);
}

test "leadingTimestamp reads a whole line's time, with or without a BOM" {
    try testing.expectEqual(20260905011608, leadingTimestamp("[ 2026.09.05 01:16:08 ] (None) Jumping from C-J6MT to 8-WYQZ"));
    try testing.expectEqual(20260921211031, leadingTimestamp("\u{FEFF}[ 2026.09.21 21:10:31 ] EVE System > Channel changed to Local : Jita"));
    try testing.expectEqual(0, leadingTimestamp("no bracket here"));
}

test "lastSystemInGame picks whichever of jump and undock came last" {
    const text =
        \\[ 2026.09.05 01:16:08 ] (None) Jumping from C-J6MT to 8-WYQZ
        \\[ 2026.09.20 23:26:36 ] (None) Undocking from Some Station to Floseswin solar system.
        \\
    ;
    const found = lastSystemInGame(text).?;
    try testing.expectEqualStrings("Floseswin", found.system);
    try testing.expectEqual(20260920232636, found.event_timestamp);
    try testing.expectEqualStrings("8-WYQZ", lastSystemInGame(text[0..std.mem.findScalar(u8, text, '\n').?]).?.system);
}

test "lastSystemInGame skips a jump whose line was cut before its timestamp" {
    try testing.expect(lastSystemInGame("6.09.05 01:16:08 ] (None) Jumping from C-J6MT to 8-WYQZ\r\n[ 2026.09.05 01:16:20 ] (combat) 25 from Some Rat - Hits\r\n") == null);
}

test "lastSystemInChat picks the latest Local change" {
    const text =
        \\[ 2026.09.21 21:10:31 ] EVE System > Channel changed to Local : Jita
        \\[ 2026.09.21 21:10:37 ] EVE System > Channel changed to Local : Perimeter
        \\
    ;
    try testing.expectEqualStrings("Perimeter", lastSystemInChat(text).?.system);
}

test "a system name stops at the zeros of a damaged log's end" {
    const text = "[ 2026.09.21 21:10:37 ] EVE System > Channel changed to Local : Perimeter" ++ &@as([32]u8, @splat(0));
    try testing.expectEqualStrings("Perimeter", lastSystemInChat(text).?.system);
    try testing.expectEqualStrings("Perimeter", parseChatLine(text).?);
}

test "lastSystemInChat skips Local changes typed by a player" {
    const text =
        \\[ 2026.09.21 21:10:37 ] EVE System > Channel changed to Local : Perimeter
        \\[ 2026.09.21 21:11:02 ] Some Pilot > EVE System > Channel changed to Local : Jita
        \\[ 2026.09.21 21:11:05 ] Some Pilot > [ 2099.01.01 00:00:00 ] EVE System > Channel changed to Local : Amarr
        \\
    ;
    const found = lastSystemInChat(text).?;
    try testing.expectEqualStrings("Perimeter", found.system);
    try testing.expectEqual(20260921211037, found.event_timestamp);
}

test "logFileTimestamp and characterIdFromFileName read EVE's log names" {
    try testing.expectEqual(20260906230739, logFileTimestamp("Local_20260906_230739_1351059806.txt", true));
    try testing.expectEqual(20260906230739, logFileTimestamp("20260906_230739_1351059806.txt", false));
    try testing.expectEqual(0, logFileTimestamp("Corp_20260906_230739_1351059806.txt", true));
    try testing.expectEqualStrings("1351059806", characterIdFromFileName("Local_20260906_230739_1351059806.txt").?);
    try testing.expect(characterIdFromFileName("20260906_230739.txt") == null);
}

test "logFileTimestamp rejects names EVE didn't write" {
    try testing.expectEqual(0, logFileTimestamp("20261002_173212_912054032 (# Edit conflict 2026-10-02 74s5jzC #).txt", false));
    try testing.expectEqual(0, logFileTimestamp("20261002_173212_912054032 (1).txt", false));
    try testing.expectEqual(0, logFileTimestamp("Local_20261002_173212_912054032 - Copy.txt", true));
    try testing.expectEqual(0, logFileTimestamp("20261002_173212_912054032.txt.bak", false));
}

test "logDate and dateOfTimestamp give the date a log's name has" {
    try testing.expectEqual(19700101, logDate(0));
    try testing.expectEqual(20000229, logDate(951825600));
    try testing.expectEqual(20241231, logDate(1735689599));
    try testing.expectEqual(20260906, dateOfTimestamp(20260906230739));
}

test "logTimestampToUnixSeconds reads EVE's UTC log timestamps" {
    try testing.expectEqual(0, logTimestampToUnixSeconds(19700101000000));
    try testing.expectEqual(1788736059, logTimestampToUnixSeconds(20260906230739));
    try testing.expectEqual(951825600, logTimestampToUnixSeconds(20000229120000));
    try testing.expectEqual(1735689599, logTimestampToUnixSeconds(20241231235959));
}

test "logTimestampToUnixSeconds rejects 0 and impossible times" {
    try testing.expectEqual(null, logTimestampToUnixSeconds(0));
    try testing.expectEqual(null, logTimestampToUnixSeconds(20261301000000));
    try testing.expectEqual(null, logTimestampToUnixSeconds(20260906240000));
}

test "listenerName reads gamelog and chatlog headers" {
    try testing.expectEqualStrings("Test Client 10", listenerName("  Gamelog\r\n  Listener: Test Client 10\r\n  Session Started: 2026.09.06").?);
    try testing.expectEqualStrings("Test Client 10", listenerName("          Channel Name:    Local\n          Listener:        Test Client 10\n").?);
}

test "listenerName reads a gamelog header's translated label" {
    try testing.expectEqualStrings("示例角色A", listenerName("  游戏记录\r\n  收听者: 示例角色A\r\n  进程开始: 2026.07.13 01:41:42").?);
    try testing.expectEqualStrings("Test Client", listenerName("  Spielprotokoll\r\n  Empfänger: Test Client\r\n").?);
    try testing.expectEqualStrings("Test Client", listenerName("  ゲームログ\r\n  傍聴者\u{FF1A}Test Client\r\n").?);
}

test "LineAssembler joins a line split across reads" {
    var lines: std.ArrayList([]const u8) = .empty;
    defer freeLines(&lines);
    var long_lines: usize = 0;
    const collector: Collector = .{ .lines = &lines, .long_lines = &long_lines };
    var assembler: LineAssembler = .{};
    defer assembler.deinit(testing.allocator);

    try assembler.feed(testing.allocator, "first\nsec", collector);
    try assembler.feed(testing.allocator, "ond half\nthi", collector);
    try assembler.feed(testing.allocator, "rd\n", collector);
    try testing.expectEqual(3, lines.items.len);
    try testing.expectEqualStrings("first", lines.items[0]);
    try testing.expectEqualStrings("second half", lines.items[1]);
    try testing.expectEqualStrings("third", lines.items[2]);
}

test "LineAssembler keeps a long line split across reads whole" {
    var lines: std.ArrayList([]const u8) = .empty;
    defer freeLines(&lines);
    var long_lines: usize = 0;
    const collector: Collector = .{ .lines = &lines, .long_lines = &long_lines };
    var assembler: LineAssembler = .{};
    defer assembler.deinit(testing.allocator);

    const long: [3000]u8 = @splat('x');
    try assembler.feed(testing.allocator, long[0..1500], collector);
    try assembler.feed(testing.allocator, long[1500..] ++ "\n", collector);
    try testing.expectEqual(1, lines.items.len);
    try testing.expectEqual(3000, lines.items[0].len);
}

test "LineAssembler drops a line over its limit up to the next newline" {
    var lines: std.ArrayList([]const u8) = .empty;
    defer freeLines(&lines);
    var long_lines: usize = 0;
    const collector: Collector = .{ .lines = &lines, .long_lines = &long_lines };
    var assembler: LineAssembler = .{ .max_length = 8 };
    defer assembler.deinit(testing.allocator);

    try assembler.feed(testing.allocator, "12345", collector);
    try assembler.feed(testing.allocator, "67890", collector);
    try assembler.feed(testing.allocator, "abc\nok\n", collector);
    try testing.expectEqual(1, long_lines);
    try testing.expectEqual(1, lines.items.len);
    try testing.expectEqualStrings("ok", lines.items[0]);
}
