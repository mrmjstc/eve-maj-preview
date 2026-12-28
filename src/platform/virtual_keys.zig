//! Virtual-key codes, and the combos of a key and modifiers that hotkeys are stored as, with their names and parsing.
const std = @import("std");
const keyboard_layout = @import("keyboard_layout.zig");
const log = @import("../log.zig");

const slog = log.Scoped("virtual_keys");

pub const VK_F1: u32 = 0x70;
pub const VK_TAB: u32 = 0x09;
pub const VK_PAUSE: u32 = 0x13;
pub const VK_CAPITAL: u32 = 0x14;
pub const VK_KANA: u32 = 0x15;
pub const VK_KANJI: u32 = 0x19;
pub const VK_CONVERT: u32 = 0x1C;
pub const VK_NONCONVERT: u32 = 0x1D;
pub const VK_SHIFT: u32 = 0x10;
pub const VK_CONTROL: u32 = 0x11;
/// Reserved/unassigned in the Windows VK table, so no physical key generates it.
pub const VK_FOCUS_GRANT: u32 = 0xE8;
pub const VK_MENU: u32 = 0x12;
pub const VK_LWIN: u32 = 0x5B;
pub const VK_RWIN: u32 = 0x5C;
pub const VK_CLEAR: u32 = 0x0C;
pub const VK_SPACE: u32 = 0x20;
pub const VK_PRIOR: u32 = 0x21;
pub const VK_NEXT: u32 = 0x22;
pub const VK_END: u32 = 0x23;
pub const VK_HOME: u32 = 0x24;
pub const VK_LEFT: u32 = 0x25;
pub const VK_UP: u32 = 0x26;
pub const VK_RIGHT: u32 = 0x27;
pub const VK_DOWN: u32 = 0x28;
pub const VK_INSERT: u32 = 0x2D;
pub const VK_DELETE: u32 = 0x2E;
pub const VK_NUMLOCK: u32 = 0x90;
pub const VK_SCROLL: u32 = 0x91;
pub const VK_OEM_1: u32 = 0xBA;
pub const VK_OEM_PLUS: u32 = 0xBB;
pub const VK_OEM_COMMA: u32 = 0xBC;
pub const VK_OEM_MINUS: u32 = 0xBD;
pub const VK_OEM_PERIOD: u32 = 0xBE;
pub const VK_OEM_2: u32 = 0xBF;
pub const VK_OEM_3: u32 = 0xC0;
pub const VK_ABNT_C1: u32 = 0xC1;
pub const VK_ABNT_C2: u32 = 0xC2;
pub const VK_OEM_4: u32 = 0xDB;
pub const VK_OEM_5: u32 = 0xDC;
pub const VK_OEM_6: u32 = 0xDD;
pub const VK_OEM_7: u32 = 0xDE;
pub const VK_OEM_8: u32 = 0xDF;
/// The extra key beside left Shift on ISO keyboards, `<` on most of them.
pub const VK_OEM_102: u32 = 0xE2;
pub const VK_ESCAPE: u32 = 0x1B;
// WH_KEYBOARD_LL reports these side-specific codes for Shift, Ctrl and Alt, never the generic ones.
pub const VK_LSHIFT: u32 = 0xA0;
pub const VK_RSHIFT: u32 = 0xA1;
pub const VK_LCONTROL: u32 = 0xA2;
pub const VK_RCONTROL: u32 = 0xA3;
pub const VK_LMENU: u32 = 0xA4;
pub const VK_RMENU: u32 = 0xA5;
pub const VK_LBUTTON: u32 = 0x01;
pub const VK_RBUTTON: u32 = 0x02;
pub const VK_MBUTTON: u32 = 0x04;
pub const VK_XBUTTON1: u32 = 0x05;
pub const VK_XBUTTON2: u32 = 0x06;
// Reserved in the Windows VK table, so the wheel can be bound like a key.
pub const VK_WHEELUP: u32 = 0x0A;
pub const VK_WHEELDOWN: u32 = 0x0B;
pub const VK_NUMPAD0: u32 = 0x60;
pub const VK_MULTIPLY: u32 = 0x6A;
pub const VK_ADD: u32 = 0x6B;
pub const VK_SUBTRACT: u32 = 0x6D;
pub const VK_DECIMAL: u32 = 0x6E;
pub const VK_DIVIDE: u32 = 0x6F;
pub const VK_BACK: u32 = 0x08;
pub const VK_RETURN: u32 = 0x0D;
pub const VK_SNAPSHOT: u32 = 0x2C;
pub const VK_APPS: u32 = 0x5D;
pub const VK_VOLUME_MUTE: u32 = 0xAD;
pub const VK_VOLUME_DOWN: u32 = 0xAE;
pub const VK_VOLUME_UP: u32 = 0xAF;
pub const VK_MEDIA_NEXT_TRACK: u32 = 0xB0;
pub const VK_MEDIA_PREV_TRACK: u32 = 0xB1;
pub const VK_MEDIA_STOP: u32 = 0xB2;
pub const VK_MEDIA_PLAY_PAUSE: u32 = 0xB3;
pub const MOD_ALT: u32 = 0x0001;
pub const MOD_CONTROL: u32 = 0x0002;
pub const MOD_SHIFT: u32 = 0x0004;
pub const MOD_WIN: u32 = 0x0008;
const MODIFIER_BIT_OFFSET: u5 = 8;

