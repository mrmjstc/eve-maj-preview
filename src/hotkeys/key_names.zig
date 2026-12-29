//! What keys are called where the user reads or types them: short and in the app's language, unlike the names profiles and logs use.
const std = @import("std");
const vk = @import("../platform/virtual_keys.zig");
const lang = @import("../lang/lang.zig");
const wording = @import("../lang/wording.zig");
const utf8 = @import("../util/utf8.zig");

/// Longer than any key's name in any language.
const NAME_SIZE = 64;

/// The keys not shown by the name a profile takes; the others translate that name.
const SHOWN_NAMES = [_]vk.KeyName{
    .{ .vk_code = vk.VK_NUMPAD0, .name = "Num 0" },
    .{ .vk_code = vk.VK_NUMPAD0 + 1, .name = "Num 1" },
    .{ .vk_code = vk.VK_NUMPAD0 + 2, .name = "Num 2" },
    .{ .vk_code = vk.VK_NUMPAD0 + 3, .name = "Num 3" },
    .{ .vk_code = vk.VK_NUMPAD0 + 4, .name = "Num 4" },
    .{ .vk_code = vk.VK_NUMPAD0 + 5, .name = "Num 5" },
    .{ .vk_code = vk.VK_NUMPAD0 + 6, .name = "Num 6" },
    .{ .vk_code = vk.VK_NUMPAD0 + 7, .name = "Num 7" },
    .{ .vk_code = vk.VK_NUMPAD0 + 8, .name = "Num 8" },
    .{ .vk_code = vk.VK_NUMPAD0 + 9, .name = "Num 9" },
    .{ .vk_code = vk.VK_MULTIPLY, .name = "Num *" },
    .{ .vk_code = vk.VK_ADD, .name = "Num +" },
    .{ .vk_code = vk.VK_SUBTRACT, .name = "Num -" },
    .{ .vk_code = vk.VK_DECIMAL, .name = "Num ." },
    .{ .vk_code = vk.VK_DIVIDE, .name = "Num /" },
    .{ .vk_code = vk.VK_BACK, .name = "Bksp" },
    .{ .vk_code = vk.VK_CAPITAL, .name = "Caps" },
    .{ .vk_code = vk.VK_NONCONVERT, .name = "Non-Convert" },
    .{ .vk_code = vk.VK_NUMLOCK, .name = "NumLk" },
    .{ .vk_code = vk.VK_SCROLL, .name = "ScrLk" },
    .{ .vk_code = vk.VK_SNAPSHOT, .name = "PrtSc" },
    .{ .vk_code = vk.VK_PRIOR, .name = "PgUp" },
    .{ .vk_code = vk.VK_NEXT, .name = "PgDn" },
    .{ .vk_code = vk.VK_LEFT, .name = "\u{2190}" },
    .{ .vk_code = vk.VK_UP, .name = "\u{2191}" },
    .{ .vk_code = vk.VK_RIGHT, .name = "\u{2192}" },
    .{ .vk_code = vk.VK_DOWN, .name = "\u{2193}" },
    .{ .vk_code = vk.VK_INSERT, .name = "Ins" },
    // Not Delete, which the language files translate as a button.
    .{ .vk_code = vk.VK_DELETE, .name = "Del" },
    .{ .vk_code = vk.VK_VOLUME_MUTE, .name = "Mute" },
    .{ .vk_code = vk.VK_VOLUME_DOWN, .name = "Vol -" },
    .{ .vk_code = vk.VK_VOLUME_UP, .name = "Vol +" },
    .{ .vk_code = vk.VK_MEDIA_NEXT_TRACK, .name = "Next Track" },
    .{ .vk_code = vk.VK_MEDIA_PREV_TRACK, .name = "Prev Track" },
    .{ .vk_code = vk.VK_MEDIA_STOP, .name = "Media Stop" },
    .{ .vk_code = vk.VK_MEDIA_PLAY_PAUSE, .name = "Play/Pause" },
    .{ .vk_code = vk.VK_MBUTTON, .name = "Middle Mouse" },
    .{ .vk_code = vk.VK_XBUTTON1, .name = "Mouse 4" },
    .{ .vk_code = vk.VK_XBUTTON2, .name = "Mouse 5" },
    .{ .vk_code = vk.VK_WHEELUP, .name = "Wheel Up" },
    .{ .vk_code = vk.VK_WHEELDOWN, .name = "Wheel Down" },
    .{ .vk_code = vk.VK_ABNT_C1, .name = "ABNT C1" },
    .{ .vk_code = vk.VK_ABNT_C2, .name = "ABNT C2" },
};

