//! Matching a line of EVE's log text against a sentence from its localization tables, in any client language; no I/O.
const std = @import("std");
const system_names = @import("../map/system_names.zig");

/// How the game marks a translated name with its English one: `<localized hint="Jita">吉他*</localized>`.
pub const HINT_OPEN = "<localized hint=\"";
const LOCALIZED_MARK = "*";
const FULL_WIDTH_STOP = "。";
/// The bytes of the separators a client may group an amount's digits with: comma, full stop, and the UTF-8 of no-break spaces.
const AMOUNT_SEPARATORS = ",. \xc2\xa0\xe2\x80\xaf";

/// A localized sentence split around the one placeholder wanted; the others match anything.
pub const Template = struct {
    /// The text before the first placeholder.
    start: []const u8,
    /// The text just before the wanted placeholder, or null when it's the first.
    before: ?[]const u8,
    /// The text just after the wanted placeholder, or null when it's the last.
    after: ?[]const u8,
    /// The text after the last placeholder.
    end: []const u8,

    /// The wanted placeholder's text, trimmed; borrows from `text`.
    pub fn capture(self: *const Template, text: []const u8) ?[]const u8 {
        if (text.len < self.start.len + self.end.len) return null;
        if (!std.mem.startsWith(u8, text, self.start) or !std.mem.endsWith(u8, text, self.end)) return null;
        const interior = text[self.start.len .. text.len - self.end.len];
        // The last match, since an earlier placeholder such as a station's name can hold the same words.
        const capture_start = if (self.before) |before| (std.mem.findLast(u8, interior, before) orelse return null) + before.len else 0;
        const capture_end = if (self.after) |after| std.mem.findPos(u8, interior, capture_start, after) orelse return null else interior.len;
        const captured = std.mem.trim(u8, interior[capture_start..capture_end], " \t");
        return if (captured.len == 0) null else captured;
    }
};

/// What a pattern's placeholder holds; `.other` matches anything and is dropped.
pub const Slot = enum { source, target, amount, other };

/// The text a pattern's placeholders matched, trimmed; each borrows from the matched text.
pub const Captures = struct {
    source: ?[]const u8 = null,
    target: ?[]const u8 = null,
    /// Only digits and thousands separators.
    amount: ?[]const u8 = null,
};

/// A localized sentence without its markup, split at its placeholders; it matches from the start of a line, which may go on after it.
pub const Pattern = struct {
    /// The fixed text around the placeholders, one more than `slots`.
    literals: []const []const u8,
    slots: []const Slot,

    pub const max_slots = 6;

    /// Tries each place a short separator occurs, so a name holding it can't end the match early.
    pub fn match(self: *const Pattern, text: []const u8) ?Captures {
        std.debug.assert(self.literals.len == self.slots.len + 1 and self.slots.len <= max_slots);
        const line = std.mem.trim(u8, text, " \t\r\n");
        if (!std.mem.startsWith(u8, line, self.literals[0])) return null;
        if (self.slots.len == 0) return .{};
        var spans: [max_slots]Span = undefined;
        if (!self.matchSlot(line, self.literals[0].len, 0, &spans)) return null;

        var captures: Captures = .{};
        var previous: ?Slot = null;
        for (self.slots, spans[0..self.slots.len]) |slot, span| {
            defer previous = slot;
            const field = switch (slot) {
                .source => &captures.source,
                .target => &captures.target,
                .amount => &captures.amount,
                .other => continue,
            };
            // Two placeholders side by side, like a quantity and an item, make one capture.
            if (previous == slot and field.* != null) {
                const start = @intFromPtr(field.*.?.ptr) - @intFromPtr(line.ptr);
                field.* = trimmedCapture(line[start..span.end]);
            } else if (field.* == null) {
                field.* = trimmedCapture(line[span.start..span.end]);
            }
        }
        return captures;
    }

    fn matchSlot(self: *const Pattern, line: []const u8, start: usize, slot_index: usize, spans: *[max_slots]Span) bool {
        const literal = self.literals[slot_index + 1];
        const is_last = slot_index + 1 == self.slots.len;
        if (is_last and literal.len == 0) {
            spans[slot_index] = .{ .start = start, .end = line.len };
            return fits(self.slots[slot_index], line[start..]);
        }
        var search = start;
        while (std.mem.findPos(u8, line, search, literal)) |end| : (search = end + 1) {
            spans[slot_index] = .{ .start = start, .end = end };
            if (!fits(self.slots[slot_index], line[start..end])) continue;
            if (is_last or self.matchSlot(line, end + literal.len, slot_index + 1, spans)) return true;
        }
        return false;
    }

    const Span = struct { start: usize, end: usize };
};

