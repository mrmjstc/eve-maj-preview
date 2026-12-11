//! The notification-area icon and its right-click menu: Shell_NotifyIconA on Windows, an XEmbed tray icon on X11; what the menu lists is `tray/menu.zig`'s.
const builtin = @import("builtin");

const impl = switch (builtin.os.tag) {
    .windows => @import("tray/windows.zig"),
    else => @import("tray/x11.zig"),
};

pub const Icon = impl.Icon;
