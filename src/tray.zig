//! The notification-area icon and its right-click menu: Shell_NotifyIconA on Windows, a StatusNotifierItem or XEmbed icon on Linux; what the menu lists is `tray/menu.zig`'s.
const std = @import("std");
const builtin = @import("builtin");
const clock = @import("platform/clock.zig");

const impl = switch (builtin.target.os.tag) {
    .windows => @import("tray/windows.zig"),
    .linux => @import("tray/x11.zig"),
    .macos => @import("tray/macos.zig"),
    else => @compileError("Unsupported OS"),
};

/// The window that takes the icon's messages: App's timer window on Windows; nothing on Linux, where the icon makes its own.
pub const Owner = impl.Owner;

/// Must stay put once made, as its open menu points back at it on Linux; each OS's own messages reach `impl` from its entry point.
pub const Icon = struct {
    impl: impl.Icon,

    /// Fails only without an icon to show; a tray that isn't ready yet is tried again from the tick.
    pub fn init(allocator: std.mem.Allocator, owner: Owner) !Icon {
        return .{ .impl = try .init(allocator, owner) };
    }

    pub fn deinit(self: *Icon) void {
        self.impl.deinit();
    }

    /// From the tick: shows the icon again if the tray lost it, or started or restarted since, at most every few seconds.
    pub fn retryIfMissing(self: *Icon, now: clock.Ticks) void {
        self.impl.retryIfMissing(now);
    }
};