/// Fits one character from displayKeyName.
pub const DISPLAY_CHARACTER_SIZE = 2;

const VK_MASK: u32 = 0xFF;
const MOD_MASK: u32 = 0x0F;
/// End of the Cyrillic blocks; the dialog's font has gaps before it.
const LAST_DRAWABLE_CHARACTER: u32 = 0x052F;
/// The font's gaps that a key on some Windows layout types: Hawaiian, Gothic and Azeri Cyrillic.
const UNDRAWABLE_CHARACTERS = [_]u32{ 0x02BB, 0x0305, 0x049D, 0x04B9 };
/// What the accent key types on Greek layouts; the font lacks it too, so it's shown as ACUTE_ACCENT.
const GREEK_TONOS: u32 = 0x0384;
/// No layout that types the tonos types this, so a typed one there means the accent key.
const ACUTE_ACCENT: u32 = 0xB4;
const NO_BREAK_SPACE: u32 = 0xA0;
const SOFT_HYPHEN: u32 = 0xAD;

/// The prefix each modifier flag is written with, in the order they're written.
pub const MODIFIER_NAMES = [_]struct { flag: u32, name: []const u8 }{
    .{ .flag = MOD_CONTROL, .name = "Ctrl" },
    .{ .flag = MOD_ALT, .name = "Alt" },
    .{ .flag = MOD_SHIFT, .name = "Shift" },
    .{ .flag = MOD_WIN, .name = "Win" },
};

const KeyName = struct { vk_code: u32, name: []const u8 };

