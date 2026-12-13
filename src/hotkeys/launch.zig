//! Hotkeys that switch to another app or open a URL.
const std = @import("std");
const builtin = @import("builtin");
const win32 = @import("../platform/win32.zig");
const focus_grant = @import("../platform/focus_grant.zig");
const mailbox_mod = @import("../platform/mailbox.zig");
const shell = @import("../platform/shell.zig");
const window_id = @import("../platform/window_id.zig");
const window_scan = @import("../platform/window_scan.zig");
const config = @import("../config.zig");
const global_config = @import("../config/global.zig");
const cycle_order = @import("cycle_order.zig");
const paste_upload = @import("paste_upload.zig");
const log = @import("../log.zig");

const WindowId = window_id.WindowId;
const slog = log.Scoped("hotkeys");

const FindByExecutableContext = struct {
    executable_name: []const u8,
    found: ?WindowId = null,
};

/// Clears `last_non_eve_foreground` if the window it names has since closed.
pub fn returnToLastApp(last_non_eve_foreground: *?WindowId) void {
    const target = last_non_eve_foreground.* orelse {
        slog.debug("Return to last app hotkey pressed - no previous non-EVE window recorded", .{});
        return;
    };

    if (!target.exists()) {
        slog.debug("Return to last app hotkey pressed - previous window no longer exists", .{});
        last_non_eve_foreground.* = null;
        return;
    }

    slog.info("Return to last app hotkey pressed", .{});
    focusWindow(target);
}

pub fn activateApp(global_settings: *const config.Global, app_index: usize) void {
    if (app_index >= global_settings.app_hotkeys.items.len) {
        slog.err("Failed to activate app: hotkey index {} is out of range", .{app_index});
        return;
    }
    const app_hotkey = global_settings.app_hotkeys.items[app_index];

    const target = findWindowByExecutable(app_hotkey.executable_name) orelse {
        slog.debug("Activate app hotkey pressed - no running window found for {s}", .{app_hotkey.executable_name});
        return;
    };

    slog.info("Activate app hotkey pressed: {s}", .{app_hotkey.executable_name});
    focusWindow(target);
}

/// Steps through the App Hotkeys list, in its order, to the next app with a running window: on from the app in front, else from the list's start or end.
pub fn cycleApps(global_settings: *const config.Global, is_forward: bool) void {
    const apps = global_settings.app_hotkeys.items;
    const current = foregroundAppIndex(apps);
    var it: cycle_order.CycleOrder = .init(current, apps.len, .{ .is_forward = is_forward });
    while (it.next()) |index| {
        const name = apps[index].executable_name;
        if (name.len == 0) continue;
        // The list can name the app in front more than once.
        if (current) |current_index| {
            if (std.ascii.eqlIgnoreCase(apps[current_index].executable_name, name)) continue;
        }
        const target = findWindowByExecutable(name) orelse continue;
        slog.info("Cycle apps hotkey pressed ({s}): {s}", .{ cycle_order.directionName(is_forward), name });
        focusWindow(target);
        return;
    }
    slog.debug("Cycle apps hotkey pressed - no other app in the App Hotkeys list is running", .{});
}

/// `mailbox`: where a clipboard upload posts its page to be copied; null skips the copy.
pub fn openUrl(allocator: std.mem.Allocator, mailbox: ?mailbox_mod.Mailbox, global_settings: *const config.Global, url_index: usize) void {
    if (url_index >= global_settings.url_hotkeys.items.len) {
        slog.err("Failed to open URL: hotkey index {} is out of range", .{url_index});
        return;
    }
    const url_hotkey = global_settings.url_hotkeys.items[url_index];
    if (url_hotkey.url.len == 0) {
        slog.debug("Open URL hotkey pressed - no URL set", .{});
        return;
    }
    if (!win32.isWebUrl(url_hotkey.url)) {
        slog.warn("Failed to open URL '{s}': only http:// and https:// links open", .{url_hotkey.url});
        return;
    }

    if (url_hotkey.upload_clipboard) {
        slog.info("Open URL hotkey pressed (uploading clipboard): {s}", .{url_hotkey.url});
        paste_upload.uploadClipboardAndOpenAsync(allocator, mailbox, url_hotkey.url);
        return;
    }

    slog.info("Open URL hotkey pressed: {s}", .{url_hotkey.url});
    shell.openUrl(url_hotkey.url) catch |err| slog.err("Failed to open URL '{s}': {}", .{ url_hotkey.url, err });
}

fn findByExecutable(context_pointer: *anyopaque, window: WindowId) void {
    const context: *FindByExecutableContext = @ptrCast(@alignCast(context_pointer));
    if (context.found != null or !window_scan.isShown(window)) return;
    var executable_path_buffer: [window_scan.MAX_PATH_LENGTH:0]u8 = undefined;
    const executable_name = executableName(window, &executable_path_buffer) orelse return;
    if (std.ascii.eqlIgnoreCase(executable_name, context.executable_name)) context.found = window;
}

/// The first shown top-level window `executable_name` runs, which is the frontmost where the OS lists them front to back.
fn findWindowByExecutable(executable_name: []const u8) ?WindowId {
    var context: FindByExecutableContext = .{ .executable_name = executable_name };
    window_scan.forEachTopLevel(&context, findByExecutable) catch |err| {
        slog.warn("Failed to list the windows to find '{s}': {}", .{ executable_name, err });
        return null;
    };
    return context.found;
}

/// The program's file name without its folder; null if the process can't be queried.
fn executableName(window: WindowId, buffer: *[window_scan.MAX_PATH_LENGTH:0]u8) ?[]const u8 {
    const process_id = window_scan.processId(window);
    if (process_id == 0) return null;
    const path = window_scan.executablePath(process_id, buffer) orelse return null;
    // A Wine program's is a Windows path, with backslashes even on Linux.
    const name_start = if (std.mem.findLastAny(u8, path, "/\\")) |separator_index| separator_index + 1 else 0;
    return path[name_start..];
}

/// Restored if it's minimized.
fn focusWindow(target: WindowId) void {
    if (builtin.os.tag != .windows) {
        target.takeForeground() catch |err| slog.warn("Failed to bring the app's window forward: {}", .{err});
        return;
    }
    const hwnd = target.toHwnd();
    if (win32.isWindowIconic(hwnd)) _ = win32.ShowWindowAsync(hwnd, win32.SW_RESTORE);
    focus_grant.forceSetForegroundWindow(hwnd, .{});
}

/// The first App Hotkeys entry for the foreground window's executable, or null when it's none of them.
fn foregroundAppIndex(apps: []const global_config.AppHotkey) ?usize {
    const foreground = WindowId.foreground() orelse return null;
    var executable_path_buffer: [window_scan.MAX_PATH_LENGTH:0]u8 = undefined;
    const executable_name = executableName(foreground, &executable_path_buffer) orelse return null;
    for (apps, 0..) |app, index| {
        if (std.ascii.eqlIgnoreCase(app.executable_name, executable_name)) return index;
    }
    return null;
}
