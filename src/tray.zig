//! The notification-area icon and its right-click menu.
const std = @import("std");
const win32 = @import("platform/win32.zig");
const focus_grant = @import("platform/focus_grant.zig");
const config_mod = @import("config.zig");
const update = @import("update.zig");
const app_mod = @import("app.zig");
const knots_host = @import("dialog/knots/host.zig");
const scout = @import("clients/scout.zig");
const url = @import("protocol/url.zig");
const messages = @import("messages.zig");
const log = @import("log.zig");

const App = app_mod.App;
const slog = log.Scoped("tray");

const IDM_EXIT = 1001;
const IDM_UPDATE = 1002;
const IDM_TOGGLE_DRAGGING = 1003;
const IDM_SUSPEND_HOTKEYS = 1004;
const IDM_TOGGLE_AUTO_MINIMIZE = 1005;
const IDM_TOGGLE_VISIBILITY = 1006;
const IDM_OPEN_CONFIG = 1007;
const IDM_CLOSE_ALL_CLIENTS = 1008;
const IDM_TOGGLE_NOTIFICATION_HISTORY = 1009;
const IDM_CLEAR_NOTIFICATION_HISTORY = 1010;
const IDM_TOGGLE_TRAVEL_MODE = 1011;
const IDM_RESTORE_SAVED_POSITIONS = 1012;
const IDM_TOGGLE_ALERT_MUTE = 1013;
const IDM_TOGGLE_MAP_PANEL = 1014;
const IDM_TOGGLE_INTEL_PANEL = 1015;
const IDM_PROFILE_BASE = 2000;
const IDM_CLOSE_GROUP_BASE = 3000;
const IDM_MINIMIZE_GROUP_BASE = 4000;

/// Keeps profile item IDs inside their range above IDM_PROFILE_BASE.
const MAX_PROFILE_ITEMS = 1000;

/// Keeps each group submenu's item IDs inside their range above its base.
const MAX_GROUP_ITEMS = 1000;

/// How often a missing icon is added again, in case Explorer's TaskbarCreated never arrives.
const RETRY_INTERVAL_MS: u64 = 5000;

/// The items that run a global action, as a hotkey or protocol link would; the rest the tray handles itself.
const MENU_ACTIONS = [_]MenuAction{
    .{ .id = IDM_TOGGLE_DRAGGING, .action = .toggle_dragging },
    .{ .id = IDM_TOGGLE_AUTO_MINIMIZE, .action = .toggle_auto_minimize },
    .{ .id = IDM_TOGGLE_TRAVEL_MODE, .action = .toggle_travel_mode },
    .{ .id = IDM_TOGGLE_VISIBILITY, .action = .toggle_visibility },
    .{ .id = IDM_RESTORE_SAVED_POSITIONS, .action = .move_to_saved_positions },
    .{ .id = IDM_TOGGLE_NOTIFICATION_HISTORY, .action = .toggle_notification_history },
    .{ .id = IDM_CLEAR_NOTIFICATION_HISTORY, .action = .clear_notification_history },
    .{ .id = IDM_TOGGLE_MAP_PANEL, .action = .toggle_map_panel },
    .{ .id = IDM_TOGGLE_INTEL_PANEL, .action = .toggle_intel_panel },
    .{ .id = IDM_TOGGLE_ALERT_MUTE, .action = .toggle_alert_mute },
    .{ .id = IDM_SUSPEND_HOTKEYS, .action = .suspend_hotkeys },
    .{ .id = IDM_CLOSE_ALL_CLIENTS, .action = .close_all },
};
/// The items handleMenuCommand runs itself, which no menu action may take.
const OWN_ITEMS = [_]u16{ IDM_EXIT, IDM_OPEN_CONFIG, IDM_UPDATE };

comptime {
    for (MENU_ACTIONS, 0..) |item, index| {
        const id_text = std.fmt.comptimePrint("{d}", .{item.id});
        if (item.id >= IDM_PROFILE_BASE) @compileError("tray item " ++ id_text ++ " runs into the profile and group submenus' IDs");
        if (std.mem.findScalar(u16, &OWN_ITEMS, item.id) != null) @compileError("tray item " ++ id_text ++ " is one the tray handles itself");
        for (MENU_ACTIONS[index + 1 ..]) |other| {
            if (other.id == item.id) @compileError("tray item " ++ id_text ++ " runs two actions");
            if (other.action == item.action) @compileError("tray action " ++ @tagName(item.action) ++ " has two items");
        }
    }
}

