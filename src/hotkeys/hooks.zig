//! The keyboard and mouse hooks as one set of bindings: a key goes to the hook that sees it, and the rest to both.
const std = @import("std");
const mailbox_mod = @import("../platform/mailbox.zig");
const vk = @import("../platform/virtual_keys.zig");
const keyboard_hook = @import("keyboard_hook.zig");
const mouse_hook = @import("mouse_hook.zig");
const hook_bindings = @import("hook_bindings.zig");

const HookBindings = hook_bindings.HookBindings;

/// Once at startup, before hook_thread.start.
pub fn setAllocator(allocator: std.mem.Allocator) void {
    keyboard_hook.bindings().setAllocator(allocator);
    mouse_hook.bindings().setAllocator(allocator);
}

/// The hook that sees `combined_vk` posts a match to `mailbox` as a hotkey event, installing itself on its first binding; logs its own failure.
pub fn register(mailbox: mailbox_mod.Mailbox, combined_vk: u32, id: c_int) !void {
    try bindingsFor(combined_vk).register(mailbox, combined_vk, id);
}

pub fn unregister(combined_vk: u32) void {
    bindingsFor(combined_vk).unregister(combined_vk);
}

pub fn setExactModifiers(is_exact: bool) void {
    keyboard_hook.bindings().setExactModifiers(is_exact);
    mouse_hook.bindings().setExactModifiers(is_exact);
}

/// Safe to call even if nothing was ever registered.
pub fn unregisterAll() void {
    mouse_hook.bindings().unregisterAll();
    keyboard_hook.bindings().unregisterAll();
}

/// Pair with releaseHold: keeps the installed hooks while bindings are swapped, since removing one forgets the keys still held.
pub fn hold() void {
    mouse_hook.bindings().hold();
    keyboard_hook.bindings().hold();
}

pub fn releaseHold() void {
    mouse_hook.bindings().releaseHold();
    keyboard_hook.bindings().releaseHold();
}

/// Call only once at true process shutdown, before hook_thread.stop, never from a reload path that may register() again.
pub fn deinit() void {
    mouse_hook.bindings().deinit();
    keyboard_hook.bindings().deinit();
}

fn bindingsFor(combined_vk: u32) *HookBindings {
    return if (vk.isMouseHookVk(vk.extractVk(combined_vk))) mouse_hook.bindings() else keyboard_hook.bindings();
}
