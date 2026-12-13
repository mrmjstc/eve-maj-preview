//! Starting the app when the user signs in: Windows' Run registry key, or an XDG autostart entry on Linux.
const builtin = @import("builtin");

const impl = switch (builtin.os.tag) {
    .windows => @import("windows/run_on_startup.zig"),
    else => @import("linux/run_on_startup.zig"),
};

/// Adds the startup entry, pointing at this executable, or removes it; logs its own failures.
pub const apply = impl.apply;
