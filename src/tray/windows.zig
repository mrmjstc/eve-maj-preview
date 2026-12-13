//! Windows' notification-area icon, through Shell_NotifyIconA, and its right-click menu as a Win32 popup menu.
const std = @import("std");
const win32 = @import("../platform/win32.zig");
const clock = @import("../platform/clock.zig");
const focus_grant = @import("../platform/windows/focus_grant.zig");
const app_mod = @import("../app.zig");
const knots_host = @import("../dialog/knots/host.zig");
const menu_mod = @import("menu.zig");
const messages = @import("../messages.zig");
const log = @import("../log.zig");

const App = app_mod.App;
const Entry = menu_mod.Entry;
const slog = log.Scoped("tray");

/// How often a missing icon is added again, in case Explorer's TaskbarCreated never arrives.
const RETRY_INTERVAL_MS: u64 = 5000;

pub const Icon = struct {
    hwnd: win32.HWND,
    icon_data: win32.NOTIFYICONDATAA,
    owns_icon: bool,
    commands: menu_mod.Commands,
    /// False until the notification area takes the icon, which it can't at logon or while Explorer restarts.
    is_shown: bool = false,
    last_show_attempt: clock.Ticks = .{},
    /// Explorer's TaskbarCreated message, or 0 if it couldn't be registered.
    taskbar_created_message: win32.UINT = 0,

    /// Fails only without an icon to show; a notification area that isn't ready yet is retried.
    pub fn init(allocator: std.mem.Allocator, hwnd: win32.HWND) !Icon {
        var tray: Icon = .{
            .hwnd = hwnd,
            .icon_data = std.mem.zeroes(win32.NOTIFYICONDATAA),
            .owns_icon = false,
            .commands = .init(allocator),
        };

        tray.icon_data.cbSize = @sizeOf(win32.NOTIFYICONDATAA);
        tray.icon_data.hWnd = hwnd;
        tray.icon_data.uID = 1;
        tray.icon_data.uFlags = win32.NIF_MESSAGE | win32.NIF_ICON | win32.NIF_TIP;
        tray.icon_data.uCallbackMessage = messages.WM_TRAYICON;

        const app_icon = win32.LoadImageA(win32.GetModuleHandleA(null), @ptrFromInt(win32.APP_ICON_ID), win32.IMAGE_ICON, 16, 16, 0);
        tray.icon_data.hIcon = if (app_icon) |icon| blk: {
            tray.owns_icon = true;
            break :blk @ptrCast(icon);
        } else blk: {
            slog.warn("Failed to load the app icon for the tray, using the default", .{});
            break :blk win32.LoadIconA(null, win32.IDI_APPLICATION) orelse {
                slog.err("Failed to load application icon", .{});
                return error.LoadIconFailed;
            };
        };
        errdefer if (tray.owns_icon) {
            _ = win32.DestroyIcon(tray.icon_data.hIcon);
        };

        const tip = "EVE-Maj Preview";
        @memcpy(tray.icon_data.szTip[0..tip.len], tip);
        tray.icon_data.szTip[tip.len] = 0;

        tray.listenForTaskbarCreated();
        tray.show();
        if (tray.is_shown) {
            slog.debug("System tray icon created", .{});
        } else {
            slog.warn("Failed to add the system tray icon, retrying until the notification area is ready", .{});
        }
        return tray;
    }

    pub fn deinit(self: *Icon) void {
        if (self.is_shown) _ = win32.Shell_NotifyIconA(win32.NIM_DELETE, &self.icon_data);
        if (self.owns_icon) _ = win32.DestroyIcon(self.icon_data.hIcon);
        self.commands.deinit();
        slog.debug("System tray icon removed", .{});
    }

    /// Explorer sends TaskbarCreated when it starts or restarts with an empty notification area; false for any other message.
    pub fn handleTaskbarCreated(self: *Icon, msg: win32.UINT) bool {
        if (self.taskbar_created_message == 0 or msg != self.taskbar_created_message) return false;
        self.show();
        if (self.is_shown) {
            slog.info("Added the system tray icon again for a restarted Explorer", .{});
        } else {
            slog.warn("Failed to add the system tray icon for a restarted Explorer, retrying", .{});
        }
        return true;
    }

    /// From the tick: adds a missing icon at most every RETRY_INTERVAL_MS.
    pub fn retryIfMissing(self: *Icon, now: clock.Ticks) void {
        if (self.is_shown or now.elapsedSince(self.last_show_attempt) < RETRY_INTERVAL_MS) return;
        self.show();
        if (self.is_shown) slog.info("Added the system tray icon", .{});
    }

    /// NIM_MODIFY catches an add Explorer reported as failed but kept, which happens while it's busy at logon.
    fn show(self: *Icon) void {
        self.last_show_attempt = clock.Ticks.now();
        self.is_shown = win32.toBool(win32.Shell_NotifyIconA(win32.NIM_ADD, &self.icon_data)) or
            win32.toBool(win32.Shell_NotifyIconA(win32.NIM_MODIFY, &self.icon_data));
    }

    fn listenForTaskbarCreated(self: *Icon) void {
        self.taskbar_created_message = win32.RegisterWindowMessageA("TaskbarCreated");
        if (self.taskbar_created_message == 0) {
            slog.warn("Failed to register for Explorer restarts, so a lost tray icon comes back by retry only: error {d}", .{win32.GetLastError()});
            return;
        }
        // An elevated app otherwise never receives it from the unelevated Explorer.
        if (!win32.toBool(win32.ChangeWindowMessageFilterEx(self.hwnd, self.taskbar_created_message, win32.MSGFLT_ALLOW, null))) {
            slog.warn("Failed to allow Explorer's restart message through, so a lost tray icon may come back by retry only: error {d}", .{win32.GetLastError()});
        }
    }

    pub fn handleTrayMessage(self: *Icon, lParam: win32.LPARAM, app: *App) void {
        if (lParam == win32.WM_RBUTTONUP) {
            self.showContextMenu(app);
        } else if (lParam == win32.WM_LBUTTONDBLCLK) {
            slog.info("Opening configuration dialog from system tray double-click", .{});
            knots_host.open();
        }
    }

    pub fn handleMenuCommand(self: *const Icon, command_id: u16, app: *App) void {
        self.commands.run(command_id, app);
    }

    fn showContextMenu(self: *Icon, app: *App) void {
        var cursor_position: win32.POINT = undefined;
        if (!win32.toBool(win32.GetCursorPos(&cursor_position))) {
            slog.err("Failed to get cursor position", .{});
            return;
        }
        var arena: std.heap.ArenaAllocator = .init(self.commands.allocator);
        defer arena.deinit();
        const entries = self.commands.build(arena.allocator(), app) catch |err| {
            slog.err("Failed to build the tray menu: {}", .{err});
            return;
        };
        const menu = buildMenu(entries) orelse return;
        defer _ = win32.DestroyMenu(menu);

        // Without this the menu stays open when clicking elsewhere.
        _ = focus_grant.setForegroundWindow(self.hwnd);
        _ = win32.TrackPopupMenu(menu, win32.TPM_RIGHTBUTTON | win32.TPM_BOTTOMALIGN, cursor_position.x, cursor_position.y, 0, self.hwnd, null);
    }
};

