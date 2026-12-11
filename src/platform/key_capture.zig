//! A key or button a hotkey field records, decoded from the OS's messages with the details recording needs.
const win32 = @import("win32.zig");
const vk = @import("virtual_keys.zig");

pub const KeyDown = struct {
    /// A `virtual_keys.zig` code.
    key: u32,
    /// Windows' extended-key flag, which the numpad's own keys have clear.
    is_extended: bool,
};

pub const KeyUp = struct {
    /// A `virtual_keys.zig` code.
    key: u32,
    /// The Shift release Windows fakes before a Shift+Numpad press while NumLock is on.
    is_fake_shift: bool,
};

pub const CaptureInput = union(enum) {
    key_down: KeyDown,
    key_up: KeyUp,
    /// A mouse button a hotkey can bind, as its virtual key: the middle or a side button.
    button_up: u32,
    /// WHEEL_DELTA per notch, positive away from the user.
    wheel: i16,

    /// Null for a message recording doesn't take; Alt combos and F10 are included.
    pub fn fromMessage(msg: win32.UINT, wParam: win32.WPARAM, lParam: win32.LPARAM) ?CaptureInput {
        return switch (msg) {
            win32.WM_KEYDOWN, win32.WM_SYSKEYDOWN => .{ .key_down = .{ .key = @truncate(wParam), .is_extended = lParam & win32.KEY_EXTENDED_BIT != 0 } },
            win32.WM_KEYUP, win32.WM_SYSKEYUP => {
                const key: u32 = @truncate(wParam);
                return .{ .key_up = .{ .key = key, .is_fake_shift = key == vk.VK_SHIFT and isFakeShiftRelease(lParam) } };
            },
            win32.WM_MBUTTONUP => .{ .button_up = vk.VK_MBUTTON },
            win32.WM_XBUTTONUP => .{ .button_up = if (@as(u16, @truncate(wParam >> 16)) == win32.XBUTTON1) vk.VK_XBUTTON1 else vk.VK_XBUTTON2 },
            win32.WM_MOUSEWHEEL => .{ .wheel = win32.getWheelDelta(@truncate(wParam)) },
            else => null,
        };
    }
};

/// Marked extended, or followed by a queued numpad navigation key-down.
fn isFakeShiftRelease(lParam: win32.LPARAM) bool {
    if (lParam & win32.KEY_EXTENDED_BIT != 0) return true;
    var next: win32.MSG = undefined;
    if (!win32.toBool(win32.PeekMessageA(&next, null, win32.WM_KEYDOWN, win32.WM_KEYDOWN, win32.PM_NOREMOVE))) return false;
    return next.lParam & win32.KEY_EXTENDED_BIT == 0 and vk.numpadForNavigation(@truncate(next.wParam)) != null;
}
