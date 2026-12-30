//! A console allocated for the app, whose GUI subsystem has none.
const win32 = @import("win32.zig");
const debug_console = @import("../debug_console.zig");

const Shown = debug_console.Shown;

/// Hidden rather than freed, since a reallocated console would get a handle std's cached one doesn't match; under the log's mutex.
var g_has_console = false;
/// Set as the console is made; read by consoleCtrlHandler on the thread Windows runs it on.
var g_on_close: ?*const fn () void = null;

pub fn show(on_close: *const fn () void) !Shown {
    if (g_has_console) {
        if (win32.GetConsoleWindow()) |hwnd| _ = win32.ShowWindow(hwnd, win32.SW_SHOW);
        return .{};
    }
    if (!win32.toBool(win32.AllocConsole())) return error.AllocConsoleFailed;
    g_has_console = true;
    g_on_close = on_close;
    const close_watch_error: ?u32 = if (win32.toBool(win32.SetConsoleCtrlHandler(consoleCtrlHandler, win32.TRUE))) null else win32.GetLastError();
    return .{ .is_quick_edit_on = !disableQuickEdit(), .close_watch_error = close_watch_error };
}

pub fn hide() void {
    if (win32.GetConsoleWindow()) |hwnd| _ = win32.ShowWindow(hwnd, win32.SW_HIDE);
}

pub fn write(_: []const u8) bool {
    return false;
}

pub fn close() void {}

/// A click in a QuickEdit console starts a selection that blocks every console write until it ends; false if it stayed on.
fn disableQuickEdit() bool {
    const input = win32.GetStdHandle(win32.STD_INPUT_HANDLE) orelse return false;
    var mode: win32.DWORD = 0;
    if (!win32.toBool(win32.GetConsoleMode(input, &mode))) return false;
    return win32.toBool(win32.SetConsoleMode(input, (mode & ~win32.ENABLE_QUICK_EDIT_MODE) | win32.ENABLE_EXTENDED_FLAGS));
}

fn consoleCtrlHandler(ctrl_type: win32.DWORD) callconv(.c) win32.BOOL {
    switch (ctrl_type) {
        win32.CTRL_C_EVENT, win32.CTRL_BREAK_EVENT, win32.CTRL_CLOSE_EVENT, win32.CTRL_LOGOFF_EVENT, win32.CTRL_SHUTDOWN_EVENT => {
            if (g_on_close) |on_close| on_close();
        },
        else => {},
    }
    // Unhandled, so the event's default action (e.g. ending the process) still runs.
    return win32.FALSE;
}