/// The names in one language.
pub const KeyNames = struct {
    /// Borrows from the language's file; null for English.
    strings: ?*const wording.Strings,

    /// A key that varies by keyboard layout is named by the character it types, which `buffer` backs; null for a key without a name.
    pub fn key(self: KeyNames, vk_code: u32, buffer: *[vk.DISPLAY_CHARACTER_SIZE]u8) ?[]const u8 {
        if (vk.typedCharacterName(vk_code, buffer)) |character| return character;
        return self.translated(englishName(vk_code) orelse return null);
    }

    /// `english` is a vk.MODIFIER_NAMES name.
    pub fn modifier(self: KeyNames, english: []const u8) []const u8 {
        return self.translated(english);
    }

    /// e.g. "Ctrl+PgUp", which `parse` reads back; a key without a name is written "VK<hex>".
    pub fn write(self: KeyNames, writer: *std.Io.Writer, combo: u32) std.Io.Writer.Error!void {
        const modifiers = vk.extractModifiers(combo);
        for (vk.MODIFIER_NAMES) |held| {
            if (modifiers & held.flag != 0) try writer.print("{s}+", .{self.modifier(held.name)});
        }
        const vk_code = vk.extractVk(combo);
        var buffer: [vk.DISPLAY_CHARACTER_SIZE]u8 = undefined;
        if (self.key(vk_code, &buffer)) |name| {
            try writer.writeAll(name);
        } else {
            try writer.print("VK{X}", .{vk_code});
        }
    }

    /// Reads names in this language, in English and as profiles take them, in any case; null when unbindable.
    pub fn parse(self: KeyNames, key_text: []const u8) ?u32 {
        return vk.parseCombo(key_text, self);
    }

    /// For vk.parseCombo.
    pub fn parseKey(self: KeyNames, name: []const u8) ?u32 {
        for (vk.KEY_NAMES) |named| {
            // Punctuation is read by the layout below, which may type it with another key.
            if (named.name.len == 1 and vk.isLayoutKey(named.vk_code)) continue;
            if (self.isCalled(vk.nameOf(named.vk_code, &SHOWN_NAMES) orelse named.name, name)) return named.vk_code;
        }
        return vk.keyTyping(name) orelse vk.parseBaseKey(name);
    }

    /// For vk.parseCombo.
    pub fn parseModifier(self: KeyNames, name: []const u8) ?u32 {
        for (vk.MODIFIER_NAMES) |named| {
            if (self.isCalled(named.name, name)) return named.flag;
        }
        return vk.parseBaseModifier(name);
    }

    /// Leaves letters alone, since the language files translate "W" as a width.
    fn translated(self: KeyNames, english: []const u8) []const u8 {
        return if (english.len == 1) english else wording.translate(self.strings, english);
    }

    fn isCalled(self: KeyNames, english: []const u8, name: []const u8) bool {
        return isSameName(self.translated(english), name) or isSameName(english, name);
    }
};

/// Main thread only.
pub fn current() KeyNames {
    return .{ .strings = lang.strings() };
}

fn englishName(vk_code: u32) ?[]const u8 {
    return vk.nameOf(vk_code, &SHOWN_NAMES) orelse vk.keyName(vk_code);
}

fn isSameName(first: []const u8, second: []const u8) bool {
    if (first.len != second.len or first.len > NAME_SIZE) return false;
    var first_buffer: [NAME_SIZE]u8 = undefined;
    var second_buffer: [NAME_SIZE]u8 = undefined;
    return std.mem.eql(u8, utf8.foldCase(first, &first_buffer), utf8.foldCase(second, &second_buffer));
}

const testing = std.testing;
const types = @import("../config/types.zig");
const Language = types.Language;

/// Holds every modifier with the longest key name.
const COMBO_SIZE = 4 * NAME_SIZE;

const ParsedNames = struct {
    strings: std.json.Parsed(wording.Strings),

    fn init(language: Language) !ParsedNames {
        return .{ .strings = try std.json.parseFromSlice(wording.Strings, testing.allocator, wording.fileText(language), .{}) };
    }

    fn deinit(self: *ParsedNames) void {
        self.strings.deinit();
    }

    fn names(self: *const ParsedNames) KeyNames {
        return .{ .strings = &self.strings.value };
    }
};

fn written(names: KeyNames, combo: u32, buffer: []u8) ![]const u8 {
    var writer: std.Io.Writer = .fixed(buffer);
    try names.write(&writer, combo);
    return writer.buffered();
}

