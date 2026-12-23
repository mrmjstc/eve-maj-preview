//! macOS's hardware key codes, which name a key by its place on the keyboard, as virtual key codes and back.
const std = @import("std");
const vk = @import("../virtual_keys.zig");

const Pair = struct { code: u16, vk: u32 };

/// Named as Carbon's kVK_ codes, on an ANSI keyboard.
const PAIRS = [_]Pair{
    .{ .code = 0x00, .vk = 'A' },               .{ .code = 0x01, .vk = 'S' },
    .{ .code = 0x02, .vk = 'D' },               .{ .code = 0x03, .vk = 'F' },
    .{ .code = 0x04, .vk = 'H' },               .{ .code = 0x05, .vk = 'G' },
    .{ .code = 0x06, .vk = 'Z' },               .{ .code = 0x07, .vk = 'X' },
    .{ .code = 0x08, .vk = 'C' },               .{ .code = 0x09, .vk = 'V' },
    .{ .code = 0x0A, .vk = vk.VK_OEM_102 },     .{ .code = 0x0B, .vk = 'B' },
    .{ .code = 0x0C, .vk = 'Q' },               .{ .code = 0x0D, .vk = 'W' },
    .{ .code = 0x0E, .vk = 'E' },               .{ .code = 0x0F, .vk = 'R' },
    .{ .code = 0x10, .vk = 'Y' },               .{ .code = 0x11, .vk = 'T' },
    .{ .code = 0x12, .vk = '1' },               .{ .code = 0x13, .vk = '2' },
    .{ .code = 0x14, .vk = '3' },               .{ .code = 0x15, .vk = '4' },
    .{ .code = 0x16, .vk = '6' },               .{ .code = 0x17, .vk = '5' },
    .{ .code = 0x18, .vk = vk.VK_OEM_PLUS },    .{ .code = 0x19, .vk = '9' },
    .{ .code = 0x1A, .vk = '7' },               .{ .code = 0x1B, .vk = vk.VK_OEM_MINUS },
    .{ .code = 0x1C, .vk = '8' },               .{ .code = 0x1D, .vk = '0' },
    .{ .code = 0x1E, .vk = vk.VK_OEM_6 },       .{ .code = 0x1F, .vk = 'O' },
    .{ .code = 0x20, .vk = 'U' },               .{ .code = 0x21, .vk = vk.VK_OEM_4 },
    .{ .code = 0x22, .vk = 'I' },               .{ .code = 0x23, .vk = 'P' },
    .{ .code = 0x24, .vk = vk.VK_RETURN },      .{ .code = 0x25, .vk = 'L' },
    .{ .code = 0x26, .vk = 'J' },               .{ .code = 0x27, .vk = vk.VK_OEM_7 },
    .{ .code = 0x28, .vk = 'K' },               .{ .code = 0x29, .vk = vk.VK_OEM_1 },
    .{ .code = 0x2A, .vk = vk.VK_OEM_5 },       .{ .code = 0x2B, .vk = vk.VK_OEM_COMMA },
    .{ .code = 0x2C, .vk = vk.VK_OEM_2 },       .{ .code = 0x2D, .vk = 'N' },
    .{ .code = 0x2E, .vk = 'M' },               .{ .code = 0x2F, .vk = vk.VK_OEM_PERIOD },
    .{ .code = 0x30, .vk = vk.VK_TAB },         .{ .code = 0x31, .vk = vk.VK_SPACE },
    .{ .code = 0x32, .vk = vk.VK_OEM_3 },       .{ .code = 0x33, .vk = vk.VK_BACK },
    .{ .code = 0x35, .vk = vk.VK_ESCAPE },      .{ .code = 0x36, .vk = vk.VK_RWIN },
    .{ .code = 0x37, .vk = vk.VK_LWIN },        .{ .code = 0x38, .vk = vk.VK_LSHIFT },
    .{ .code = 0x39, .vk = vk.VK_CAPITAL },     .{ .code = 0x3A, .vk = vk.VK_LMENU },
    .{ .code = 0x3B, .vk = vk.VK_LCONTROL },    .{ .code = 0x3C, .vk = vk.VK_RSHIFT },
    .{ .code = 0x3D, .vk = vk.VK_RMENU },       .{ .code = 0x3E, .vk = vk.VK_RCONTROL },
    .{ .code = 0x40, .vk = vk.VK_F1 + 16 },     .{ .code = 0x41, .vk = vk.VK_DECIMAL },
    .{ .code = 0x43, .vk = vk.VK_MULTIPLY },    .{ .code = 0x45, .vk = vk.VK_ADD },
    .{ .code = 0x47, .vk = vk.VK_NUMLOCK },     .{ .code = 0x48, .vk = vk.VK_VOLUME_UP },
    .{ .code = 0x49, .vk = vk.VK_VOLUME_DOWN }, .{ .code = 0x4A, .vk = vk.VK_VOLUME_MUTE },
    .{ .code = 0x4B, .vk = vk.VK_DIVIDE },      .{ .code = 0x4C, .vk = vk.VK_RETURN },
    .{ .code = 0x4E, .vk = vk.VK_SUBTRACT },    .{ .code = 0x4F, .vk = vk.VK_F1 + 17 },
    .{ .code = 0x50, .vk = vk.VK_F1 + 18 },     .{ .code = 0x52, .vk = vk.VK_NUMPAD0 },
    .{ .code = 0x53, .vk = vk.VK_NUMPAD0 + 1 }, .{ .code = 0x54, .vk = vk.VK_NUMPAD0 + 2 },
    .{ .code = 0x55, .vk = vk.VK_NUMPAD0 + 3 }, .{ .code = 0x56, .vk = vk.VK_NUMPAD0 + 4 },
    .{ .code = 0x57, .vk = vk.VK_NUMPAD0 + 5 }, .{ .code = 0x58, .vk = vk.VK_NUMPAD0 + 6 },
    .{ .code = 0x59, .vk = vk.VK_NUMPAD0 + 7 }, .{ .code = 0x5A, .vk = vk.VK_F1 + 19 },
    .{ .code = 0x5B, .vk = vk.VK_NUMPAD0 + 8 }, .{ .code = 0x5C, .vk = vk.VK_NUMPAD0 + 9 },
    .{ .code = 0x5D, .vk = vk.VK_OEM_5 },       .{ .code = 0x5E, .vk = vk.VK_ABNT_C1 },
    .{ .code = 0x60, .vk = vk.VK_F1 + 4 },      .{ .code = 0x61, .vk = vk.VK_F1 + 5 },
    .{ .code = 0x62, .vk = vk.VK_F1 + 6 },      .{ .code = 0x63, .vk = vk.VK_F1 + 2 },
    .{ .code = 0x64, .vk = vk.VK_F1 + 7 },      .{ .code = 0x65, .vk = vk.VK_F1 + 8 },
    .{ .code = 0x67, .vk = vk.VK_F1 + 10 },     .{ .code = 0x68, .vk = vk.VK_KANA },
    .{ .code = 0x69, .vk = vk.VK_F1 + 12 },     .{ .code = 0x6A, .vk = vk.VK_F1 + 15 },
    .{ .code = 0x6B, .vk = vk.VK_F1 + 13 },     .{ .code = 0x6D, .vk = vk.VK_F1 + 9 },
    .{ .code = 0x6E, .vk = vk.VK_APPS },        .{ .code = 0x6F, .vk = vk.VK_F1 + 11 },
    .{ .code = 0x71, .vk = vk.VK_F1 + 14 },     .{ .code = 0x72, .vk = vk.VK_INSERT },
    .{ .code = 0x73, .vk = vk.VK_HOME },        .{ .code = 0x74, .vk = vk.VK_PRIOR },
    .{ .code = 0x75, .vk = vk.VK_DELETE },      .{ .code = 0x76, .vk = vk.VK_F1 + 3 },
    .{ .code = 0x77, .vk = vk.VK_END },         .{ .code = 0x78, .vk = vk.VK_F1 + 1 },
    .{ .code = 0x79, .vk = vk.VK_NEXT },        .{ .code = 0x7A, .vk = vk.VK_F1 },
    .{ .code = 0x7B, .vk = vk.VK_LEFT },        .{ .code = 0x7C, .vk = vk.VK_RIGHT },
    .{ .code = 0x7D, .vk = vk.VK_DOWN },        .{ .code = 0x7E, .vk = vk.VK_UP },
};

