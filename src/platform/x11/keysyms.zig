//! The X11 keysym or button for each Windows virtual-key code a hotkey can be saved with, and the code for a keysym or button X11 reports; no I/O.
const std = @import("std");
const vk = @import("../virtual_keys.zig");

/// X11's keysyms count from these, as Windows' codes do from VK_F1 and VK_NUMPAD0.
const XK_F1: u32 = 0xffbe;
const XK_KP_0: u32 = 0xffb0;
/// Windows has codes up to F24, and so does X11.
const FUNCTION_KEY_COUNT = 24;

/// A key that types a character has the US layout's keysym, as Windows names its code for that layout.
const NAMED: []const struct { vk_code: u32, keysym: u32 } = &.{
    .{ .vk_code = vk.VK_BACK, .keysym = 0xff08 },
    .{ .vk_code = vk.VK_TAB, .keysym = 0xff09 },
    .{ .vk_code = vk.VK_CLEAR, .keysym = 0xff0b },
    .{ .vk_code = vk.VK_RETURN, .keysym = 0xff0d },
    .{ .vk_code = vk.VK_PAUSE, .keysym = 0xff13 },
    .{ .vk_code = vk.VK_SCROLL, .keysym = 0xff14 },
    .{ .vk_code = vk.VK_ESCAPE, .keysym = 0xff1b },
    .{ .vk_code = vk.VK_HOME, .keysym = 0xff50 },
    .{ .vk_code = vk.VK_LEFT, .keysym = 0xff51 },
    .{ .vk_code = vk.VK_UP, .keysym = 0xff52 },
    .{ .vk_code = vk.VK_RIGHT, .keysym = 0xff53 },
    .{ .vk_code = vk.VK_DOWN, .keysym = 0xff54 },
    .{ .vk_code = vk.VK_PRIOR, .keysym = 0xff55 },
    .{ .vk_code = vk.VK_NEXT, .keysym = 0xff56 },
    .{ .vk_code = vk.VK_END, .keysym = 0xff57 },
    .{ .vk_code = vk.VK_SNAPSHOT, .keysym = 0xff61 },
    .{ .vk_code = vk.VK_INSERT, .keysym = 0xff63 },
    .{ .vk_code = vk.VK_APPS, .keysym = 0xff67 },
    .{ .vk_code = vk.VK_NUMLOCK, .keysym = 0xff7f },
    .{ .vk_code = vk.VK_MULTIPLY, .keysym = 0xffaa },
    .{ .vk_code = vk.VK_ADD, .keysym = 0xffab },
    .{ .vk_code = vk.VK_SUBTRACT, .keysym = 0xffad },
    .{ .vk_code = vk.VK_DECIMAL, .keysym = 0xffae },
    .{ .vk_code = vk.VK_DIVIDE, .keysym = 0xffaf },
    .{ .vk_code = vk.VK_CAPITAL, .keysym = 0xffe5 },
    .{ .vk_code = vk.VK_DELETE, .keysym = 0xffff },
    .{ .vk_code = vk.VK_SPACE, .keysym = ' ' },
    .{ .vk_code = vk.VK_OEM_1, .keysym = ';' },
    .{ .vk_code = vk.VK_OEM_PLUS, .keysym = '=' },
    .{ .vk_code = vk.VK_OEM_COMMA, .keysym = ',' },
    .{ .vk_code = vk.VK_OEM_MINUS, .keysym = '-' },
    .{ .vk_code = vk.VK_OEM_PERIOD, .keysym = '.' },
    .{ .vk_code = vk.VK_OEM_2, .keysym = '/' },
    .{ .vk_code = vk.VK_OEM_3, .keysym = '`' },
    .{ .vk_code = vk.VK_OEM_4, .keysym = '[' },
    .{ .vk_code = vk.VK_OEM_5, .keysym = '\\' },
    .{ .vk_code = vk.VK_OEM_6, .keysym = ']' },
    .{ .vk_code = vk.VK_OEM_7, .keysym = '\'' },
    .{ .vk_code = vk.VK_OEM_102, .keysym = '<' },
    .{ .vk_code = vk.VK_VOLUME_MUTE, .keysym = 0x1008ff12 },
    .{ .vk_code = vk.VK_VOLUME_DOWN, .keysym = 0x1008ff11 },
    .{ .vk_code = vk.VK_VOLUME_UP, .keysym = 0x1008ff13 },
    .{ .vk_code = vk.VK_MEDIA_PLAY_PAUSE, .keysym = 0x1008ff14 },
    .{ .vk_code = vk.VK_MEDIA_STOP, .keysym = 0x1008ff15 },
    .{ .vk_code = vk.VK_MEDIA_PREV_TRACK, .keysym = 0x1008ff16 },
    .{ .vk_code = vk.VK_MEDIA_NEXT_TRACK, .keysym = 0x1008ff17 },
};

/// A modifier's two keys, left then right, each with its own keysym.
const MODIFIERS: []const struct { vk_code: u32, keysyms: [2]u32 } = &.{
    .{ .vk_code = vk.VK_SHIFT, .keysyms = .{ 0xffe1, 0xffe2 } },
    .{ .vk_code = vk.VK_CONTROL, .keysyms = .{ 0xffe3, 0xffe4 } },
    .{ .vk_code = vk.VK_MENU, .keysyms = .{ 0xffe9, 0xffea } },
    .{ .vk_code = vk.VK_LWIN, .keysyms = .{ 0xffeb, 0xffec } },
};

