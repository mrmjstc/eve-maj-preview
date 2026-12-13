//! Windows' hotkeys: the low-level keyboard and mouse hooks on the hook thread, each key going to the hook that sees it.
const std = @import("std");
const mailbox_mod = @import("../platform/mailbox.zig");
const vk = @import("../platform/virtual_keys.zig");
const scout = @import("../clients/scout.zig");
const keyboard_hook = @import("windows/keyboard_hook.zig");
const mouse_hook = @import("windows/mouse_hook.zig");
const hook_bindings = @import("windows/hook_bindings.zig");
const log = @import("../log.zig");

const FocusFilter = hook_bindings.FocusFilter;
const HookBindings = hook_bindings.HookBindings;
const Mailbox = mailbox_mod.Mailbox;
const slog = log.Scoped("hotkeys");

pub const FocusSync = struct {
    /// What sync last handed the hook thread; null until it first does, so a recreated manager sends it again.
    sent: ?FocusFilter = null,

    pub fn sync(self: *FocusSync, is_required: bool, exempt_id: c_int, windows: []const scout.EveWindow) void {
        var filter: FocusFilter = .{ .is_required = is_required, .exempt_id = exempt_id };
        const is_complete = for (windows) |eve_window| {
            if (!filter.add(eve_window.window)) break false;
        } else true;
        if (self.sent) |*sent| {
            if (sent.eql(&filter)) return;
        }
        if (!is_complete) slog.warn("Failed to pass every window to the require-EVE-focus check: over {} tracked, so hotkeys pass through in the rest", .{filter.window_count});
        if (hook_bindings.setFocusFilter(filter)) self.sent = filter;
    }
};

pub fn setAllocator(allocator: std.mem.Allocator) void {
    keyboard_hook.bindings().setAllocator(allocator);
    mouse_hook.bindings().setAllocator(allocator);
}

pub fn register(mailbox: Mailbox, combined_vk: u32, id: c_int) !void {
    try bindingsFor(combined_vk).register(mailbox, combined_vk, id);
}

pub fn unregister(combined_vk: u32) void {
    bindingsFor(combined_vk).unregister(combined_vk);
}

pub fn setExactModifiers(is_exact: bool) void {
    keyboard_hook.bindings().setExactModifiers(is_exact);
    mouse_hook.bindings().setExactModifiers(is_exact);
}

pub fn unregisterAll() void {
    mouse_hook.bindings().unregisterAll();
    keyboard_hook.bindings().unregisterAll();
}

pub fn hold() void {
    mouse_hook.bindings().hold();
    keyboard_hook.bindings().hold();
}

pub fn releaseHold() void {
    mouse_hook.bindings().releaseHold();
    keyboard_hook.bindings().releaseHold();
}

pub fn deinit() void {
    mouse_hook.bindings().deinit();
    keyboard_hook.bindings().deinit();
}

pub fn logFailedPosts() void {
    hook_bindings.logFailedPosts();
}

pub fn setKeyCapturedHandler(handler: ?*const fn (combo: u32) void) void {
    keyboard_hook.g_on_key_captured = handler;
}

pub fn onKeyCaptured(combo: u32) void {
    keyboard_hook.onKeyCaptured(combo);
}

pub fn armKeyCapture(mailbox: Mailbox) void {
    keyboard_hook.armKeyCapture(mailbox);
}

pub fn disarmKeyCapture() void {
    keyboard_hook.disarmKeyCapture();
}

pub fn lastPassedPressMs() u32 {
    return keyboard_hook.lastPassedPressMs();
}

fn bindingsFor(combined_vk: u32) *HookBindings {
    return if (vk.isMouseHookVk(vk.extractVk(combined_vk))) mouse_hook.bindings() else keyboard_hook.bindings();
}
