//! Where each key sits on the keyboard the Hotkeys tab draws, in the configuration window's pixels; no I/O.
const std = @import("std");
const vk = @import("../../../../platform/virtual_keys.zig");
const geometry = @import("../../../../util/geometry.zig");

const Rect = geometry.Rect;

pub const WIDTH = NUMPAD_LEFT + 4 * PITCH - GAP;
pub const HEIGHT = 7 * ROW_PITCH - GAP;

/// From one key's left edge to the next's.
const PITCH = 28;
/// PITCH for the keys between the letters and the numpad, which have longer names.
const WIDE_PITCH = 36;
const ROW_PITCH = 26;
const GAP = 4;
const MAIN_WIDTH = 15 * PITCH;
/// Between the letters, the keys beside them and the numpad.
const BLOCK_GAP = 10;
const NAVIGATION_LEFT = MAIN_WIDTH + BLOCK_GAP;
const NUMPAD_LEFT = NAVIGATION_LEFT + 3 * WIDE_PITCH + BLOCK_GAP;

const MAIN_ROWS = [_][]const Spec{
    &(functionKeys(13, 2 * PITCH) ++ functionKeys(17, PITCH / 2) ++ functionKeys(21, PITCH / 2)),
    &([_]Spec{.{ .vk_code = vk.VK_ESCAPE, .label = "Esc" }} ++ functionKeys(1, PITCH) ++ functionKeys(5, PITCH / 2) ++ functionKeys(9, PITCH / 2)),
    &([_]Spec{typed(vk.VK_OEM_3, 0x29)} ++ typedRow("1234567890", 0x02) ++ [_]Spec{ typed(vk.VK_OEM_MINUS, 0x0C), typed(vk.VK_OEM_PLUS, 0x0D), .{ .vk_code = vk.VK_BACK, .width = 2 * PITCH } }),
    &([_]Spec{.{ .vk_code = vk.VK_TAB, .width = 3 * PITCH / 2 }} ++ typedRow("QWERTYUIOP", 0x10) ++ [_]Spec{ typed(vk.VK_OEM_4, 0x1A), typed(vk.VK_OEM_6, 0x1B), .{ .vk_code = vk.VK_OEM_5, .scan_code = 0x2B, .width = 3 * PITCH / 2 } }),
    &([_]Spec{.{ .vk_code = vk.VK_CAPITAL, .width = 2 * PITCH }} ++ typedRow("ASDFGHJKL", 0x1E) ++ [_]Spec{ typed(vk.VK_OEM_1, 0x27), typed(vk.VK_OEM_7, 0x28), .{ .vk_code = vk.VK_RETURN, .width = 2 * PITCH } }),
    &([_]Spec{.{ .vk_code = vk.VK_SHIFT, .width = 5 * PITCH / 2 }} ++ typedRow("ZXCVBNM", 0x2C) ++ [_]Spec{ typed(vk.VK_OEM_COMMA, 0x33), typed(vk.VK_OEM_PERIOD, 0x34), typed(vk.VK_OEM_2, 0x35), .{ .vk_code = vk.VK_SHIFT, .width = 5 * PITCH / 2 } }),
    &.{
        .{ .vk_code = vk.VK_CONTROL, .width = 3 * PITCH / 2 },
        .{ .vk_code = vk.VK_LWIN },
        .{ .vk_code = vk.VK_MENU, .width = 3 * PITCH / 2 },
        .{ .vk_code = vk.VK_SPACE, .width = 6 * PITCH },
        .{ .vk_code = vk.VK_MENU, .width = 3 * PITCH / 2 },
        .{ .vk_code = vk.VK_APPS, .width = 3 * PITCH / 2 },
        .{ .vk_code = vk.VK_CONTROL, .width = 2 * PITCH },
    },
};
const NAVIGATION_ROWS = [_][]const Spec{
    &.{},
    &.{ .{ .vk_code = vk.VK_SNAPSHOT }, .{ .vk_code = vk.VK_SCROLL }, .{ .vk_code = vk.VK_PAUSE } },
    &.{ .{ .vk_code = vk.VK_INSERT }, .{ .vk_code = vk.VK_HOME }, .{ .vk_code = vk.VK_PRIOR } },
    &.{ .{ .vk_code = vk.VK_DELETE }, .{ .vk_code = vk.VK_END }, .{ .vk_code = vk.VK_NEXT } },
    &.{},
    &.{.{ .vk_code = vk.VK_UP, .skip = WIDE_PITCH }},
    &.{ .{ .vk_code = vk.VK_LEFT }, .{ .vk_code = vk.VK_DOWN }, .{ .vk_code = vk.VK_RIGHT } },
};
/// Without the Num their names start with elsewhere.
const NUMPAD_ROWS = [_][]const Spec{
    &.{},
    &.{},
    &.{
        .{ .vk_code = vk.VK_NUMLOCK, .label = "Num" },
        .{ .vk_code = vk.VK_DIVIDE, .label = "/" },
        .{ .vk_code = vk.VK_MULTIPLY, .label = "*" },
        .{ .vk_code = vk.VK_SUBTRACT, .label = "-" },
    },
    &.{ numpad(7), numpad(8), numpad(9), .{ .vk_code = vk.VK_ADD, .label = "+", .row_count = 2 } },
    &.{ numpad(4), numpad(5), numpad(6) },
    &.{ numpad(1), numpad(2), numpad(3), .{ .vk_code = vk.VK_RETURN, .label = "Ent", .row_count = 2 } },
    &.{ .{ .vk_code = vk.VK_NUMPAD0, .label = "0", .width = 2 * PITCH }, .{ .vk_code = vk.VK_DECIMAL, .label = "." } },
};

