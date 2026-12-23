//! Starting the app when the user signs in: Windows' Run registry key, an XDG autostart entry on Linux, or a login item on macOS.
const std = @import("std");
const builtin = @import("builtin");

const impl = switch (builtin.target.os.tag) {
    .windows => @import("windows/run_on_startup.zig"),
    .linux => @import("linux/run_on_startup.zig"),
    .macos => @import("macos/run_on_startup.zig"),
    else => @compileError("Unsupported OS"),
};

/// The entry runs as the user signs in to Windows, which the setting's wording names; false for a desktop's autostart and a login item.
pub const STARTS_WITH_WINDOWS: bool = impl.STARTS_WITH_WINDOWS;

/// Adds the startup entry, pointing at this executable, or removes it; logs its own failures.
pub fn apply(allocator: std.mem.Allocator, io: std.Io, is_enabled: bool) void {
    impl.apply(allocator, io, is_enabled);
}
