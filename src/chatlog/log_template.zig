//! Matching a line of EVE's log text against a sentence from its localization tables, in any client language; no I/O.
const std = @import("std");
const system_names = @import("../map/system_names.zig");

const HINT_OPEN = "<localized hint=\"";
const LOCALIZED_MARK = "*";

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

/// English, from a `<localized hint="Jita">吉他*</localized>` mark or a bare translated name; borrows from `name` or the static table.
pub fn resolveSystemName(name: []const u8) []const u8 {
    const untagged = withoutEdgeTags(name);
    if (std.mem.startsWith(u8, untagged, HINT_OPEN)) {
        const hinted = untagged[HINT_OPEN.len..];
        const quote = std.mem.findScalar(u8, hinted, '"') orelse return untagged;
        if (quote > 0) return hinted[0..quote];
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

/// Drops markup such as `<b>` or `</localized>` around a name, keeping a leading hint mark.
fn withoutEdgeTags(text: []const u8) []const u8 {
    var rest = std.mem.trim(u8, text, " ");
    while (std.mem.startsWith(u8, rest, "<") and !std.mem.startsWith(u8, rest, HINT_OPEN)) {
        const close = std.mem.findScalar(u8, rest, '>') orelse break;
        rest = std.mem.trimStart(u8, rest[close + 1 ..], " ");
    }
    while (std.mem.endsWith(u8, rest, ">")) {
        const open = std.mem.findScalarLast(u8, rest, '<') orelse break;
        if (open == 0) break;
        rest = std.mem.trimEnd(u8, rest[0..open], " ");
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