/// English, from a `<localized hint="Jita">吉他*</localized>` mark or a bare translated name; borrows from `name` or the static table.
pub fn resolveSystemName(name: []const u8) []const u8 {
    const untagged = withoutEdgeTags(name);
    if (std.mem.startsWith(u8, untagged, HINT_OPEN)) {
        const hinted = untagged[HINT_OPEN.len..];
        const quote_index = std.mem.findScalar(u8, hinted, '"') orelse return untagged;
        if (quote_index > 0) return hinted[0..quote_index];
    }
    var bare = untagged;
    if (std.mem.endsWith(u8, bare, LOCALIZED_MARK)) bare = std.mem.trimEnd(u8, bare[0 .. bare.len - LOCALIZED_MARK.len], " ");
    return system_names.englishName(bare) orelse bare;
}

/// The first of `templates` that matches `text`.
pub fn captureAny(templates: []const Template, text: []const u8) ?[]const u8 {
    for (templates) |*template| {
        if (template.capture(text)) |captured| return captured;
    }
    return null;
}

/// The first of `patterns` that matches `text`.
pub fn matchAny(patterns: []const Pattern, text: []const u8) ?Captures {
    for (patterns) |*pattern| {
        if (pattern.match(text)) |captures| return captures;
    }
    return null;
}

/// An amount must be a number; the other slots may be anything.
fn fits(slot: Slot, text: []const u8) bool {
    if (slot != .amount) return true;
    const trimmed = std.mem.trim(u8, text, " \t");
    if (trimmed.len == 0 or !std.ascii.isDigit(trimmed[0])) return false;
    for (trimmed) |byte| {
        if (!std.ascii.isDigit(byte) and std.mem.findScalar(u8, AMOUNT_SEPARATORS, byte) == null) return false;
    }
    return true;
}

/// Null when empty; drops a sentence's closing full stop.
fn trimmedCapture(text: []const u8) ?[]const u8 {
    var trimmed = std.mem.trim(u8, text, " \t");
    trimmed = std.mem.trimEnd(u8, trimmed, ".");
    if (std.mem.endsWith(u8, trimmed, FULL_WIDTH_STOP)) trimmed = trimmed[0 .. trimmed.len - FULL_WIDTH_STOP.len];
    trimmed = std.mem.trim(u8, trimmed, " \t");
    return if (trimmed.len == 0) null else trimmed;
}

/// Drops markup such as `<b>` or `</localized>` around a name, keeping a leading hint mark.
fn withoutEdgeTags(text: []const u8) []const u8 {
    var rest = std.mem.trim(u8, text, " ");
    while (std.mem.startsWith(u8, rest, "<") and !std.mem.startsWith(u8, rest, HINT_OPEN)) {
        const close_index = std.mem.findScalar(u8, rest, '>') orelse break;
        rest = std.mem.trimStart(u8, rest[close_index + 1 ..], " ");
    }
    while (std.mem.endsWith(u8, rest, ">")) {
        const open_index = std.mem.findScalarLast(u8, rest, '<') orelse break;
        if (open_index == 0) break;
        rest = std.mem.trimEnd(u8, rest[0..open_index], " ");
    }
    return rest;
}

const testing = std.testing;

const JUMP: Template = .{ .start = "Jumping from ", .before = " to ", .after = null, .end = "" };

test "a template captures its last placeholder after the last separator" {
    try testing.expectEqualStrings("8-WYQZ", JUMP.capture("Jumping from C-J6MT to 8-WYQZ").?);
    const undock: Template = .{ .start = "Undocking from ", .before = " to ", .after = null, .end = " solar system." };
    try testing.expectEqualStrings("Floseswin", undock.capture("Undocking from Moon 2 - Trade to Space to Floseswin solar system.").?);
}

test "a template captures a placeholder followed by more text" {
    const conduit: Template = .{ .start = "Activating a Conduit Field jumps you to ", .before = null, .after = ", bringing along ", .end = "." };
    try testing.expectEqualStrings("Ahbazon", conduit.capture("Activating a Conduit Field jumps you to Ahbazon, bringing along 3 passengers.").?);
}

test "a template refuses text with the wrong start, end or an empty capture" {
    try testing.expectEqual(null, JUMP.capture("Jumped from A to B"));
    try testing.expectEqual(null, JUMP.capture("Jumping from A to "));
    const japanese: Template = .{ .start = "", .before = "から", .after = null, .end = "へジャンプ中" };
    try testing.expectEqualStrings("Perimeter", japanese.capture("JitaからPerimeterへジャンプ中").?);
    try testing.expectEqual(null, japanese.capture("JitaからPerimeter"));
}

