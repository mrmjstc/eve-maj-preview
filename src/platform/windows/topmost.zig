//! Keeps the app's topmost windows in order: the settings window first, then the panel kept in front, then the thumbnails and other panels, all behind an open menu or Explorer's taskbar in use.
const std = @import("std");
const win32 = @import("win32.zig");

/// Any menu, the tray icon's included, and the shadow Windows draws behind it.
const MENU_CLASSES = [_][]const u8{ "#32768", "SysShadow" };
/// Explorer's, on the primary monitor and on the others.
const TASKBAR_CLASSES = [_][]const u8{ "Shell_TrayWnd", "Shell_SecondaryTrayWnd" };
/// Explorer's popup of hidden tray icons, on Windows 10 and on 11.
const FLYOUT_CLASSES = [_][]const u8{ "NotifyIconOverflowWindow", "TopLevelWindowForOverflowXamlIsland" };
/// Far past any real desktop's few hundred top-level windows, so only a walk looping through a z-order change reaches it.
const MAX_WALKED_WINDOWS = 10_000;

/// The settings window while it's open and Always on Top; main thread only.
var g_ceiling: ?win32.HWND = null;
/// The panel kept above the thumbnails and other panels while it's on top; main thread only.
var g_front: ?win32.HWND = null;
/// The taskbar raiseTaskbar made topmost, until it's put back; main thread only.
var g_raised_taskbar: ?win32.HWND = null;

/// Null once the window closes or Always on Top is turned off.
pub fn setCeiling(hwnd: ?win32.HWND) void {
    g_ceiling = hwnd;
}

pub fn setFront(hwnd: win32.HWND) void {
    g_front = hwnd;
}

/// Call once the panel closes or stops being kept in front; does nothing if another panel has taken its place.
pub fn dropFront(hwnd: win32.HWND) void {
    if (g_front == hwnd) g_front = null;
}

/// What to insert a window after to top the band: the app's open menu, or Explorer's taskbar and flyouts in use, else HWND_TOPMOST.
pub fn insertAfter() win32.HWND {
    var lowest_in_front = win32.HWND_TOPMOST;
    var is_in_use = isExplorerFocused();
    var next = win32.GetTopWindow(null);
    for (0..MAX_WALKED_WINDOWS) |_| {
        const hwnd = next orelse break;
        next = win32.GetWindow(hwnd, win32.GW_HWNDNEXT);
        if (!win32.isWindowVisible(hwnd) or !win32.isWindowTopmost(hwnd)) continue;
        if (win32.isOwnProcessWindow(hwnd)) {
            // Explorer's windows below one of ours, such as a taskbar a panel lies over, aren't in front.
            if (!isOfClass(hwnd, &MENU_CLASSES)) break;
            is_in_use = true;
        } else if (!is_in_use or !win32.isExplorerOwned(hwnd)) {
            // Never another app's, as Windows refuses to place a window behind an elevated one's.
            // Explorer's only count once something is in use, and asking whose a window is takes far longer than the walk.
            continue;
        }
        lowest_in_front = hwnd;
    }
    return if (is_in_use) lowest_in_front else win32.HWND_TOPMOST;
}

/// To the top of the topmost band, as insertAfter has it.
pub fn raise(hwnd: win32.HWND) void {
    _ = win32.SetWindowPos(hwnd, insertAfter(), 0, 0, 0, 0, win32.SWP_NOMOVE | win32.SWP_NOSIZE | win32.SWP_NOACTIVATE);
}

/// Call after a window meant to be seen over everything but the settings window, such as a panel's menu, went to the top of the topmost band.
pub fn restoreCeiling() void {
    raise(g_ceiling orelse return);
}

/// Call after a thumbnail or panel went to the top of the topmost band; the order among them stays as it was.
pub fn restoreFront() void {
    if (g_front) |hwnd| raise(hwnd);
    restoreCeiling();
}

/// ShowWindow for a hidden thumbnail or panel, which Windows may show at the very top of the band.
pub fn show(hwnd: win32.HWND, show_command: c_int) void {
    if (show_command == win32.SW_HIDE) {
        _ = win32.ShowWindow(hwnd, show_command);
        return;
    }
    const insert_after = if (win32.isWindowTopmost(hwnd)) insertAfter() else win32.HWND_TOPMOST;
    if (insert_after == win32.HWND_TOPMOST) {
        _ = win32.ShowWindow(hwnd, show_command);
    } else {
        _ = win32.SetWindowPos(hwnd, insert_after, 0, 0, 0, 0, win32.SWP_NOMOVE | win32.SWP_NOSIZE | win32.SWP_NOACTIVATE | win32.SWP_SHOWWINDOW);
    }
    restoreFront();
}

/// If `hwnd` is Explorer's taskbar or tray flyout, makes it topmost again, as Explorer keeps neither so while a fullscreen client is open.
pub fn raiseTaskbar(hwnd: win32.HWND) void {
    const is_taskbar = isOfClass(hwnd, &TASKBAR_CLASSES);
    if (!is_taskbar and !isOfClass(hwnd, &FLYOUT_CLASSES)) return;
    if (win32.isWindowTopmost(hwnd)) return;
    // A flyout closes as it loses focus, so it needs no putting back.
    if (is_taskbar) {
        lowerTaskbar(win32.HWND_NOTOPMOST);
        g_raised_taskbar = hwnd;
    }
    restack(hwnd, win32.HWND_TOPMOST);
}

/// Puts the taskbar raiseTaskbar raised behind `insert_after`, as Explorer leaves it there when focus returns to the client it came from.
pub fn lowerTaskbar(insert_after: win32.HWND) void {
    const hwnd = g_raised_taskbar orelse return;
    g_raised_taskbar = null;
    restack(hwnd, insert_after);
}

/// For Explorer's windows: async, so a hung Explorer can't hold up the app.
fn restack(hwnd: win32.HWND, insert_after: win32.HWND) void {
    _ = win32.SetWindowPos(hwnd, insert_after, 0, 0, 0, 0, win32.SWP_NOMOVE | win32.SWP_NOSIZE | win32.SWP_NOACTIVATE | win32.SWP_ASYNCWINDOWPOS);
}

/// Its taskbar or a flyout, not the desktop or a folder; no foreground counts too, as focus may be on its way to one.
fn isExplorerFocused() bool {
    const foreground = win32.GetForegroundWindow() orelse return true;
    return win32.isWindowTopmost(foreground) and win32.isExplorerOwned(foreground);
}

fn isOfClass(hwnd: win32.HWND, classes: []const []const u8) bool {
    var class_buffer: [64]u8 = undefined;
    const class_name = win32.className(hwnd, &class_buffer) orelse return false;
    for (classes) |class| {
        if (std.mem.eql(u8, class_name, class)) return true;
    }
    return false;
}
