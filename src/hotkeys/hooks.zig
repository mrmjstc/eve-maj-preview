//! The registered hotkeys as one set of bindings: on Windows the keyboard and mouse hooks, a key going to the hook that sees it; on X11 the key grabs.
const std = @import("std");
const builtin = @import("builtin");
const mailbox_mod = @import("../platform/mailbox.zig");
const vk = @import("../platform/virtual_keys.zig");
const keyboard_hook = @import("keyboard_hook.zig");
const mouse_hook = @import("mouse_hook.zig");
const hook_bindings = @import("hook_bindings.zig");
const grab_bindings = @import("grab_bindings.zig");

const HookBindings = hook_bindings.HookBindings;

/// Once at startup, before hook_thread.start.
pub fn setAllocator(allocator: std.mem.Allocator) void {
    if (builtin.os.tag != .windows) return grab_bindings.setAllocator(allocator);
    keyboard_hook.bindings().setAllocator(allocator);
    mouse_hook.bindings().setAllocator(allocator);
}

/// The hook that sees `combined_vk` posts a match to `mailbox` as a hotkey event, installing itself on its first binding; logs its own failure.
pub fn register(mailbox: mailbox_mod.Mailbox, combined_vk: u32, id: c_int) !void {
    if (builtin.os.tag != .windows) return grab_bindings.register(mailbox, combined_vk, id);
    try bindingsFor(combined_vk).register(mailbox, combined_vk, id);
}

pub fn unregister(combined_vk: u32) void {
    if (builtin.os.tag != .windows) return grab_bindings.unregister(combined_vk);
    bindingsFor(combined_vk).unregister(combined_vk);
}

pub fn setExactModifiers(is_exact: bool) void {
    if (builtin.os.tag != .windows) return grab_bindings.setExactModifiers(is_exact);
    keyboard_hook.bindings().setExactModifiers(is_exact);
    mouse_hook.bindings().setExactModifiers(is_exact);
}

/// Safe to call even if nothing was ever registered.
pub fn unregisterAll() void {
    if (builtin.os.tag != .windows) return grab_bindings.unregisterAll();
    mouse_hook.bindings().unregisterAll();
    keyboard_hook.bindings().unregisterAll();
}

/// Pair with releaseHold: keeps the installed hooks while bindings are swapped, since removing one forgets the keys still held; X11's grabs need no hold.
pub fn hold() void {
    if (builtin.os.tag != .windows) return;
    mouse_hook.bindings().hold();
    keyboard_hook.bindings().hold();
}

pub fn releaseHold() void {
    if (builtin.os.tag != .windows) return;
    mouse_hook.bindings().releaseHold();
    keyboard_hook.bindings().releaseHold();
}

/// Call only once at true process shutdown, before hook_thread.stop, never from a reload path that may register() again.
pub fn deinit() void {
    if (builtin.os.tag != .windows) return grab_bindings.deinit();
    mouse_hook.bindings().deinit();
    keyboard_hook.bindings().deinit();
}

/// Main thread, per tick: logs the presses Windows' hook thread couldn't pass on since the last call; X11's grabs post from the main thread.
pub fn logFailedPosts() void {
    if (builtin.os.tag != .windows) return;
    hook_bindings.logFailedPosts();
}

/// Given each combo Windows' keyboard hook captures while the configuration window records, or null to stop; X11's recorder reads keys itself.
pub fn setKeyCapturedHandler(handler: ?*const fn (combo: u32) void) void {
    if (builtin.os.tag != .windows) return;
    keyboard_hook.g_on_key_captured = handler;
}

/// Only Windows' keyboard hook posts key_captured; X11's key recorder reads keys itself.
pub fn onKeyCaptured(combo: u32) void {
    if (builtin.os.tag != .windows) return;
    keyboard_hook.onKeyCaptured(combo);
}

fn bindingsFor(combined_vk: u32) *HookBindings {
    return if (vk.isMouseHookVk(vk.extractVk(combined_vk))) mouse_hook.bindings() else keyboard_hook.bindings();
}