/// Null, logged, if the menu couldn't be made; the caller destroys it, submenus and all.
fn buildMenu(entries: []const Entry) ?win32.HMENU {
    const menu = win32.CreatePopupMenu() orelse {
        slog.err("Failed to create popup menu", .{});
        return null;
    };
    for (entries) |entry| {
        if (entry.submenu) |submenu_entries| {
            if (buildMenu(submenu_entries)) |submenu| appendSubmenu(menu, submenu, entry.label);
        } else {
            appendItem(menu, entry);
        }
        // Shows it in bold, since double-clicking the icon runs it.
        if (entry.is_default) _ = win32.SetMenuDefaultItem(menu, entry.id, win32.FALSE);
        if (entry.has_rule_below) _ = win32.AppendMenuW(menu, win32.MF_SEPARATOR, 0, null);
    }
    return menu;
}

fn appendItem(menu: win32.HMENU, entry: Entry) void {
    var flags: win32.UINT = win32.MF_STRING;
    if (entry.is_checked) flags |= win32.MF_CHECKED;
    if (!entry.is_enabled) flags |= win32.MF_GRAYED;
    if (!win32.appendMenuText(menu, flags, entry.id, entry.label)) slog.warn("Failed to add '{s}' to the tray menu", .{entry.label});
}

/// Takes ownership of `submenu`: `menu` destroys it, or this does if it can't be added.
fn appendSubmenu(menu: win32.HMENU, submenu: win32.HMENU, text: []const u8) void {
    if (win32.appendMenuText(menu, win32.MF_POPUP, @intFromPtr(submenu), text)) return;
    slog.warn("Failed to add the '{s}' submenu to the tray menu", .{text});
    _ = win32.DestroyMenu(submenu);
}