/// Every key a binding can use, named as on a US layout unless only other layouts have it; the config dialog's recorder offers exactly these.
const KEY_NAMES: []const KeyName = blk: {
    @setEvalBranchQuota(10_000);
    var list: []const KeyName = &.{};
    for (1..25) |n| list = list ++ &[_]KeyName{.{ .vk_code = VK_F1 + @as(u32, @intCast(n)) - 1, .name = std.fmt.comptimePrint("F{d}", .{n}) }};
    for ('A'..'Z' + 1) |c| list = list ++ &[_]KeyName{.{ .vk_code = @intCast(c), .name = &[_]u8{@intCast(c)} }};
    for ('0'..'9' + 1) |c| list = list ++ &[_]KeyName{.{ .vk_code = @intCast(c), .name = &[_]u8{@intCast(c)} }};
    for (0..10) |n| list = list ++ &[_]KeyName{.{ .vk_code = VK_NUMPAD0 + @as(u32, @intCast(n)), .name = std.fmt.comptimePrint("Numpad{d}", .{n}) }};
    list = list ++ &[_]KeyName{
        // A bare modifier as the trigger key itself, e.g. plain "Shift", or "Ctrl+Shift" with Shift as the trigger.
        .{ .vk_code = VK_CONTROL, .name = "Ctrl" },
        .{ .vk_code = VK_MENU, .name = "Alt" },
        .{ .vk_code = VK_SHIFT, .name = "Shift" },
        .{ .vk_code = VK_LWIN, .name = "Win" },
        .{ .vk_code = VK_TAB, .name = "Tab" },
        .{ .vk_code = VK_RETURN, .name = "Enter" },
        .{ .vk_code = VK_BACK, .name = "Backspace" },
        .{ .vk_code = VK_PAUSE, .name = "Pause" },
        .{ .vk_code = VK_CAPITAL, .name = "CapsLock" },
        .{ .vk_code = VK_KANA, .name = "Kana" },
        .{ .vk_code = VK_KANJI, .name = "Kanji" },
        .{ .vk_code = VK_CONVERT, .name = "Convert" },
        .{ .vk_code = VK_NONCONVERT, .name = "NonConvert" },
        .{ .vk_code = VK_NUMLOCK, .name = "NumLock" },
        .{ .vk_code = VK_SCROLL, .name = "ScrollLock" },
        .{ .vk_code = VK_SNAPSHOT, .name = "PrintScreen" },
        .{ .vk_code = VK_APPS, .name = "Menu" },
        .{ .vk_code = VK_SPACE, .name = "Space" },
        .{ .vk_code = VK_PRIOR, .name = "PageUp" },
        .{ .vk_code = VK_NEXT, .name = "PageDown" },
        .{ .vk_code = VK_END, .name = "End" },
        .{ .vk_code = VK_HOME, .name = "Home" },
        .{ .vk_code = VK_LEFT, .name = "Left" },
        .{ .vk_code = VK_UP, .name = "Up" },
        .{ .vk_code = VK_RIGHT, .name = "Right" },
        .{ .vk_code = VK_DOWN, .name = "Down" },
        .{ .vk_code = VK_INSERT, .name = "Insert" },
        .{ .vk_code = VK_DELETE, .name = "Delete" },
        .{ .vk_code = VK_MULTIPLY, .name = "NumpadMultiply" },
        .{ .vk_code = VK_ADD, .name = "NumpadAdd" },
        .{ .vk_code = VK_SUBTRACT, .name = "NumpadSubtract" },
        .{ .vk_code = VK_DECIMAL, .name = "NumpadDecimal" },
        .{ .vk_code = VK_DIVIDE, .name = "NumpadDivide" },
        .{ .vk_code = VK_VOLUME_MUTE, .name = "VolumeMute" },
        .{ .vk_code = VK_VOLUME_DOWN, .name = "VolumeDown" },
        .{ .vk_code = VK_VOLUME_UP, .name = "VolumeUp" },
        .{ .vk_code = VK_MEDIA_NEXT_TRACK, .name = "MediaNext" },
        .{ .vk_code = VK_MEDIA_PREV_TRACK, .name = "MediaPrevious" },
        .{ .vk_code = VK_MEDIA_STOP, .name = "MediaStop" },
        .{ .vk_code = VK_MEDIA_PLAY_PAUSE, .name = "MediaPlayPause" },
        .{ .vk_code = VK_MBUTTON, .name = "MButton" },
        .{ .vk_code = VK_XBUTTON1, .name = "XButton1" },
        .{ .vk_code = VK_XBUTTON2, .name = "XButton2" },
        .{ .vk_code = VK_WHEELUP, .name = "WheelUp" },
        .{ .vk_code = VK_WHEELDOWN, .name = "WheelDown" },
        .{ .vk_code = VK_OEM_1, .name = ";" },
        .{ .vk_code = VK_OEM_PLUS, .name = "=" },
        .{ .vk_code = VK_OEM_COMMA, .name = "," },
        .{ .vk_code = VK_OEM_MINUS, .name = "-" },
        .{ .vk_code = VK_OEM_PERIOD, .name = "." },
        .{ .vk_code = VK_OEM_2, .name = "/" },
        .{ .vk_code = VK_OEM_3, .name = "`" },
        .{ .vk_code = VK_OEM_4, .name = "[" },
        .{ .vk_code = VK_OEM_5, .name = "\\" },
        .{ .vk_code = VK_OEM_6, .name = "]" },
        .{ .vk_code = VK_OEM_7, .name = "'" },
        .{ .vk_code = VK_OEM_8, .name = "!" },
        .{ .vk_code = VK_OEM_102, .name = "<" },
        .{ .vk_code = VK_ABNT_C1, .name = "AbntC1" },
        .{ .vk_code = VK_ABNT_C2, .name = "AbntC2" },
    };
    break :blk list;
};

