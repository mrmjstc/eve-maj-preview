//! Keyboard hotkeys through WH_KEYBOARD_LL, which unlike RegisterHotKey can bind a bare modifier; matches post hotkey events like mouse_hook.zig's, from hook_thread.zig's thread.
const std = @import("std");
const win32 = @import("../../platform/windows/win32.zig");
const mailbox_mod = @import("../../platform/mailbox.zig");
const vk = @import("../../platform/virtual_keys.zig");
const input_state = @import("../../platform/input_state.zig");
const hook_bindings = @import("hook_bindings.zig");
const press_rules = @import("../press_rules.zig");
const events = @import("../../events.zig");

const HookBindings = hook_bindings.HookBindings;

/// Hook thread only; pinned while the config dialog records, to capture combos Windows would act on first.
var g_hook: HookBindings = .{
    .hook_type = win32.WH_KEYBOARD_LL,
    .proc = lowLevelKeyboardProc,
    .name = "keyboard",
    .on_uninstall = releaseAll,
};
/// Hook thread only.
var g_presses: press_rules.KeyPresses = .{};
/// KBDLLHOOKSTRUCT.time of the latest key press passed on to a window, 0 before any; written by the hook thread.
var g_last_passed_press_ms: std.atomic.Value(u32) = .init(0);
/// Main thread only: given each combo the hook captures while the config dialog records; set by the dialog.
pub var g_on_key_captured: ?*const fn (combo: u32) void = null;

/// For windows.zig, which sends each binding to the hook that sees it.
pub fn bindings() *HookBindings {
    return &g_hook;
}

/// KBDLLHOOKSTRUCT.time of the latest key press a window got, 0 before any or while the hook is off.
pub fn lastPassedPressMs() u32 {
    return g_last_passed_press_ms.load(.monotonic);
}

/// Keeps the hook alive while the dialog records, reporting combos Windows would act on first, like Win or Alt+Tab, to `mailbox`.
pub fn armKeyCapture(mailbox: mailbox_mod.Mailbox) void {
    g_hook.pin(mailbox);
}

pub fn disarmKeyCapture() void {
    g_hook.unpin();
}

/// From the main loop's key_captured event.
pub fn onKeyCaptured(combo: u32) void {
    const on_key_captured = g_on_key_captured orelse return;
    on_key_captured(combo);
}

fn releaseAll() void {
    g_presses = .{};
}

fn isWinVk(vk_code: u32) bool {
    return vk_code == vk.VK_LWIN or vk_code == vk.VK_RWIN;
}

/// Combos Windows acts on itself (task switcher, window cycling, Start Menu), so a recording window never sees their key.
fn isSystemCombo(vk_code: u32, modifiers: u32) bool {
    return switch (vk_code) {
        vk.VK_TAB => modifiers & vk.MOD_ALT != 0,
        vk.VK_ESCAPE => modifiers & (vk.MOD_ALT | vk.MOD_CONTROL) != 0,
        else => false,
    };
}

/// While the dialog records: whether to swallow a first press, reporting a system combo to it.
fn captureSystemCombo(vk_code: u32) bool {
    if (!g_hook.is_pinned) return false;
    if (isWinVk(vk_code)) return true;
    const modifiers = input_state.heldModifiers();
    if (!isSystemCombo(vk_code, modifiers)) return false;
    postCapture(vk.combineKey(vk_code, modifiers));
    return true;
}

fn postCapture(combo: u32) void {
    const mailbox = g_hook.mailbox orelse return;
    events.AppEvent.post(.{ .key_captured = combo }, mailbox) catch hook_bindings.countFailedPost();
}

/// WH_KEYBOARD_LL reports the side-specific vk for Ctrl/Alt/Shift/Win (e.g. VK_LSHIFT), never the generic one.
fn normalizeModifierVk(raw_vk: u32) u32 {
    return switch (raw_vk) {
        vk.VK_LSHIFT, vk.VK_RSHIFT => vk.VK_SHIFT,
        vk.VK_LCONTROL, vk.VK_RCONTROL => vk.VK_CONTROL,
        vk.VK_LMENU, vk.VK_RMENU => vk.VK_MENU,
        vk.VK_LWIN, vk.VK_RWIN => vk.VK_LWIN,
        else => raw_vk,
    };
}

/// A bare-modifier trigger's own bit, excluded from the held-modifiers mask since GetAsyncKeyState already reflects it as down.
fn selfModifierBit(base_vk: u32) u32 {
    return switch (base_vk) {
        vk.VK_CONTROL => vk.MOD_CONTROL,
        vk.VK_MENU => vk.MOD_ALT,
        vk.VK_SHIFT => vk.MOD_SHIFT,
        vk.VK_LWIN => vk.MOD_WIN,
        else => 0,
    };
}

fn dispatchIfBound(raw_vk: u32, is_repeat: bool) bool {
    if (g_presses.isShiftedNavigation(raw_vk)) {
        if (vk.numpadForNavigation(raw_vk)) |numpad| return g_hook.dispatch(numpad, input_state.heldModifiers() | vk.MOD_SHIFT, is_repeat);
    }
    const base_vk = normalizeModifierVk(raw_vk);
    return g_hook.dispatch(base_vk, input_state.heldModifiers() & ~selfModifierBit(base_vk), is_repeat);
}

/// Whether to swallow it; a repeat follows its press even if the key's binding changed meanwhile.
fn onKeyDown(vk_code: u8, is_shifted_numpad: bool) bool {
    switch (g_presses.keyDown(vk_code, is_shifted_numpad)) {
        .pass => return false,
        .repeat => {
            _ = dispatchIfBound(vk_code, true);
            return true;
        },
        .first => {
            const is_swallowed = captureSystemCombo(vk_code) or dispatchIfBound(vk_code, false);
            g_presses.decide(vk_code, is_swallowed);
            return is_swallowed;
        },
    }
}

/// Whether to swallow it; see press_rules.KeyPresses.keyUp.
fn onKeyUp(vk_code: u8) bool {
    if (g_hook.is_pinned and isWinVk(vk_code)) postCapture(vk.combineKey(vk.VK_LWIN, input_state.heldModifiers() & ~vk.MOD_WIN));
    return g_presses.keyUp(vk_code);
}

fn lowLevelKeyboardProc(nCode: c_int, wParam: win32.WPARAM, lParam: win32.LPARAM) callconv(.c) win32.LRESULT {
    // A negative nCode must go straight to CallNextHookEx, untouched.
    if (nCode == win32.HC_ACTION) {
        const info = win32.lparamToPointer(win32.KBDLLHOOKSTRUCT, lParam);
        if (info.vkCode < g_presses.presses.len) {
            const event: press_rules.KeyEvent = .{
                .vk_code = @intCast(info.vkCode),
                .is_key_up = wParam == win32.WM_KEYUP or wParam == win32.WM_SYSKEYUP,
                .is_extended = info.flags & win32.LLKHF_EXTENDED != 0,
                .timestamp_ms = info.time,
            };
            const is_swallowed = switch (wParam) {
                win32.WM_KEYDOWN, win32.WM_SYSKEYDOWN => onKeyDown(event.vk_code, g_presses.isShiftedNumpad(event)),
                win32.WM_KEYUP, win32.WM_SYSKEYUP => onKeyUp(event.vk_code),
                else => false,
            };
            g_presses.noteEvent(event);
            if (is_swallowed) return 1;
            if (!event.is_key_up) g_last_passed_press_ms.store(info.time, .monotonic);
        }
    }
    return win32.CallNextHookEx(null, nCode, wParam, lParam);
}
