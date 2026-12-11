//! The app's own window messages, each kept unique here.
const std = @import("std");
const win32 = @import("platform/win32.zig");
const mailbox = @import("platform/mailbox.zig");

pub const WM_TRAYICON = win32.WM_USER + 1;
/// Posted to the hotkey hook thread, with a request in lParam.
pub const WM_HOOK_REQUEST = win32.WM_APP + 20;

comptime {
    const message_ids = [_]win32.UINT{ WM_TRAYICON, WM_HOOK_REQUEST, mailbox.WM_MAILBOX };
    for (message_ids, 0..) |id, index| {
        if (std.mem.findScalar(win32.UINT, message_ids[index + 1 ..], id) != null) @compileError(std.fmt.comptimePrint("window message {d} is defined twice", .{id}));
    }
}