/// What the mouse's buttons and wheel are shown as; a profile still names them as KEY_NAMES does.
const MOUSE_DISPLAY_NAMES = [_]KeyName{
    .{ .vk_code = VK_MBUTTON, .name = "Middle Mouse" },
    .{ .vk_code = VK_XBUTTON1, .name = "Mouse 4" },
    .{ .vk_code = VK_XBUTTON2, .name = "Mouse 5" },
    .{ .vk_code = VK_WHEELUP, .name = "Wheel Up" },
    .{ .vk_code = VK_WHEELDOWN, .name = "Wheel Down" },
};

pub fn extractVk(combo: u32) u32 {
    return combo & VK_MASK;
}

pub fn extractModifiers(combo: u32) u32 {
    return (combo >> MODIFIER_BIT_OFFSET) & MOD_MASK;
}

/// The base key in the low byte and MOD_* flags in bits 8-11; the form every hotkey is stored in.
pub fn combineKey(vk_code: u32, modifiers: u32) u32 {
    return (vk_code & VK_MASK) | ((modifiers & MOD_MASK) << MODIFIER_BIT_OFFSET);
}

/// On Windows, bound through mouse_hook.zig rather than keyboard_hook.zig.
pub fn isMouseHookVk(vk_code: u32) bool {
    return vk_code == VK_MBUTTON or vk_code == VK_XBUTTON1 or vk_code == VK_XBUTTON2 or vk_code == VK_WHEELUP or vk_code == VK_WHEELDOWN;
}

/// The numpad key behind a non-extended navigation key, which Windows sends for Shift+Numpad while NumLock is on.
pub fn numpadForNavigation(vk_code: u32) ?u32 {
    return switch (vk_code) {
        VK_INSERT => VK_NUMPAD0,
        VK_END => VK_NUMPAD0 + 1,
        VK_DOWN => VK_NUMPAD0 + 2,
        VK_NEXT => VK_NUMPAD0 + 3,
        VK_LEFT => VK_NUMPAD0 + 4,
        VK_CLEAR => VK_NUMPAD0 + 5,
        VK_RIGHT => VK_NUMPAD0 + 6,
        VK_HOME => VK_NUMPAD0 + 7,
        VK_UP => VK_NUMPAD0 + 8,
        VK_PRIOR => VK_NUMPAD0 + 9,
        VK_DELETE => VK_DECIMAL,
        else => null,
    };
}

pub fn keyName(vk_code: u32) ?[]const u8 {
    return nameOf(vk_code, KEY_NAMES);
}

/// The name to show for a key: what it types on this thread's keyboard layout if that varies by layout, else its own. `buffer` backs the character.
pub fn displayKeyName(vk_code: u32, buffer: *[DISPLAY_CHARACTER_SIZE]u8) ?[]const u8 {
    if (isLayoutKey(vk_code)) {
        if (keyboard_layout.typedCharacter(vk_code)) |character| {
            if (characterLabel(character, buffer)) |label| return label;
        }
    }
    return nameOf(vk_code, &MOUSE_DISPLAY_NAMES) orelse keyName(vk_code);
}

/// e.g. "Ctrl+F9"; a key without a name is written "VK<hex>".
pub fn writeVirtualKey(writer: anytype, combo: u32) !void {
    try writeCombo(writer, combo, keyName(extractVk(combo)));
}

/// writeVirtualKey for showing to the user, naming the key as displayKeyName does; read back with parseTypedKey.
pub fn writeDisplayKey(writer: anytype, combo: u32) !void {
    var buffer: [DISPLAY_CHARACTER_SIZE]u8 = undefined;
    try writeCombo(writer, combo, displayKeyName(extractVk(combo), &buffer));
}

