//! What the character keys type on the current macOS layout, each virtual key standing for its place on a US keyboard.
const std = @import("std");
const vk = @import("../virtual_keys.zig");

/// A virtual key and the macOS key code at its place on a US keyboard.
const Key = struct { vk_code: u32, key_code: u16 };

const KEYS = [_]Key{
    .{ .vk_code = 'A', .key_code = 0x00 },              .{ .vk_code = 'B', .key_code = 0x0B },
    .{ .vk_code = 'C', .key_code = 0x08 },              .{ .vk_code = 'D', .key_code = 0x02 },
    .{ .vk_code = 'E', .key_code = 0x0E },              .{ .vk_code = 'F', .key_code = 0x03 },
    .{ .vk_code = 'G', .key_code = 0x05 },              .{ .vk_code = 'H', .key_code = 0x04 },
    .{ .vk_code = 'I', .key_code = 0x22 },              .{ .vk_code = 'J', .key_code = 0x26 },
    .{ .vk_code = 'K', .key_code = 0x28 },              .{ .vk_code = 'L', .key_code = 0x25 },
    .{ .vk_code = 'M', .key_code = 0x2E },              .{ .vk_code = 'N', .key_code = 0x2D },
    .{ .vk_code = 'O', .key_code = 0x1F },              .{ .vk_code = 'P', .key_code = 0x23 },
    .{ .vk_code = 'Q', .key_code = 0x0C },              .{ .vk_code = 'R', .key_code = 0x0F },
    .{ .vk_code = 'S', .key_code = 0x01 },              .{ .vk_code = 'T', .key_code = 0x11 },
    .{ .vk_code = 'U', .key_code = 0x20 },              .{ .vk_code = 'V', .key_code = 0x09 },
    .{ .vk_code = 'W', .key_code = 0x0D },              .{ .vk_code = 'X', .key_code = 0x07 },
    .{ .vk_code = 'Y', .key_code = 0x10 },              .{ .vk_code = 'Z', .key_code = 0x06 },
    .{ .vk_code = '1', .key_code = 0x12 },              .{ .vk_code = '2', .key_code = 0x13 },
    .{ .vk_code = '3', .key_code = 0x14 },              .{ .vk_code = '4', .key_code = 0x15 },
    .{ .vk_code = '5', .key_code = 0x17 },              .{ .vk_code = '6', .key_code = 0x16 },
    .{ .vk_code = '7', .key_code = 0x1A },              .{ .vk_code = '8', .key_code = 0x1C },
    .{ .vk_code = '9', .key_code = 0x19 },              .{ .vk_code = '0', .key_code = 0x1D },
    .{ .vk_code = vk.VK_OEM_1, .key_code = 0x29 },      .{ .vk_code = vk.VK_OEM_PLUS, .key_code = 0x18 },
    .{ .vk_code = vk.VK_OEM_COMMA, .key_code = 0x2B },  .{ .vk_code = vk.VK_OEM_MINUS, .key_code = 0x1B },
    .{ .vk_code = vk.VK_OEM_PERIOD, .key_code = 0x2F }, .{ .vk_code = vk.VK_OEM_2, .key_code = 0x2C },
    .{ .vk_code = vk.VK_OEM_3, .key_code = 0x32 },      .{ .vk_code = vk.VK_OEM_4, .key_code = 0x21 },
    .{ .vk_code = vk.VK_OEM_5, .key_code = 0x2A },      .{ .vk_code = vk.VK_OEM_6, .key_code = 0x1E },
    .{ .vk_code = vk.VK_OEM_7, .key_code = 0x27 },      .{ .vk_code = vk.VK_OEM_102, .key_code = 0x0A },
};

extern fn services_typed_character(key_code: u16, is_shifted: bool) u32;

/// Null off the main thread.
pub fn typedCharacter(vk_code: u32) ?u32 {
    const character = services_typed_character(keyCodeOf(vk_code) orelse return null, false);
    return if (character == 0) null else character;
}

/// Null off the main thread.
pub fn keyTyping(character: u21) ?u32 {
    for ([_]bool{ false, true }) |is_shifted| {
        for (KEYS) |key| {
            if (services_typed_character(key.key_code, is_shifted) == character) return key.vk_code;
        }
    }
    return null;
}

fn keyCodeOf(vk_code: u32) ?u16 {
    for (KEYS) |key| {
        if (key.vk_code == vk_code) return key.key_code;
    }
    return null;
}

const testing = std.testing;

test "keyCodeOf finds a key's place and knows nothing of function keys" {
    try testing.expectEqual(0x00, keyCodeOf('A'));
    try testing.expectEqual(0x32, keyCodeOf(vk.VK_OEM_3));
    try testing.expectEqual(null, keyCodeOf(vk.VK_F1));
}

test "no key code stands for two virtual keys" {
    for (KEYS, 0..) |key, index| {
        for (KEYS[index + 1 ..]) |other| {
            try testing.expect(key.key_code != other.key_code);
            try testing.expect(key.vk_code != other.vk_code);
        }
    }
}
