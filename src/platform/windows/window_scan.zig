//! Windows' side of finding client windows: walking the top-level windows, what each one is, and WinEvent hooks for renames, minimizes and closes.
const win32 = @import("../win32.zig");
const window_id = @import("../window_id.zig");
const window_scan = @import("../window_scan.zig");
const log = @import("../../log.zig");

const Reports = window_scan.Reports;
const WindowId = window_id.WindowId;
const slog = log.Scoped("window_scan");

pub const HAS_CLASS_NAMES = true;
pub const MAX_CLASS_NAME_LENGTH = 64;
pub const MAX_PATH_LENGTH = win32.MAX_PATH;
pub const MAX_DISPLAY_TITLE_LENGTH = win32.WINDOW_TITLE_MAX_UNITS * 3;
/// Far past any real desktop's few hundred top-level windows, so only a walk looping through a z-order change reaches it.
const MAX_WALKED_WINDOWS = 10_000;

/// Hears one process's windows being renamed, minimized or closed, through setReports' functions.
pub const ProcessWatch = struct {
    name_change: ?win32.HWINEVENTHOOK,
    destroy: ?win32.HWINEVENTHOOK,
    minimize: ?win32.HWINEVENTHOOK,

    pub fn start(window: WindowId, process_id: u32) ProcessWatch {
        _ = window;
        return .{
            .name_change = win32.setWinEventHookForProcess(win32.EVENT_OBJECT_NAMECHANGE, nameChangeCallback, process_id),
            .destroy = win32.setWinEventHookForProcess(win32.EVENT_OBJECT_DESTROY, windowDestroyCallback, process_id),
            .minimize = win32.setWinEventRangeHookForProcess(win32.EVENT_SYSTEM_MINIMIZESTART, win32.EVENT_SYSTEM_MINIMIZEEND, minimizeCallback, process_id),
        };
    }

    pub fn stop(self: ProcessWatch) void {
        if (self.name_change) |hook| _ = win32.UnhookWinEvent(hook);
        if (self.destroy) |hook| _ = win32.UnhookWinEvent(hook);
        if (self.minimize) |hook| _ = win32.UnhookWinEvent(hook);
    }

    /// False leaves the caller to re-read titles itself.
    pub fn hearsRenames(self: ProcessWatch) bool {
        return self.name_change != null;
    }

    pub fn hearsDestroys(self: ProcessWatch) bool {
        return self.destroy != null;
    }

    pub fn hearsMinimizes(self: ProcessWatch) bool {
        return self.minimize != null;
    }
};

const Walk = struct {
    context: *anyopaque,
    visit: *const fn (*anyopaque, WindowId) void,
};

/// Set by setReports, for the hook callbacks alone.
var g_reports: ?Reports = null;

/// Null stops reporting; main thread only.
pub fn setReports(reports: ?Reports) void {
    g_reports = reports;
}

/// Each top-level window, front to back when it can; `visit` gets `context` and the window.
pub fn forEachTopLevel(context: *anyopaque, visit: *const fn (*anyopaque, WindowId) void) !void {
    const walk: Walk = .{ .context = context, .visit = visit };
    if (walkTopLevel(&walk)) return;
    slog.debug("Window walk cut short, scanning with EnumWindows instead", .{});
    if (!win32.toBool(win32.EnumWindows(enumWindowsCallback, win32.ptrToLparam(&walk)))) return error.EnumWindowsFailed;
}

pub fn isShown(window: WindowId) bool {
    return win32.isWindowVisible(window.toHwnd());
}

/// Null if it couldn't be read.
pub fn className(window: WindowId, buffer: *[MAX_CLASS_NAME_LENGTH:0]u8) ?[]const u8 {
    return win32.getClassName(window.toHwnd(), buffer);
}

pub fn processId(window: WindowId) u32 {
    var process_id: win32.DWORD = 0;
    _ = win32.GetWindowThreadProcessId(window.toHwnd(), &process_id);
    return process_id;
}

/// Null if the process can't be queried.
pub fn executablePath(process_id: u32, buffer: *[MAX_PATH_LENGTH:0]u8) ?[]const u8 {
    return win32.queryProcessExecutablePath(process_id, buffer);
}

/// error.MissingWindowTitle for a window without one.
pub fn title(window: WindowId, buffer: []u8) ![]const u8 {
    return win32.getWindowTitle(window.toHwnd(), buffer);
}

pub fn displayTitle(window: WindowId, buffer: *[MAX_DISPLAY_TITLE_LENGTH]u8) ?[]const u8 {
    return win32.getWindowTitleUtf8(window.toHwnd(), buffer);
}

/// UTC Unix seconds; null if the process can't be queried.
pub fn processStartSeconds(process_id: u32) ?i64 {
    const started = win32.processStartTime(process_id) orelse return null;
    return started.toUnixSeconds();
}

/// False if a window closing under it, or a loop through a z-order change, cut it short; the windows it reached are still visited.
fn walkTopLevel(walk: *const Walk) bool {
    // GetWindow sets an error only when the window it's asked about has gone, not at the end of the list.
    win32.SetLastError(0);
    var next = win32.GetTopWindow(null);
    var walked_count: usize = 0;
    while (next) |hwnd| : (walked_count += 1) {
        if (walked_count == MAX_WALKED_WINDOWS) return false;
        walk.visit(walk.context, .fromHwnd(hwnd));
        win32.SetLastError(0);
        next = win32.GetWindow(hwnd, win32.GW_HWNDNEXT);
    }
    return win32.GetLastError() == 0;
}

fn enumWindowsCallback(hwnd: win32.HWND, lParam: win32.LPARAM) callconv(.c) win32.BOOL {
    const walk = win32.lparamToPtr(Walk, lParam);
    walk.visit(walk.context, .fromHwnd(hwnd));
    return win32.TRUE;
}

fn nameChangeCallback(_: win32.HWINEVENTHOOK, _: win32.DWORD, event_hwnd: ?win32.HWND, id_object: win32.LONG, _: win32.LONG, _: win32.DWORD, _: win32.DWORD) callconv(.c) void {
    const hwnd = event_hwnd orelse return;
    // The main window only, not child controls.
    if (id_object != 0) return;
    const reports = g_reports orelse return;
    reports.renamed(.fromHwnd(hwnd));
}

fn minimizeCallback(_: win32.HWINEVENTHOOK, _: win32.DWORD, event_hwnd: ?win32.HWND, id_object: win32.LONG, _: win32.LONG, _: win32.DWORD, _: win32.DWORD) callconv(.c) void {
    const hwnd = event_hwnd orelse return;
    if (id_object != 0) return;
    const reports = g_reports orelse return;
    reports.minimized(.fromHwnd(hwnd));
}

fn windowDestroyCallback(_: win32.HWINEVENTHOOK, _: win32.DWORD, event_hwnd: ?win32.HWND, id_object: win32.LONG, _: win32.LONG, _: win32.DWORD, _: win32.DWORD) callconv(.c) void {
    const hwnd = event_hwnd orelse return;
    if (id_object != 0) return;
    const reports = g_reports orelse return;
    reports.destroyed(.fromHwnd(hwnd));
}