/// A combo (see combineKey) from "F9", "Ctrl+Alt+F9" or old "0x0278"; null when unbindable, logged here only for a repeated modifier.
pub fn parseVirtualKey(key_text: []const u8) ?u32 {
    return parseCombo(key_text, parseBaseKey);
}

/// parseVirtualKey for text as writeDisplayKey shows it: a lone character is the key that types it on this thread's layout.
pub fn parseTypedKey(key_text: []const u8) ?u32 {
    return parseCombo(key_text, parseTypedBaseKey);
}

/// A KEY_NAMES name, writeVirtualKey's "VK<hex>", or an alias hand-edited profiles use: a shifted OEM character, "Control", "LWin", "RWin".
pub fn parseBaseKey(key_text: []const u8) ?u32 {
    if (keyNamed(key_text, KEY_NAMES)) |vk_code| return vk_code;

    if (key_text.len > 2 and std.ascii.startsWithIgnoreCase(key_text, "VK")) {
        const vk_code = std.fmt.parseInt(u8, key_text[2..], 16) catch return null;
        return if (vk_code >= 0x01 and vk_code <= 0xFE) vk_code else null;
    }

    if (key_text.len == 1) {
        const shifted_vk: ?u32 = switch (key_text[0]) {
            ':' => VK_OEM_1,
            '+' => VK_OEM_PLUS,
            '_' => VK_OEM_MINUS,
            '>' => VK_OEM_PERIOD,
            '?' => VK_OEM_2,
            '~' => VK_OEM_3,
            '{' => VK_OEM_4,
            '|' => VK_OEM_5,
            '}' => VK_OEM_6,
            '"' => VK_OEM_7,
            else => null,
        };
        if (shifted_vk) |vk_code| return vk_code;
    }
    if (std.ascii.eqlIgnoreCase(key_text, "control")) return VK_CONTROL;
    if (std.ascii.eqlIgnoreCase(key_text, "lwin") or std.ascii.eqlIgnoreCase(key_text, "rwin")) return VK_LWIN;

    return null;
}

fn nameOf(vk_code: u32, names: []const KeyName) ?[]const u8 {
    for (names) |key| {
        if (key.vk_code == vk_code) return key.name;
    }
    return null;
}

fn keyNamed(key_text: []const u8, names: []const KeyName) ?u32 {
    for (names) |key| {
        if (std.ascii.eqlIgnoreCase(key.name, key_text)) return key.vk_code;
    }
    return null;
}

fn writeCombo(writer: anytype, combo: u32, name: ?[]const u8) !void {
    const modifiers = extractModifiers(combo);
    for (MODIFIER_NAMES) |modifier| {
        if (modifiers & modifier.flag != 0) try writer.print("{s}+", .{modifier.name});
    }
    if (name) |text| {
        try writer.writeAll(text);
    } else {
        try writer.print("VK{X}", .{extractVk(combo)});
    }
}

fn parseCombo(key_text: []const u8, parse_key: *const fn ([]const u8) ?u32) ?u32 {
    if (key_text.len == 0) return null;

    if (key_text.len >= 3 and key_text[0] == '0' and (key_text[1] == 'x' or key_text[1] == 'X')) {
        const hex_text = key_text[2..];
        const combo = std.fmt.parseInt(u32, hex_text, 16) catch return null;
        const vk_code = combo & VK_MASK;
        if (vk_code >= 0x01 and vk_code <= 0xFE) {
            return combo;
        }
        return null;
    }

    // Combo format: everything before the last '+' is modifiers, the final token is the key; a trailing '+' is itself the key, as in "Ctrl++".
    const delimiters_end = if (key_text[key_text.len - 1] == '+') key_text.len - 1 else key_text.len;
    if (std.mem.findScalarLast(u8, key_text[0..delimiters_end], '+')) |last_plus| {
        const key_part = std.mem.trim(u8, key_text[last_plus + 1 ..], " ");
        var modifiers: u32 = 0;
        var it = std.mem.splitScalar(u8, key_text[0..last_plus], '+');
        while (it.next()) |token| {
            const modifier_name = std.mem.trim(u8, token, " ");
            if (modifier_name.len == 0) continue;
            const modifier_bit = parseModifierToken(modifier_name) orelse return null;
            modifiers |= modifier_bit;
        }

        const vk_code = parse_key(key_part) orelse return null;

        // e.g. "Shift+Shift" would otherwise parse into a binding that can never fire (its own bit is always excluded from the match).
        const is_self_referential = switch (vk_code) {
            VK_CONTROL => modifiers & MOD_CONTROL != 0,
            VK_MENU => modifiers & MOD_ALT != 0,
            VK_SHIFT => modifiers & MOD_SHIFT != 0,
            VK_LWIN => modifiers & MOD_WIN != 0,
            else => false,
        };
        if (is_self_referential) {
            slog.warn("Failed to parse hotkey '{s}': '{s}' is already its modifier", .{ key_text, key_part });
            return null;
        }

        return combineKey(vk_code, modifiers);
    }

    return parse_key(key_text);
}