/// X11 numbers the wheel as buttons 4 and 5, each notch a press, and the side buttons after it.
const BUTTONS: []const struct { vk_code: u32, button: c_uint } = &.{
    .{ .vk_code = vk.VK_MBUTTON, .button = 2 },
    .{ .vk_code = vk.VK_WHEELUP, .button = 4 },
    .{ .vk_code = vk.VK_WHEELDOWN, .button = 5 },
    .{ .vk_code = vk.VK_XBUTTON1, .button = 8 },
    .{ .vk_code = vk.VK_XBUTTON2, .button = 9 },
};

/// Null for a code with no single keysym, such as a bare modifier, a mouse button or a key X11 has no name for.
pub fn forVk(vk_code: u32) ?u32 {
    switch (vk_code) {
        'A'...'Z' => return vk_code - 'A' + 'a',
        '0'...'9' => return vk_code,
        vk.VK_NUMPAD0...vk.VK_NUMPAD0 + 9 => return XK_KP_0 + (vk_code - vk.VK_NUMPAD0),
        vk.VK_F1...vk.VK_F1 + FUNCTION_KEY_COUNT - 1 => return XK_F1 + (vk_code - vk.VK_F1),
        else => {},
    }
    for (NAMED) |key| {
        if (key.vk_code == vk_code) return key.keysym;
    }
    return null;
}

/// The code Windows would report for the key, by the US layout as forVk; null for a keysym with none.
pub fn vkFor(keysym: u32) ?u32 {
    switch (keysym) {
        'a'...'z' => return keysym - 'a' + 'A',
        'A'...'Z', '0'...'9' => return keysym,
        XK_KP_0...XK_KP_0 + 9 => return vk.VK_NUMPAD0 + (keysym - XK_KP_0),
        XK_F1...XK_F1 + FUNCTION_KEY_COUNT - 1 => return vk.VK_F1 + (keysym - XK_F1),
        else => {},
    }
    for (NAMED) |key| {
        if (key.keysym == keysym) return key.vk_code;
    }
    return null;
}

/// Both keys' keysyms for a bare modifier's generic code, as Windows saves either side's; null for any other code.
pub fn forModifierVk(vk_code: u32) ?[2]u32 {
    for (MODIFIERS) |modifier| {
        if (modifier.vk_code == vk_code) return modifier.keysyms;
    }
    return null;
}

/// The generic code Windows reports for a modifier key, either side; null for any other keysym.
pub fn modifierVk(keysym: u32) ?u32 {
    for (MODIFIERS) |modifier| {
        if (std.mem.findScalar(u32, &modifier.keysyms, keysym) != null) return modifier.vk_code;
    }
    return null;
}

/// Null for a code that isn't a mouse button or wheel direction a hotkey can bind.
pub fn buttonForVk(vk_code: u32) ?c_uint {
    for (BUTTONS) |entry| {
        if (entry.vk_code == vk_code) return entry.button;
    }
    return null;
}

/// Null for a button no hotkey can bind, such as the left or right.
pub fn vkForButton(button: c_uint) ?u32 {
    for (BUTTONS) |entry| {
        if (entry.button == button) return entry.vk_code;
    }
    return null;
}

const testing = std.testing;

test "letters map to their lowercase keysym, and digits to their own" {
    try testing.expectEqual('q', forVk('Q'));
    try testing.expectEqual('7', forVk('7'));
}

test "function and numpad keys count from their first" {
    try testing.expectEqual(0xffbe, forVk(vk.VK_F1));
    try testing.expectEqual(0xffbe + 23, forVk(vk.VK_F1 + 23));
    try testing.expectEqual(0xffb5, forVk(vk.VK_NUMPAD0 + 5));
}

test "bare modifiers and mouse buttons have no single keysym" {
    try testing.expectEqual(null, forVk(vk.VK_SHIFT));
    try testing.expectEqual(null, forVk(vk.VK_LWIN));
    try testing.expectEqual(null, forVk(vk.VK_XBUTTON1));
}

test "a bare modifier grabs both of its keys, and either maps back to it" {
    const shift_keysyms = forModifierVk(vk.VK_SHIFT) orelse return error.TestUnexpectedResult;
    for (shift_keysyms) |keysym| try testing.expectEqual(vk.VK_SHIFT, modifierVk(keysym));
    try testing.expectEqual(vk.VK_LWIN, modifierVk(0xffec));
    try testing.expectEqual(null, forModifierVk('A'));
    try testing.expectEqual(null, modifierVk('a'));
}

test "mouse buttons and wheel directions map to X11's buttons and back" {
    try testing.expectEqual(2, buttonForVk(vk.VK_MBUTTON));
    try testing.expectEqual(4, buttonForVk(vk.VK_WHEELUP));
    try testing.expectEqual(9, buttonForVk(vk.VK_XBUTTON2));
    for (BUTTONS) |entry| try testing.expectEqual(entry.vk_code, vkForButton(entry.button));
    try testing.expectEqual(null, buttonForVk(vk.VK_LBUTTON));
    try testing.expectEqual(null, vkForButton(1));
}

test "a letter's keysym maps back to its capital's code, either case" {
    try testing.expectEqual('Q', vkFor('q'));
    try testing.expectEqual('Q', vkFor('Q'));
}

test "every named key maps back to the code it came from" {
    for (NAMED) |key| try testing.expectEqual(key.vk_code, vkFor(key.keysym));
}

test "a keysym with no Windows code maps to none" {
    try testing.expectEqual(null, vkFor(0xfe03));
}
