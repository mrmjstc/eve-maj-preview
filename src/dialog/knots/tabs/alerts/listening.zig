//! What a chat rule listens for, in words: a short line for its row in the list and a sentence over its settings; no I/O.
const std = @import("std");
const config = @import("../../../../config.zig");
const lang = @import("../../../../lang/lang.zig");

/// A sentence names this many of a list's words, then counts the rest.
const MAX_NAMED = 3;

/// In `arena`, or borrowed from the language file.
pub fn line(arena: std.mem.Allocator, rule: config.ChatAlert) ![]const u8 {
    if ((try terms(arena, rule.channels)).len == 0) return lang.text("No channels yet");
    switch (rule.kind) {
        .intel => return switch (rule.max_jumps) {
            0 => lang.text("Intel in the same system"),
            1 => lang.text("Intel within 1 jump"),
            else => lang.format(arena, "Intel within {n} jumps", .{ .n = rule.max_jumps }),
        },
        .keyword => {
            const keywords = try terms(arena, rule.keywords);
            if (keywords.len == 0) return lang.text("No keywords yet");
            return lang.format(arena, "Keyword: {words}", .{ .words = try std.mem.join(arena, ", ", keywords) });
        },
    }
}

/// Says what's missing instead for a rule that can't alert yet; in `arena`, or borrowed from the language file.
pub fn sentence(arena: std.mem.Allocator, rule: config.ChatAlert) ![]const u8 {
    const channels = try terms(arena, rule.channels);
    if (channels.len == 0) return lang.text("Add a channel for this alert to listen to.");
    const keywords = try terms(arena, rule.keywords);
    if (rule.kind == .keyword and keywords.len == 0) return lang.text("Add a keyword for this alert to listen for.");

    const where = try either(arena, channels);
    const alert = switch (rule.kind) {
        .intel => switch (rule.max_jumps) {
            0 => try lang.format(arena, "Alerts you when a message in {channels} names a client's own system", .{ .channels = where }),
            1 => try lang.format(arena, "Alerts you when a message in {channels} names a system within 1 jump of a client", .{ .channels = where }),
            else => try lang.format(arena, "Alerts you when a message in {channels} names a system within {n} jumps of a client", .{ .channels = where, .n = rule.max_jumps }),
        },
        .keyword => try lang.format(arena, "Alerts you when a message in {channels} says {words}", .{ .channels = where, .words = try either(arena, keywords) }),
    };
    const exclude = try terms(arena, rule.exclude);
    if (exclude.len == 0) return arena.print("{s}.", .{alert});
    return lang.format(arena, "{alert}, unless it says {words}.", .{ .alert = alert, .words = try either(arena, exclude) });
}

/// A comma-separated list's words, without the empty ones; each borrows from `list`.
fn terms(arena: std.mem.Allocator, list: []const u8) ![]const []const u8 {
    var found: std.ArrayList([]const u8) = .empty;
    var parts = std.mem.tokenizeScalar(u8, list, ',');
    while (parts.next()) |part| {
        const trimmed = std.mem.trim(u8, part, " \t");
        if (trimmed.len > 0) try found.append(arena, trimmed);
    }
    return found.items;
}

/// "a, b or c"; `words` holds at least one.
fn either(arena: std.mem.Allocator, words: []const []const u8) ![]const u8 {
    if (words.len == 1) return words[0];
    const is_cut = words.len > MAX_NAMED + 1;
    const named = if (is_cut) words[0..MAX_NAMED] else words[0 .. words.len - 1];
    const last = if (is_cut) try lang.format(arena, "{n} more", .{ .n = words.len - MAX_NAMED }) else words[words.len - 1];
    return arena.print("{s} {s} {s}", .{ try std.mem.join(arena, ", ", named), lang.text("or"), last });
}

const testing = std.testing;

fn expectSentence(expected: []const u8, rule: config.ChatAlert) !void {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    try testing.expectEqualStrings(expected, try sentence(arena.allocator(), rule));
}

fn expectLine(expected: []const u8, rule: config.ChatAlert) !void {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    try testing.expectEqualStrings(expected, try line(arena.allocator(), rule));
}

test "an intel rule's sentence gives its channels, range and exceptions" {
    try expectSentence("Alerts you when a message in *.imperium names a system within 10 jumps of a client, unless it says clr.", .{ .channels = "*.imperium", .max_jumps = 10, .exclude = "clr" });
    try expectSentence("Alerts you when a message in A or B names a system within 1 jump of a client.", .{ .channels = "A, B", .max_jumps = 1 });
    try expectSentence("Alerts you when a message in A names a client's own system.", .{ .channels = "A", .max_jumps = 0 });
}

test "a keyword rule's sentence lists its words without the empty ones" {
    try expectSentence("Alerts you when a message in Fleet says bubble, camp or drag bubble.", .{ .kind = .keyword, .channels = "Fleet", .keywords = "bubble,, camp , drag bubble," });
}

test "a sentence counts the words past the third instead of naming them" {
    try expectSentence("Alerts you when a message in Fleet says a, b, c or d.", .{ .kind = .keyword, .channels = "Fleet", .keywords = "a, b, c, d" });
    try expectSentence("Alerts you when a message in Fleet says a, b, c or 2 more.", .{ .kind = .keyword, .channels = "Fleet", .keywords = "a, b, c, d, e" });
}

test "a rule that can't alert yet says what it's missing" {
    try expectSentence("Add a channel for this alert to listen to.", .{ .channels = " , " });
    try expectSentence("Add a keyword for this alert to listen for.", .{ .kind = .keyword, .channels = "Fleet" });
    try expectLine("No channels yet", .{});
    try expectLine("No keywords yet", .{ .kind = .keyword, .channels = "Fleet" });
}

test "a rule's line names its type and range, or its keywords" {
    try expectLine("Intel within 5 jumps", .{ .channels = "A" });
    try expectLine("Intel in the same system", .{ .channels = "A", .max_jumps = 0 });
    try expectLine("Keyword: bubble, camp", .{ .kind = .keyword, .channels = "Fleet", .keywords = "bubble,camp" });
}
