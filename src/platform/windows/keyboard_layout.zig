//! What keys type on this thread's keyboard layout, as Win32 maps them.
const std = @import("std");
const win32 = @import("win32.zig");

const VK_MASK: u16 = 0xFF;
/// MapVirtualKeyW sets this on a dead key's character.
const DEAD_KEY_BIT: u32 = 0x8000_0000;
/// VkKeyScanW's shift state for a character typed with Shift or nothing.
const SCAN_SHIFT_ONLY: u16 = 0x01;

pub fn typedCharacter(vk_code: u32) ?u32 {
    return win32.MapVirtualKeyW(vk_code, win32.MAPVK_VK_TO_CHAR) & ~DEAD_KEY_BIT;
}

pub fn keyWithScanCode(scan_code: u8) ?u32 {
    const vk_code = win32.MapVirtualKeyW(scan_code, win32.MAPVK_VSC_TO_VK);
    return if (vk_code == 0) null else vk_code;
}

pub fn keyTyping(character: u21) ?u32 {
    if (character > std.math.maxInt(u16)) return null;
    return keyFromScan(@bitCast(win32.VkKeyScanW(@intCast(character))));
}

/// The key in VkKeyScanW's result, or null for no key, or one needing Ctrl or Alt (AltGr), which a character alone can't say.
fn keyFromScan(scan: u16) ?u32 {
    const vk_code = scan & VK_MASK;
    if (vk_code == VK_MASK or scan >> 8 & ~SCAN_SHIFT_ONLY != 0) return null;
    return vk_code;
}

const testing = std.testing;
const vk = @import("../virtual_keys.zig");

test "keyFromScan keeps plain and shifted keys only" {
    try testing.expectEqual(vk.VK_OEM_102, keyFromScan(0x00E2).?);
    try testing.expectEqual(vk.VK_OEM_102, keyFromScan(0x01E2).?);
    try testing.expect(keyFromScan(0x0637) == null);
    try testing.expect(keyFromScan(0xFFFF) == null);
}
