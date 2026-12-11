//! The X11 keysym for each Windows virtual-key code a hotkey can be saved with, and the code for a keysym a key press reports; no I/O.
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

/// Null for a key X11 can't grab on its own, such as a bare modifier, a mouse button or a key with no keysym.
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

test "bare modifiers and mouse buttons have no keysym to grab" {
    try testing.expectEqual(null, forVk(vk.VK_SHIFT));
    try testing.expectEqual(null, forVk(vk.VK_LWIN));
    try testing.expectEqual(null, forVk(vk.VK_XBUTTON1));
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