/// Side-specific for Shift, Ctrl, Alt and Cmd, as Windows' hook reports them; null for a key with no counterpart.
pub fn vkFor(code: u16) ?u32 {
    for (PAIRS) |pair| {
        if (pair.code == code) return pair.vk;
    }
    return null;
}

/// The first of the keys sending `vk_code`, a generic modifier's left one; null for one no Mac keyboard has.
pub fn codeFor(vk_code: u32) ?u16 {
    const specific = switch (vk_code) {
        vk.VK_SHIFT => vk.VK_LSHIFT,
        vk.VK_CONTROL => vk.VK_LCONTROL,
        vk.VK_MENU => vk.VK_LMENU,
        else => vk_code,
    };
    for (PAIRS) |pair| {
        if (pair.vk == specific) return pair.code;
    }
    return null;
}

/// The modifier either side's key is, as Windows' messages name it, Command always by its left key; any other key unchanged.
pub fn genericVk(vk_code: u32) u32 {
    return switch (vk_code) {
        vk.VK_LSHIFT, vk.VK_RSHIFT => vk.VK_SHIFT,
        vk.VK_LCONTROL, vk.VK_RCONTROL => vk.VK_CONTROL,
        vk.VK_LMENU, vk.VK_RMENU => vk.VK_MENU,
        vk.VK_LWIN, vk.VK_RWIN => vk.VK_LWIN,
        else => vk_code,
    };
}

/// `button` as AppKit numbers it; null for one a hotkey can't bind.
pub fn buttonVk(button: i32) ?u32 {
    return switch (button) {
        2 => vk.VK_MBUTTON,
        3 => vk.VK_XBUTTON1,
        4 => vk.VK_XBUTTON2,
        else => null,
    };
}

const testing = std.testing;

test "no key code is listed twice" {
    for (PAIRS, 0..) |pair, index| {
        for (PAIRS[index + 1 ..]) |other| try testing.expect(pair.code != other.code);
    }
}

test "every function key up to F20 has a code that comes back as itself" {
    for (0..20) |index| {
        const function_key = vk.VK_F1 + @as(u32, @intCast(index));
        try testing.expectEqual(function_key, vkFor(codeFor(function_key).?));
    }
}

test "a generic modifier is looked for as its left key" {
    try testing.expectEqual(0x38, codeFor(vk.VK_SHIFT));
    try testing.expectEqual(vk.VK_LWIN, vkFor(codeFor(vk.VK_LWIN).?));
}

test "both sides of a modifier are the same generic key, and other keys stay themselves" {
    try testing.expectEqual(vk.VK_CONTROL, genericVk(vk.VK_RCONTROL));
    try testing.expectEqual(vk.VK_LWIN, genericVk(vk.VK_RWIN));
    try testing.expectEqual('A', genericVk('A'));
}