/// A menu item and the global action it runs.
const MenuAction = struct {
    id: u16,
    action: url.GlobalAction,
};

/// An item in one of the group submenus.
const GroupCommand = struct {
    group_index: usize,
    action: url.GroupAction,
};

pub const TrayIcon = struct {
    hwnd: win32.HWND,
    icon_data: win32.NOTIFYICONDATAA,
    allocator: std.mem.Allocator,
    owns_icon: bool,
    /// The profiles the menu last listed, which a profile item's ID indexes into; owned, freed by freeProfiles.
    profiles: std.ArrayList([]const u8) = .empty,
    /// False until the notification area takes the icon, which it can't at logon or while Explorer restarts.
    is_shown: bool = false,
    last_show_attempt: win32.Ticks = .{},
    /// Explorer's TaskbarCreated message, or 0 if it couldn't be registered.
    taskbar_created_message: win32.UINT = 0,

    /// Fails only without an icon to show; a notification area that isn't ready yet is retried.
    pub fn init(allocator: std.mem.Allocator, hwnd: win32.HWND) !TrayIcon {
        var tray: TrayIcon = .{
            .hwnd = hwnd,
            .icon_data = std.mem.zeroes(win32.NOTIFYICONDATAA),
            .allocator = allocator,
            .owns_icon = false,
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

    pub fn deinit(self: *TrayIcon) void {
        if (self.is_shown) _ = win32.Shell_NotifyIconA(win32.NIM_DELETE, &self.icon_data);
        if (self.owns_icon) _ = win32.DestroyIcon(self.icon_data.hIcon);
        self.freeProfiles();
        slog.debug("System tray icon removed", .{});
    }

    /// Explorer sends TaskbarCreated when it starts or restarts with an empty notification area; false for any other message.
    pub fn handleTaskbarCreated(self: *TrayIcon, msg: win32.UINT) bool {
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
    pub fn retryIfMissing(self: *TrayIcon, now: win32.Ticks) void {
        if (self.is_shown or now.elapsedSince(self.last_show_attempt) < RETRY_INTERVAL_MS) return;
        self.show();
        if (self.is_shown) slog.info("Added the system tray icon", .{});
    }

    /// NIM_MODIFY catches an add Explorer reported as failed but kept, which happens while it's busy at logon.
    fn show(self: *TrayIcon) void {
        self.last_show_attempt = win32.Ticks.now();
        self.is_shown = win32.toBool(win32.Shell_NotifyIconA(win32.NIM_ADD, &self.icon_data)) or
            win32.toBool(win32.Shell_NotifyIconA(win32.NIM_MODIFY, &self.icon_data));
    }

    fn listenForTaskbarCreated(self: *TrayIcon) void {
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

    fn freeProfiles(self: *TrayIcon) void {
        for (self.profiles.items) |profile| self.allocator.free(profile);
        self.profiles.deinit(self.allocator);
        self.profiles = .empty;
    }

    pub fn handleTrayMessage(self: *TrayIcon, lParam: win32.LPARAM, app: *App) void {
        if (lParam == win32.WM_RBUTTONUP) {
            self.showContextMenu(app);
        } else if (lParam == win32.WM_LBUTTONDBLCLK) {
            slog.info("Opening configuration dialog from system tray double-click", .{});
            knots_host.open();
        }
    }

    fn showContextMenu(self: *TrayIcon, app: *App) void {
        const config = &app.store.live;
        var cursor_position: win32.POINT = undefined;
        if (!win32.toBool(win32.GetCursorPos(&cursor_position))) {
            slog.err("Failed to get cursor position", .{});
            return;
        }

        const menu = win32.CreatePopupMenu() orelse {
            slog.err("Failed to create popup menu", .{});
            return;
        };
        defer _ = win32.DestroyMenu(menu);

        // Destroyed along with `menu`.
        const profile_menu = win32.CreatePopupMenu() orelse {
            slog.err("Failed to create profile submenu", .{});
            return;
        };
        self.appendProfiles(app.io, profile_menu, config.profile_name);

        _ = win32.AppendMenuA(menu, win32.MF_POPUP, @intFromPtr(profile_menu), "Load Profile");
        _ = win32.AppendMenuA(menu, win32.MF_STRING, IDM_OPEN_CONFIG, "Open Configuration...");
        _ = win32.AppendMenuA(menu, win32.MF_SEPARATOR, 0, null);

        const thumbnail_set = app.rebuilt.thumbnail_set;
        appendChecked(menu, config.interaction.enableDragging, IDM_TOGGLE_DRAGGING, "Enable Dragging");
        appendChecked(menu, app.persistent.auto_minimizer.isEnabled(config), IDM_TOGGLE_AUTO_MINIMIZE, "Enable Auto-Minimize");
        appendChecked(menu, config.travel.enabled, IDM_TOGGLE_TRAVEL_MODE, "Enable Travel Mode");
        if (config.display.viewMode == .Nothing) {
            _ = win32.AppendMenuA(menu, win32.MF_STRING | win32.MF_GRAYED, IDM_TOGGLE_VISIBILITY, "Show Thumbnails");
        } else {
            appendChecked(menu, if (thumbnail_set) |p| p.thumbnailsShown() else false, IDM_TOGGLE_VISIBILITY, "Show Thumbnails");
        }
        _ = win32.AppendMenuA(menu, win32.MF_STRING, IDM_RESTORE_SAVED_POSITIONS, "Restore Saved Positions");
        _ = win32.AppendMenuA(menu, win32.MF_SEPARATOR, 0, null);

        appendChecked(menu, app.persistent.notifications.panel.isVisible(config, scout.anyCharacterLoggedIn(app.scout.getWindows())), IDM_TOGGLE_NOTIFICATION_HISTORY, "Show Alert History");
        _ = win32.AppendMenuA(menu, win32.MF_STRING, IDM_CLEAR_NOTIFICATION_HISTORY, "Clear Alert History");
        appendChecked(menu, app.persistent.map_panel.isVisible(config, scout.anyCharacterLoggedIn(app.scout.getWindows())), IDM_TOGGLE_MAP_PANEL, "Show Map");
        appendChecked(menu, app.isIntelPanelVisible(), IDM_TOGGLE_INTEL_PANEL, "Show Intel Panel");
        appendChecked(menu, app.persistent.notifications.alert_effects.is_muted, IDM_TOGGLE_ALERT_MUTE, "Mute Audio Alerts");
        _ = win32.AppendMenuA(menu, win32.MF_SEPARATOR, 0, null);

        if (app.rebuilt.hotkey_manager) |manager| {
            appendChecked(menu, manager.areHotkeysSuspended(), IDM_SUSPEND_HOTKEYS, "Suspend Hotkeys");
            _ = win32.AppendMenuA(menu, win32.MF_SEPARATOR, 0, null);
        }

        if (update.g_update_status.isAvailable(app.io)) {
            _ = win32.AppendMenuA(menu, win32.MF_STRING, IDM_UPDATE, "Update Available!");
            _ = win32.AppendMenuA(menu, win32.MF_SEPARATOR, 0, null);
        }

        _ = win32.AppendMenuA(menu, win32.MF_STRING, IDM_CLOSE_ALL_CLIENTS, "Close All Clients");
        // The saved groups, which a group command runs against, as from a hotkey or link.
        const saved_groups = app.store.saved.hotkeyGroups.items;
        self.appendGroupMenu(menu, saved_groups, IDM_MINIMIZE_GROUP_BASE, "Minimize Group");
        self.appendGroupMenu(menu, saved_groups, IDM_CLOSE_GROUP_BASE, "Close Group");
        _ = win32.AppendMenuA(menu, win32.MF_SEPARATOR, 0, null);
        _ = win32.AppendMenuA(menu, win32.MF_STRING, IDM_EXIT, "Exit");

        // Without this the menu stays open when clicking elsewhere.
        _ = focus_grant.setForegroundWindow(self.hwnd);
        _ = win32.TrackPopupMenu(menu, win32.TPM_RIGHTBUTTON | win32.TPM_BOTTOMALIGN, cursor_position.x, cursor_position.y, 0, self.hwnd, null);
    }

    /// Re-reads the profiles, so the list matches the folder each time the menu opens.
    fn appendProfiles(self: *TrayIcon, io: std.Io, profile_menu: win32.HMENU, current_profile: []const u8) void {
        self.freeProfiles();
        self.profiles = config_mod.listProfiles(self.allocator, io) catch |err| blk: {
            slog.err("Failed to enumerate profiles: {}", .{err});
            break :blk .empty;
        };

        if (self.profiles.items.len == 0) {
            _ = win32.AppendMenuA(profile_menu, win32.MF_STRING, 0, "(No profiles found)");
            return;
        }
        const shown = self.profiles.items[0..@min(self.profiles.items.len, MAX_PROFILE_ITEMS)];
        for (shown, 0..) |profile, i| {
            const terminated_profile = self.allocator.dupeSentinel(u8, profile, 0) catch |err| {
                slog.warn("Failed to copy profile name '{s}' for tray menu: {}", .{ profile, err });
                continue;
            };
            defer self.allocator.free(terminated_profile);
            appendChecked(profile_menu, std.mem.eql(u8, profile, current_profile), IDM_PROFILE_BASE + i, terminated_profile);
        }
    }

    /// Each item's ID is `id_base` plus its group index.
    fn appendGroupMenu(self: *const TrayIcon, menu: win32.HMENU, groups: []const config_mod.HotkeyGroupConfig, id_base: usize, label: [*:0]const u8) void {
        if (groups.len == 0) {
            _ = win32.AppendMenuA(menu, win32.MF_STRING | win32.MF_GRAYED, 0, label);
            return;
        }
        // Destroyed along with `menu`.
        const group_menu = win32.CreatePopupMenu() orelse {
            slog.err("Failed to create the '{s}' submenu", .{std.mem.span(label)});
            return;
        };
        for (groups[0..@min(groups.len, MAX_GROUP_ITEMS)], 0..) |*group, i| {
            var name_buf: [config_mod.HotkeyGroupConfig.DISPLAY_NAME_SIZE]u8 = undefined;
            const terminated_name = self.allocator.dupeSentinel(u8, group.displayName(&name_buf, i), 0) catch |err| {
                slog.warn("Failed to copy group name '{s}' for tray menu: {}", .{ group.name, err });
                continue;
            };
            defer self.allocator.free(terminated_name);
            _ = win32.AppendMenuA(group_menu, win32.MF_STRING, id_base + i, terminated_name);
        }
        _ = win32.AppendMenuA(menu, win32.MF_POPUP, @intFromPtr(group_menu), label);
    }

    pub fn handleMenuCommand(self: *const TrayIcon, command_id: u16, app: *App) void {
        if (command_id >= IDM_PROFILE_BASE and command_id < IDM_PROFILE_BASE + MAX_PROFILE_ITEMS) {
            const index = command_id - IDM_PROFILE_BASE;
            if (index >= self.profiles.items.len) return;
            slog.info("Profile selected from menu: {s}", .{self.profiles.items[index]});
            app.requestProfileSwitch(self.profiles.items[index]);
            return;
        }
        if (groupCommand(command_id)) |command| {
            slog.info("Group {s} requested from system tray", .{@tagName(command.action)});
            app.runHotkeyOutcome(app.commands().runGroupAt(command.action, command.group_index, app.rebuilt.thumbnail_set));
            return;
        }

        if (globalAction(command_id)) |action| {
            slog.info("Running {s} from the system tray", .{@tagName(action)});
            app.runHotkeyOutcome(app.commands().runGlobal(action, app.rebuilt.thumbnail_set));
            return;
        }

        switch (command_id) {
            IDM_EXIT => {
                slog.info("Exit requested from system tray", .{});
                app_mod.requestExit();
            },
            IDM_OPEN_CONFIG => {
                slog.info("Opening configuration dialog from system tray", .{});
                knots_host.open();
            },
            IDM_UPDATE => {
                slog.info("Opening releases page from tray menu", .{});
                update.openReleasesPage(app.io);
            },
            else => {},
        }
    }
};

/// Null for the items the tray handles itself.
fn globalAction(command_id: u16) ?url.GlobalAction {
    for (MENU_ACTIONS) |item| {
        if (item.id == command_id) return item.action;
    }
    return null;
}

/// Null when `command_id` is outside both group submenus' ranges.
fn groupCommand(command_id: u16) ?GroupCommand {
    if (command_id >= IDM_MINIMIZE_GROUP_BASE and command_id < IDM_MINIMIZE_GROUP_BASE + MAX_GROUP_ITEMS) {
        return .{ .group_index = command_id - IDM_MINIMIZE_GROUP_BASE, .action = .minimize };
    }
    if (command_id >= IDM_CLOSE_GROUP_BASE and command_id < IDM_CLOSE_GROUP_BASE + MAX_GROUP_ITEMS) {
        return .{ .group_index = command_id - IDM_CLOSE_GROUP_BASE, .action = .close };
    }
    return null;
}

fn appendChecked(menu: win32.HMENU, is_checked: bool, id: usize, label: [*:0]const u8) void {
    var flags: u32 = win32.MF_STRING;
    if (is_checked) flags |= win32.MF_CHECKED;
    _ = win32.AppendMenuA(menu, flags, id, label);
}