/// Every modifier but the one `vk_code` is itself.
fn otherModifiers(vk_code: u32) u32 {
    const all = vk.MOD_CONTROL | vk.MOD_ALT | vk.MOD_SHIFT | vk.MOD_WIN;
    return switch (vk_code) {
        vk.VK_CONTROL => all & ~vk.MOD_CONTROL,
        vk.VK_MENU => all & ~vk.MOD_ALT,
        vk.VK_SHIFT => all & ~vk.MOD_SHIFT,
        vk.VK_LWIN => all & ~vk.MOD_WIN,
        else => all,
    };
}

fn letterCount(text: []const u8) usize {
    var count: usize = 0;
    for (text) |byte| count += @intFromBool(std.ascii.isAlphabetic(byte));
    return count;
}

test "every key reads back from its name in every language, in English and in a profile, in any case" {
    const english: KeyNames = .{ .strings = null };
    for (std.enums.values(Language)) |language| {
        var parsed: ParsedNames = try .init(language);
        defer parsed.deinit();
        const names = parsed.names();
        for (vk.KEY_NAMES) |key| {
            // Named by what the keyboard layout types.
            if (vk.isLayoutKey(key.vk_code)) continue;
            for ([_]u32{ 0, vk.MOD_CONTROL, otherModifiers(key.vk_code) }) |modifiers| {
                if (key.vk_code == vk.VK_CONTROL and modifiers == vk.MOD_CONTROL) continue;
                const combo = vk.combineKey(key.vk_code, modifiers);
                var buffer: [COMBO_SIZE]u8 = undefined;
                var case_buffer: [COMBO_SIZE]u8 = undefined;
                const shown = try written(names, combo, &buffer);
                try testing.expectEqual(combo, names.parse(shown));
                try testing.expectEqual(combo, names.parse(utf8.upperCase(shown, &case_buffer)));
                try testing.expectEqual(combo, names.parse(utf8.foldCase(shown, &case_buffer)));
                try testing.expectEqual(combo, names.parse(try written(english, combo, &buffer)));
                var writer: std.Io.Writer = .fixed(&buffer);
                try vk.writeVirtualKey(&writer, combo);
                try testing.expectEqual(combo, names.parse(writer.buffered()));
            }
        }
    }
}

test "no two keys share a name in any language, nor holds the comma that separates a hotkey's keys" {
    for (std.enums.values(Language)) |language| {
        var parsed: ParsedNames = try .init(language);
        defer parsed.deinit();
        const names = parsed.names();
        for (vk.KEY_NAMES, 0..) |key, index| {
            const name = names.translated(englishName(key.vk_code).?);
            try testing.expect(std.mem.find(u8, name, ", ") == null);
            for (vk.KEY_NAMES[0..index]) |earlier| {
                if (isSameName(name, names.translated(englishName(earlier.vk_code).?))) {
                    try testing.expectEqualStrings(earlier.name, key.name);
                }
            }
        }
    }
}

test "every name that's a word is in the language files" {
    var parsed: ParsedNames = try .init(.en);
    defer parsed.deinit();
    for (vk.KEY_NAMES) |key| {
        const name = englishName(key.vk_code).?;
        // Letters, digits, F keys and symbols read the same everywhere.
        if (letterCount(name) < 2) continue;
        // Compared as strings so a failure names the key.
        try testing.expectEqualStrings(name, parsed.strings.value.map.get(name) orelse "");
    }
}

test "names follow the language's keyboards" {
    var german: ParsedNames = try .init(.de);
    defer german.deinit();
    var french: ParsedNames = try .init(.fr);
    defer french.deinit();
    var buffer: [COMBO_SIZE]u8 = undefined;
    try testing.expectEqualStrings("Strg+Umsch+Bild auf", try written(german.names(), vk.combineKey(vk.VK_PRIOR, vk.MOD_CONTROL | vk.MOD_SHIFT), &buffer));
    try testing.expectEqualStrings("Maj+Suppr", try written(french.names(), vk.combineKey(vk.VK_DELETE, vk.MOD_SHIFT), &buffer));
    try testing.expectEqualStrings("Alt+F5", try written(french.names(), vk.combineKey(vk.VK_F1 + 4, vk.MOD_ALT), &buffer));
}

test "a key without a name is written as hex" {
    var buffer: [COMBO_SIZE]u8 = undefined;
    try testing.expectEqualStrings("Ctrl+VKE8", try written(.{ .strings = null }, vk.combineKey(vk.VK_FOCUS_GRANT, vk.MOD_CONTROL), &buffer));
}