fn parseModifierToken(token: []const u8) ?u32 {
    if (std.ascii.eqlIgnoreCase(token, "ctrl") or std.ascii.eqlIgnoreCase(token, "control")) return MOD_CONTROL;
    if (std.ascii.eqlIgnoreCase(token, "alt")) return MOD_ALT;
    if (std.ascii.eqlIgnoreCase(token, "shift")) return MOD_SHIFT;
    if (std.ascii.eqlIgnoreCase(token, "win") or std.ascii.eqlIgnoreCase(token, "lwin") or std.ascii.eqlIgnoreCase(token, "rwin")) return MOD_WIN;
    return null;
}

/// A character typeable on this thread's layout or a MOUSE_DISPLAY_NAMES name, else what parseBaseKey makes of the text.
fn parseTypedBaseKey(key_text: []const u8) ?u32 {
    if (loneCharacter(key_text)) |character| {
        if (keyboard_layout.keyTyping(character)) |vk_code| return vk_code;
        if (character == ACUTE_ACCENT) {
            if (keyboard_layout.keyTyping(GREEK_TONOS)) |vk_code| return vk_code;
        }
    }
    return keyNamed(key_text, &MOUSE_DISPLAY_NAMES) orelse parseBaseKey(key_text);
}

fn loneCharacter(key_text: []const u8) ?u21 {
    const view = std.unicode.Utf8View.init(key_text) catch return null;
    var characters = view.iterator();
    const character = characters.nextCodepoint() orelse return null;
    return if (characters.nextCodepoint() == null) character else null;
}

/// Keys that type a different character from one layout to another; letters and digits keep their name, as games and shortcuts call them.
fn isLayoutKey(vk_code: u32) bool {
    return switch (vk_code) {
        VK_OEM_1...VK_ABNT_C2, VK_OEM_4...VK_OEM_8, VK_OEM_102 => true,
        else => false,
    };
}

/// `character` as UTF-8, or null when it's blank or the dialog's font can't draw it.
fn characterLabel(character: u32, buffer: *[DISPLAY_CHARACTER_SIZE]u8) ?[]const u8 {
    if (character == GREEK_TONOS) return characterLabel(ACUTE_ACCENT, buffer);
    if (std.mem.findScalar(u32, &UNDRAWABLE_CHARACTERS, character) != null) return null;
    const is_ascii = character > ' ' and character < 0x7F;
    const is_extended = character > NO_BREAK_SPACE and character <= LAST_DRAWABLE_CHARACTER and character != SOFT_HYPHEN;
    if (!is_ascii and !is_extended) return null;
    const length = std.unicode.utf8Encode(@intCast(character), buffer) catch unreachable;
    return buffer[0..length];
}

const testing = std.testing;

fn formatKey(buffer: []u8, combo: u32) ![]const u8 {
    var writer: std.Io.Writer = .fixed(buffer);
    try writeVirtualKey(&writer, combo);
    return writer.buffered();
}