pub const KEYS = placed(0, PITCH, &MAIN_ROWS) ++ placed(NAVIGATION_LEFT, WIDE_PITCH, &NAVIGATION_ROWS) ++ placed(NUMPAD_LEFT, PITCH, &NUMPAD_ROWS);

pub const Key = struct {
    /// The US layout's.
    vk_code: u32,
    /// Its set 1 scan code where other layouts have another key there, else null.
    scan_code: ?u8,
    /// What it shows in place of its name; the same in every language.
    label: ?[]const u8,
    box: Rect,
};

/// A key in a row, before its place is worked out.
const Spec = struct {
    vk_code: u32,
    scan_code: ?u8 = null,
    label: ?[]const u8 = null,
    /// With the gap after it; null for the block's pitch.
    width: ?i32 = null,
    /// Left empty before it.
    skip: i32 = 0,
    row_count: i32 = 1,
};

/// `rows` from the keyboard's top, their keys placed from `left`.
fn placed(comptime left: i32, comptime pitch: i32, comptime rows: []const []const Spec) [keyCount(rows)]Key {
    comptime {
        var keys: [keyCount(rows)]Key = undefined;
        var count: usize = 0;
        for (rows, 0..) |row, row_index| {
            var x = left;
            const y = row_index * ROW_PITCH;
            for (row) |spec| {
                x += spec.skip;
                const width = spec.width orelse pitch;
                keys[count] = .{
                    .vk_code = spec.vk_code,
                    .scan_code = spec.scan_code,
                    .label = spec.label,
                    .box = .fromSized(.{ .left = x, .top = y, .width = width - GAP, .height = spec.row_count * ROW_PITCH - GAP }),
                };
                count += 1;
                x += width;
            }
        }
        return keys;
    }
}

fn keyCount(comptime rows: []const []const Spec) usize {
    var count: usize = 0;
    for (rows) |row| count += row.len;
    return count;
}

/// F`first` and the three after it, `skip` past the key before them.
fn functionKeys(comptime first: u32, comptime skip: i32) [4]Spec {
    var keys: [4]Spec = undefined;
    for (&keys, vk.VK_F1 + first - 1.., 0..) |*key, vk_code, index| key.* = .{ .vk_code = vk_code, .skip = if (index == 0) skip else 0 };
    return keys;
}

/// Keys side by side, whose scan codes follow on from `first_scan_code`; a letter's or digit's VK code is its character.
fn typedRow(comptime characters: []const u8, comptime first_scan_code: u8) [characters.len]Spec {
    var keys: [characters.len]Spec = undefined;
    for (&keys, characters, first_scan_code..) |*key, character, scan_code| key.* = typed(character, scan_code);
    return keys;
}

fn typed(comptime vk_code: u32, comptime scan_code: u8) Spec {
    return .{ .vk_code = vk_code, .scan_code = scan_code };
}

fn numpad(comptime digit: u32) Spec {
    return .{ .vk_code = vk.VK_NUMPAD0 + digit, .label = "0123456789"[digit..][0..1] };
}

const testing = std.testing;

test "every key is on the keyboard and clear of the others" {
    for (KEYS, 0..) |key, index| {
        try testing.expect(key.box.left >= 0 and key.box.top >= 0 and key.box.right <= WIDTH and key.box.bottom <= HEIGHT);
        for (KEYS[index + 1 ..]) |other| {
            const is_apart = key.box.right <= other.box.left or other.box.right <= key.box.left or key.box.bottom <= other.box.top or other.box.bottom <= key.box.top;
            try testing.expect(is_apart);
        }
    }
}

test "the letters' rows all end at the same edge" {
    for ([_]u32{ vk.VK_F1 + 23, vk.VK_F1 + 11, vk.VK_BACK, vk.VK_OEM_5 }) |vk_code| {
        const key = for (KEYS) |key| {
            if (key.vk_code == vk_code) break key;
        } else return error.MissingKey;
        try testing.expectEqual(MAIN_WIDTH - GAP, key.box.right);
    }
}

test "every key has a name to show" {
    for (KEYS) |key| {
        try testing.expect(key.label != null or vk.keyName(key.vk_code) != null);
    }
}
