//! Brings a window to the foreground from a hook-dispatched hotkey, borrowing WM_HOTKEY's foreground rights through an unreachable "conduit" hotkey, and can lock it there.
const win32 = @import("win32.zig");
const vk = @import("../virtual_keys.zig");
const log = @import("../../log.zig");

const slog = log.Scoped("focus_grant");

const FOCUS_GRANT_VK: win32.UINT = vk.VK_FOCUS_GRANT;
const FOCUS_GRANT_ID_BASE: c_int = 9000;
// MOD_ALT|MOD_CONTROL|MOD_SHIFT|MOD_WIN occupy bits 0-3, so every value 0-15 is already a valid combo.
const FOCUS_GRANT_COMBO_COUNT: u32 = 16;

pub const Options = struct {
    /// Locks the foreground once the switch lands, so no other process can take it; Windows lifts the lock on a click or an Alt press.
    locks: bool = false,
};

var g_focus_grant_hwnd: ?win32.HWND = null;
/// The switch the next conduit WM_HOTKEY finishes; null once it has, or when the direct call already switched.
var g_focus_grant_target: ?win32.HWND = null;
/// The options of the switch g_focus_grant_target is for.
var g_focus_grant_options: Options = .{};
/// Whether we took the lock; Windows may already have lifted it.
var g_is_locked: bool = false;

/// Call once at startup.
pub fn install(hwnd: win32.HWND) void {
    g_focus_grant_hwnd = hwnd;
    for (0..FOCUS_GRANT_COMBO_COUNT) |i| {
        const modifiers: win32.UINT = @intCast(i);
        const id = FOCUS_GRANT_ID_BASE + @as(c_int, @intCast(i));
        if (!win32.toBool(win32.RegisterHotKey(hwnd, id, modifiers, FOCUS_GRANT_VK))) {
            slog.err("Failed to register foreground-grant conduit hotkey {} (modifiers=0x{X}): error {d}", .{ id, modifiers, win32.GetLastError() });
        }
    }
}

/// Call once at shutdown.
pub fn uninstall() void {
    unlock();
    const hwnd = g_focus_grant_hwnd orelse return;
    for (0..FOCUS_GRANT_COMBO_COUNT) |i| {
        _ = win32.UnregisterHotKey(hwnd, FOCUS_GRANT_ID_BASE + @as(c_int, @intCast(i)));
    }
    g_focus_grant_hwnd = null;
}

/// Returns false if id isn't the conduit hotkey, so the caller can dispatch it normally.
pub fn handleWmHotkey(id: c_int) bool {
    if (id < FOCUS_GRANT_ID_BASE or id >= FOCUS_GRANT_ID_BASE + @as(c_int, @intCast(FOCUS_GRANT_COMBO_COUNT))) return false;

    const target = g_focus_grant_target orelse return true;
    g_focus_grant_target = null;
    // Worth one immediate retry rather than leaving the user stuck on the wrong window.
    if (!switchTo(target, g_focus_grant_options)) {
        const has_switched = switchTo(target, g_focus_grant_options);
        slog.debug("Conduit retried the switch to {*}: {s}", .{ target, if (has_switched) "switched" else "failed again" });
    } else {
        slog.debug("Conduit switched to {*} after the direct call failed", .{target});
    }
    _ = win32.SetFocus(target);
    return true;
}

/// Tries a direct call, which works after fresh input such as a thumbnail click, falling back on the conduit hotkey, which hook-dispatched hotkeys need.
pub fn forceSetForegroundWindow(target_hwnd: win32.HWND, options: Options) void {
    const has_switched = switchTo(target_hwnd, options);
    _ = win32.SetFocus(target_hwnd);

    // Once the direct call has worked, a busy client could act on a second request late, taking focus back after the user has moved on.
    g_focus_grant_target = if (has_switched) null else target_hwnd;
    slog.debug("Switch to {*}: direct call {s}, foreground now {?*}, locked {}", .{ target_hwnd, if (has_switched) "worked" else "failed", win32.GetForegroundWindow(), g_is_locked });
    g_focus_grant_options = options;
    // keybd_event only injects this vk, so held modifiers stay held and still match a registration.
    win32.keybd_event(@intCast(FOCUS_GRANT_VK), 0, 0, 0);
    win32.keybd_event(@intCast(FOCUS_GRANT_VK), 0, win32.KEYEVENTF_KEYUP, 0);
}

/// SetForegroundWindow for the app's own windows, which the lock would otherwise refuse.
pub fn setForegroundWindow(hwnd: win32.HWND) bool {
    unlock();
    return win32.toBool(win32.SetForegroundWindow(hwnd));
}

/// Call once focus is outside the clients the lock is for.
pub fn unlock() void {
    if (!g_is_locked) return;
    g_is_locked = false;
    _ = win32.LockSetForegroundWindow(win32.LSFW_UNLOCK);
}

fn switchTo(target_hwnd: win32.HWND, options: Options) bool {
    if (!setForegroundWindow(target_hwnd)) return false;
    if (options.locks) lock();
    return true;
}

fn lock() void {
    if (!win32.toBool(win32.LockSetForegroundWindow(win32.LSFW_LOCK))) {
        slog.debug("Failed to lock the foreground after a switch: error {d}", .{win32.GetLastError()});
        return;
    }
    g_is_locked = true;
}