test "combineKey packs the key and modifiers so they extract back out" {
    const combo = combineKey(VK_F1, MOD_CONTROL | MOD_SHIFT);
    try testing.expectEqual(VK_F1, extractVk(combo));
    try testing.expectEqual(MOD_CONTROL | MOD_SHIFT, extractModifiers(combo));
    try testing.expectEqual(0x0678, combineKey(0x78, MOD_CONTROL | MOD_SHIFT));
}

test "parseVirtualKey reads combos regardless of case and spacing" {
    const f9 = VK_F1 + 8;
    try testing.expectEqual(combineKey(f9, MOD_CONTROL | MOD_ALT), parseVirtualKey("Ctrl+Alt+F9").?);
    try testing.expectEqual(combineKey(f9, MOD_CONTROL), parseVirtualKey("ctrl + f9").?);
    try testing.expectEqual(combineKey(f9, MOD_CONTROL), parseVirtualKey("Control+F9").?);
    try testing.expectEqual(combineKey('A', MOD_WIN), parseVirtualKey("LWin+A").?);
    try testing.expectEqual(f9, parseVirtualKey("F9").?);
    try testing.expectEqual(VK_SHIFT, parseVirtualKey("Shift").?);
    try testing.expectEqual(combineKey(VK_SHIFT, MOD_CONTROL), parseVirtualKey("Ctrl+Shift").?);
}

test "parseVirtualKey reads the hex form older profiles saved" {
    try testing.expectEqual(combineKey(VK_F1 + 8, MOD_CONTROL), parseVirtualKey("0x0278").?);
    try testing.expect(parseVirtualKey("0x0200") == null);
    try testing.expect(parseVirtualKey("0x00FF") == null);
    try testing.expect(parseVirtualKey("0xZZ") == null);
}

test "parseVirtualKey accepts shifted OEM characters as their key" {
    try testing.expectEqual(VK_OEM_1, parseVirtualKey(":").?);
    try testing.expectEqual(VK_OEM_1, parseVirtualKey(";").?);
    try testing.expectEqual(combineKey(VK_OEM_4, MOD_ALT), parseVirtualKey("Alt+{").?);
}

test "parseVirtualKey reads the keys US layouts lack" {
    try testing.expectEqual(VK_OEM_102, parseVirtualKey("<").?);
    try testing.expectEqual(combineKey(VK_OEM_8, MOD_CONTROL), parseVirtualKey("Ctrl+!").?);
}

test "parseVirtualKey takes a trailing plus as the key" {
    try testing.expectEqual(VK_OEM_PLUS, parseVirtualKey("+").?);
    try testing.expectEqual(combineKey(VK_OEM_PLUS, MOD_CONTROL), parseVirtualKey("Ctrl++").?);
    try testing.expectEqual(combineKey(VK_OEM_PLUS, MOD_CONTROL | MOD_ALT), parseVirtualKey("Ctrl+Alt++").?);
    try testing.expect(parseVirtualKey("Ctrl+") == null);
    try testing.expect(parseVirtualKey("Hyper++") == null);
}

test "parseVirtualKey reads VK hex but only as a real key" {
    try testing.expectEqual(0xE9, parseVirtualKey("VKE9").?);
    try testing.expect(parseVirtualKey("VK00") == null);
    try testing.expect(parseVirtualKey("VKFF") == null);
    try testing.expect(parseVirtualKey("VKZZ") == null);
}

test "parseVirtualKey rejects unknown names and self-referential modifiers" {
    try testing.expect(parseVirtualKey("") == null);
    try testing.expect(parseVirtualKey("Hyper+F9") == null);
    try testing.expect(parseVirtualKey("Ctrl+NotAKey") == null);
    try testing.expect(parseVirtualKey("Shift+Shift") == null);
    try testing.expect(parseVirtualKey("Ctrl+Control") == null);
    try testing.expect(parseVirtualKey("Win+LWin") == null);
}

test "writeVirtualKey writes back what parseVirtualKey reads" {
    var buffer: [64]u8 = undefined;
    for ([_][]const u8{ "Ctrl+Shift+F9", "Alt+Numpad5", "Ctrl+Alt+Shift+Win+PageDown", "XButton1", "Shift+;", "Ctrl+<", "Ctrl+VKE9" }) |text| {
        try testing.expectEqualStrings(text, try formatKey(&buffer, parseVirtualKey(text).?));
    }
}