test "resolveSystemName prefers the English hint, then the translated-name table" {
    try testing.expectEqualStrings("Jita", resolveSystemName("<localized hint=\"Jita\">吉他*</localized>"));
    try testing.expectEqualStrings("Jita", resolveSystemName("<localized hint=\"Jita\">吉他*"));
    try testing.expectEqualStrings("Jita", resolveSystemName("吉他"));
    try testing.expectEqualStrings("Jita", resolveSystemName("吉他*"));
    try testing.expectEqualStrings("C-J6MT", resolveSystemName("C-J6MT"));
}

test "resolveSystemName drops other markup around a name" {
    try testing.expectEqualStrings("Jita", resolveSystemName("<b>吉他*</b>"));
    try testing.expectEqualStrings("Jita", resolveSystemName("<color=0xffffffff>吉他*"));
    try testing.expectEqualStrings("Jita", resolveSystemName("<color=0xffffffff><localized hint=\"Jita\">吉他*</localized></color>"));
}

test "a pattern captures each role and ignores other placeholders" {
    const jam: Pattern = .{ .literals = &.{ "Sie wurden gestört von ", " - ", "" }, .slots = &.{ .source, .target } };
    const captures = jam.match("Sie wurden gestört von Kitsune [U4D] Some Pilot - Magnetometric ECM II").?;
    try testing.expectEqualStrings("Kitsune [U4D] Some Pilot", captures.source.?);
    try testing.expectEqualStrings("Magnetometric ECM II", captures.target.?);
    const aborted: Pattern = .{ .literals = &.{ "Вы отменили самоликвидацию вашего корабля через ", "." }, .slots = &.{.other} };
    try testing.expectEqual(Captures{}, aborted.match("Вы отменили самоликвидацию вашего корабля через 1 минуту.").?);
}

test "a pattern joins side-by-side placeholders of one role but keeps the first of two apart" {
    const compression: Pattern = .{ .literals = &.{ "Erfolgreich ", " zu ", " ", " komprimiert." }, .slots = &.{ .source, .target, .target } };
    const compressed = compression.match("Erfolgreich Veldspar zu 10 Compressed Veldspar komprimiert.").?;
    try testing.expectEqualStrings("Veldspar", compressed.source.?);
    try testing.expectEqualStrings("10 Compressed Veldspar", compressed.target.?);
    const crystal: Pattern = .{ .literals = &.{ "", "所装配的", "被毁，", "自动关闭。" }, .slots = &.{ .source, .target, .source } };
    const broke = crystal.match("Modulated Strip Miner II所装配的Veldspar Mining Crystal II被毁，Modulated Strip Miner II自动关闭。").?;
    try testing.expectEqualStrings("Modulated Strip Miner II", broke.source.?);
    try testing.expectEqualStrings("Veldspar Mining Crystal II", broke.target.?);
}

test "a pattern tries later separators until its amount is a number" {
    const korean: Pattern = .{ .literals = &.{ "", " ", "유닛 채굴" }, .slots = &.{ .source, .amount } };
    const mined = korean.match("Dark Glitter 1,052유닛 채굴").?;
    try testing.expectEqualStrings("Dark Glitter", mined.source.?);
    try testing.expectEqualStrings("1,052", mined.amount.?);
    try testing.expectEqual(null, korean.match("Dark Glitter many유닛 채굴"));
}

test "a pattern needs its start, lets the line go on, and drops a closing full stop" {
    const follow: Pattern = .{ .literals = &.{ "Folge ", " in den Warp" }, .slots = &.{.source} };
    try testing.expectEqualStrings("Fleet Commander", follow.match("Folge Fleet Commander in den Warp.").?.source.?);
    try testing.expectEqual(null, follow.match("Ich folge Fleet Commander in den Warp"));
    const invite: Pattern = .{ .literals = &.{ "", "邀请你加入舰队，是否接受？" }, .slots = &.{.source} };
    try testing.expectEqualStrings("Some Pilot", invite.match("Some Pilot邀请你加入舰队，是否接受？注意：攻击己方舰队队员是未经统合部批准的行为。").?.source.?);
    const regroup: Pattern = .{ .literals = &.{ "Перегруппировка к ", "" }, .slots = &.{.source} };
    try testing.expectEqualStrings("Fleet Commander", regroup.match("Перегруппировка к Fleet Commander。").?.source.?);
    const disband: Pattern = .{ .literals = &.{"Ihre Flotte wurde aufgelöst"}, .slots = &.{} };
    try testing.expect(disband.match("Ihre Flotte wurde aufgelöst") != null);
    try testing.expectEqual(null, disband.match("Ihre Flotte"));
}
