//! The foreground's changes, through an EVENT_SYSTEM_FOREGROUND WinEvent hook.
const win32 = @import("../win32.zig");
const foreground_watch = @import("../foreground_watch.zig");
const window_id = @import("../window_id.zig");

const Handler = foreground_watch.Handler;
const WindowId = window_id.WindowId;

pub const ForegroundWatch = struct {
    hook: win32.HWINEVENTHOOK,

    pub fn start(handler: Handler) !ForegroundWatch {
        const hook = win32.setWinEventHook(win32.EVENT_SYSTEM_FOREGROUND, foregroundProc) orelse return error.SetHookFailed;
        g_handler = handler;
        return .{ .hook = hook };
    }

    pub fn stop(self: *const ForegroundWatch) void {
        _ = win32.UnhookWinEvent(self.hook);
        g_handler = null;
    }
};

/// Set while a watch runs; main thread only.
var g_handler: ?Handler = null;

fn foregroundProc(_: win32.HWINEVENTHOOK, _: win32.DWORD, event_hwnd: ?win32.HWND, _: win32.LONG, _: win32.LONG, _: win32.DWORD, _: win32.DWORD) callconv(.c) void {
    const handler = g_handler orelse return;
    handler(WindowId.fromOptionalHwnd(event_hwnd));
}