test "a mouse button is shown and typed by its everyday name but keeps its saved one" {
    var saved_buffer: [64]u8 = undefined;
    var shown_buffer: [64]u8 = undefined;
    for ([_][2][]const u8{ .{ "MButton", "Middle Mouse" }, .{ "XButton1", "Mouse 4" }, .{ "Ctrl+XButton2", "Ctrl+Mouse 5" }, .{ "Shift+WheelUp", "Shift+Wheel Up" }, .{ "WheelDown", "Wheel Down" } }) |names| {
        const saved, const shown = names;
        const combo = parseVirtualKey(saved).?;
        var writer: std.Io.Writer = .fixed(&shown_buffer);
        try writeDisplayKey(&writer, combo);
        try testing.expectEqualStrings(shown, writer.buffered());
        try testing.expectEqual(combo, parseTypedKey(shown).?);
        try testing.expectEqual(combo, parseTypedKey(saved).?);
        try testing.expectEqualStrings(saved, try formatKey(&saved_buffer, combo));
    }
}

test "writeVirtualKey writes a key without a name as hex" {
    var buffer: [64]u8 = undefined;
    try testing.expectEqualStrings("Ctrl+VKE8", try formatKey(&buffer, combineKey(VK_FOCUS_GRANT, MOD_CONTROL)));
}

test "characterLabel encodes printable characters and refuses the rest" {
    var buffer: [DISPLAY_CHARACTER_SIZE]u8 = undefined;
    try testing.expectEqualStrings("<", characterLabel('<', &buffer).?);
    try testing.expectEqualStrings("Ü", characterLabel(0xDC, &buffer).?);
    try testing.expectEqualStrings("Ж", characterLabel(0x416, &buffer).?);
    for ([_]u32{ 0, ' ', 0x7F, NO_BREAK_SPACE, SOFT_HYPHEN, 0x3042 } ++ UNDRAWABLE_CHARACTERS) |character| {
        try testing.expect(characterLabel(character, &buffer) == null);
    }
}

test "characterLabel shows a Greek tonos as an acute accent" {
    var buffer: [DISPLAY_CHARACTER_SIZE]u8 = undefined;
    try testing.expectEqualStrings("´", characterLabel(GREEK_TONOS, &buffer).?);
}

test "loneCharacter reads exactly one UTF-8 character" {
    try testing.expectEqual('<', loneCharacter("<").?);
    try testing.expectEqual(0xFC, loneCharacter("ü").?);
    try testing.expect(loneCharacter("") == null);
    try testing.expect(loneCharacter("F9") == null);
    try testing.expect(loneCharacter("üü") == null);
}

test "isLayoutKey covers the OEM keys, not letters or digits" {
    try testing.expect(isLayoutKey(VK_OEM_1) and isLayoutKey(VK_ABNT_C2) and isLayoutKey(VK_OEM_8) and isLayoutKey(VK_OEM_102));
    try testing.expect(!isLayoutKey('A') and !isLayoutKey('1') and !isLayoutKey(VK_FOCUS_GRANT) and !isLayoutKey(VK_F1));
}

test "isMouseHookVk covers the mouse buttons and wheel only" {
    try testing.expect(isMouseHookVk(VK_MBUTTON) and isMouseHookVk(VK_XBUTTON1) and isMouseHookVk(VK_XBUTTON2));
    try testing.expect(isMouseHookVk(VK_WHEELUP) and isMouseHookVk(VK_WHEELDOWN));
    try testing.expect(!isMouseHookVk(VK_F1) and !isMouseHookVk('A'));
}

test "numpadForNavigation maps each navigation key back to its numpad key" {
    try testing.expectEqual(VK_NUMPAD0 + 1, numpadForNavigation(VK_END).?);
    try testing.expectEqual(VK_NUMPAD0 + 5, numpadForNavigation(VK_CLEAR).?);
    try testing.expectEqual(VK_DECIMAL, numpadForNavigation(VK_DELETE).?);
    try testing.expect(numpadForNavigation('A') == null);
}
