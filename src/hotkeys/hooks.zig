//! The registered hotkeys as one set of bindings: on Windows the keyboard and mouse hooks, a key going to the hook that sees it; on X11 the key grabs.
const std = @import("std");
const builtin = @import("builtin");
const mailbox_mod = @import("../platform/mailbox.zig");
const scout = @import("../clients/scout.zig");

const Mailbox = mailbox_mod.Mailbox;

const impl = switch (builtin.target.os.tag) {
    .windows => @import("windows.zig"),
    .linux => @import("x11.zig"),
    .macos => @import("macos.zig"),
    else => @compileError("Unsupported OS"),
};

/// For require-EVE-focus: lets keys through to the app in front while EVE isn't; one per hotkey manager.
pub const FocusSync = struct {
    impl: impl.FocusSync = .{},

    /// Per tick and at each focus change; `exempt_id`'s binding works anywhere, so suspend can be undone outside EVE.
    pub fn sync(self: *FocusSync, is_required: bool, exempt_id: c_int, windows: []const scout.EveWindow) void {
        self.impl.sync(is_required, exempt_id, windows);
    }
};

/// Once at startup, before hook_thread.start; `allocator` must outlive deinit.
pub fn setAllocator(allocator: std.mem.Allocator) void {
    impl.setAllocator(allocator);
}

/// Posts the combo's matches to `mailbox` as hotkey events; logs its own failure.
pub fn register(mailbox: Mailbox, combined_vk: u32, id: c_int) !void {
    try impl.register(mailbox, combined_vk, id);
}

pub fn unregister(combined_vk: u32) void {
    impl.unregister(combined_vk);
}

pub fn setExactModifiers(is_exact: bool) void {
    impl.setExactModifiers(is_exact);
}

/// Safe to call even if nothing was ever registered.
pub fn unregisterAll() void {
    impl.unregisterAll();
}

/// Pair with releaseHold: keeps Windows' hooks installed while bindings are swapped, since removing one forgets the keys still held.
pub fn hold() void {
    impl.hold();
}

pub fn releaseHold() void {
    impl.releaseHold();
}

/// Call only once at true process shutdown, before hook_thread.stop, never from a reload path that may register() again.
pub fn deinit() void {
    impl.deinit();
}

/// Main thread, per tick: logs the presses Windows' hook thread couldn't pass on since the last call.
pub fn logFailedPosts() void {
    impl.logFailedPosts();
}

/// Given each combo Windows' keyboard hook captures while the configuration window records, or null to stop.
pub fn setKeyCapturedHandler(handler: ?*const fn (combo: u32) void) void {
    impl.setKeyCapturedHandler(handler);
}

/// From the main loop's key_captured event, which only Windows' keyboard hook posts.
pub fn onKeyCaptured(combo: u32) void {
    impl.onKeyCaptured(combo);
}

/// Keeps Windows' keyboard hook installed while the configuration window records, reporting the combos it would otherwise act on first to `mailbox`.
pub fn armKeyCapture(mailbox: Mailbox) void {
    impl.armKeyCapture(mailbox);
}

pub fn disarmKeyCapture() void {
    impl.disarmKeyCapture();
}

/// When the latest key press reached a window, in the low-level hook's 32-bit tick count; 0 before any, and always on X11.
pub fn lastPassedPressMs() u32 {
    return impl.lastPassedPressMs();
}
