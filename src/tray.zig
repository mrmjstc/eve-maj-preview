//! The notification-area icon and its right-click menu.
const std = @import("std");
const win32 = @import("platform/win32.zig");
const clock = @import("platform/clock.zig");
const focus_grant = @import("platform/focus_grant.zig");
const config_mod = @import("config.zig");
const update = @import("update.zig");
const app_mod = @import("app.zig");
const knots_host = @import("dialog/knots/host.zig");
const hotkey_groups = @import("dialog/knots/tabs/hotkey_groups.zig");
const scout = @import("clients/scout.zig");
const url = @import("protocol/url.zig");
const messages = @import("messages.zig");
const lang = @import("lang/lang.zig");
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
const IDM_MOVE_TO_SAVED_POSITIONS = 1012;
const IDM_TOGGLE_ALERT_MUTE = 1013;
const IDM_TOGGLE_MAP_PANEL = 1014;
const IDM_TOGGLE_INTEL_PANEL = 1015;
const IDM_MINIMIZE_ALL_CLIENTS = 1016;
const IDM_PROFILE_BASE = 2000;
const IDM_CLOSE_GROUP_BASE = 3000;
const IDM_MINIMIZE_GROUP_BASE = 4000;

/// Keeps profile item IDs inside their range above IDM_PROFILE_BASE.
const MAX_PROFILE_ITEMS = 1000;

/// Keeps each group submenu's item IDs inside their range above its base.
const MAX_GROUP_ITEMS = 1000;

/// How often a missing icon is added again, in case Explorer's TaskbarCreated never arrives.
const RETRY_INTERVAL_MS: u64 = 5000;

/// Long enough for any release's version; the About tab uses the same size.
const VERSION_TEXT_MAX = 64;

/// The items that run a global action, as a hotkey or protocol link would; the rest the tray handles itself.
const MENU_ACTIONS = [_]MenuAction{
    .{ .id = IDM_TOGGLE_DRAGGING, .action = .toggle_dragging },
    .{ .id = IDM_TOGGLE_AUTO_MINIMIZE, .action = .toggle_auto_minimize },
    .{ .id = IDM_TOGGLE_TRAVEL_MODE, .action = .toggle_travel_mode },
    .{ .id = IDM_TOGGLE_VISIBILITY, .action = .toggle_visibility },
    .{ .id = IDM_MOVE_TO_SAVED_POSITIONS, .action = .move_to_saved_positions },
    .{ .id = IDM_TOGGLE_NOTIFICATION_HISTORY, .action = .toggle_notification_history },
    .{ .id = IDM_CLEAR_NOTIFICATION_HISTORY, .action = .clear_notification_history },
    .{ .id = IDM_TOGGLE_MAP_PANEL, .action = .toggle_map_panel },
    .{ .id = IDM_TOGGLE_INTEL_PANEL, .action = .toggle_intel_panel },
    .{ .id = IDM_TOGGLE_ALERT_MUTE, .action = .toggle_alert_mute },
    .{ .id = IDM_SUSPEND_HOTKEYS, .action = .suspend_hotkeys },
    .{ .id = IDM_MINIMIZE_ALL_CLIENTS, .action = .minimize_all },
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

const ItemState = struct {
    is_checked: bool = false,
    is_enabled: bool = true,
};

pub const Icon = struct {
    hwnd: win32.HWND,
    icon_data: win32.NOTIFYICONDATAA,
    allocator: std.mem.Allocator,
    owns_icon: bool,
    /// The profiles the menu last listed, which a profile item's ID indexes into; owned, freed by freeProfiles.
    profiles: std.ArrayList([]const u8) = .empty,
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

    pub fn deinit(self: *Icon) void {
        if (self.is_shown) _ = win32.Shell_NotifyIconA(win32.NIM_DELETE, &self.icon_data);
        if (self.owns_icon) _ = win32.DestroyIcon(self.icon_data.hIcon);
        self.freeProfiles();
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

    fn freeProfiles(self: *Icon) void {
        for (self.profiles.items) |profile| self.allocator.free(profile);
        self.profiles.deinit(self.allocator);
        self.profiles = .empty;
    }

    pub fn handleTrayMessage(self: *Icon, lParam: win32.LPARAM, app: *App) void {
        if (lParam == win32.WM_RBUTTONUP) {
            self.showContextMenu(app);
        } else if (lParam == win32.WM_LBUTTONDBLCLK) {
            slog.info("Opening configuration dialog from system tray double-click", .{});
            knots_host.open();
        }
    }

    fn showContextMenu(self: *Icon, app: *App) void {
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
        var arena: std.heap.ArenaAllocator = .init(self.allocator);
        defer arena.deinit();

        // The update item goes first, where it's easy to see and far from Close All Clients.
        appendUpdate(menu, app.io, arena.allocator());

        appendItem(menu, IDM_OPEN_CONFIG, lang.text("Open EVE-Maj Preview Settings"), .{});
        // Shows Settings in bold, since double-clicking the icon opens it.
        _ = win32.SetMenuDefaultItem(menu, IDM_OPEN_CONFIG, win32.FALSE);
        if (win32.CreatePopupMenu()) |profile_menu| {
            self.appendProfiles(app.io, profile_menu, config.profile_name);
            appendSubmenu(menu, profile_menu, lang.text("Load Profile"));
        } else {
            slog.err("Failed to create profile submenu", .{});
        }
        appendSeparator(menu);

        const view_mode = config.display.view_mode;
        const any_character_logged_in = scout.anyCharacterLoggedIn(app.scout.getWindows());
        const are_thumbnails_shown = if (app.rebuilt.thumbnail_set) |thumbnail_set| thumbnail_set.thumbnailsShown() else false;
        // The client list follows the thumbnails' visibility, so the one item names whichever the view shows.
        const visibility_label: ?[]const u8 = switch (view_mode) {
            .thumbnails => lang.text("Show Thumbnails"),
            .client_list => lang.text("Show Client List"),
            .thumbnails_and_list => lang.text("Show Thumbnails and Client List"),
            .nothing => null,
        };
        if (visibility_label) |label| appendItem(menu, IDM_TOGGLE_VISIBILITY, label, .{ .is_checked = are_thumbnails_shown });
        appendItem(menu, IDM_TOGGLE_MAP_PANEL, lang.text("Show Map"), .{ .is_checked = app.persistent.map_panel.isVisible(config, any_character_logged_in) });
        appendItem(menu, IDM_TOGGLE_INTEL_PANEL, lang.text("Show Intel Panel"), .{ .is_checked = app.isIntelPanelVisible() });
        appendItem(menu, IDM_TOGGLE_NOTIFICATION_HISTORY, lang.text("Show Alert History"), .{ .is_checked = app.persistent.history_panel.isVisible(config, any_character_logged_in) });
        appendItem(menu, IDM_CLEAR_NOTIFICATION_HISTORY, lang.text("Clear Alert History"), .{});
        appendSeparator(menu);

        // Dragging only moves thumbnails, so the item is hidden when the view has none or Click Through is on.
        if (view_mode.showsThumbnails() and !config.interaction.click_through) {
            appendItem(menu, IDM_TOGGLE_DRAGGING, lang.text("Enable Dragging"), .{ .is_checked = config.interaction.enable_dragging });
        }
        appendItem(menu, IDM_TOGGLE_AUTO_MINIMIZE, lang.text("Enable Auto-Minimize"), .{ .is_checked = app.persistent.auto_minimizer.isEnabled(config) });
        appendItem(menu, IDM_TOGGLE_TRAVEL_MODE, lang.text("Enable Travel Mode"), .{ .is_checked = config.travel.enabled });
        appendSeparator(menu);

        if (app.rebuilt.hotkey_manager) |manager| {
            appendItem(menu, IDM_SUSPEND_HOTKEYS, lang.text("Suspend Hotkeys"), .{ .is_checked = manager.areHotkeysSuspended() });
        }
        appendItem(menu, IDM_TOGGLE_ALERT_MUTE, lang.text("Mute Audio Alerts"), .{ .is_checked = app.persistent.notifications.alert_effects.is_muted });
        appendSeparator(menu);

        // Ordered from least to most destructive, ending with Close All Clients.
        appendItem(menu, IDM_MOVE_TO_SAVED_POSITIONS, lang.text("Move Windows to Saved Positions"), .{});
        appendItem(menu, IDM_MINIMIZE_ALL_CLIENTS, lang.text("Minimize All Clients"), .{});
        // The saved groups, which a group command runs against, as from a hotkey or link.
        const saved_groups = app.store.saved.hotkey_groups.items;
        appendGroupMenu(menu, arena.allocator(), saved_groups, IDM_MINIMIZE_GROUP_BASE, lang.text("Minimize Group"));
        appendGroupMenu(menu, arena.allocator(), saved_groups, IDM_CLOSE_GROUP_BASE, lang.text("Close Group"));
        appendItem(menu, IDM_CLOSE_ALL_CLIENTS, lang.text("Close All Clients"), .{});
        appendSeparator(menu);
        appendItem(menu, IDM_EXIT, lang.text("Exit"), .{});

        // Without this the menu stays open when clicking elsewhere.
        _ = focus_grant.setForegroundWindow(self.hwnd);
        _ = win32.TrackPopupMenu(menu, win32.TPM_RIGHTBUTTON | win32.TPM_BOTTOMALIGN, cursor_position.x, cursor_position.y, 0, self.hwnd, null);
    }

    /// Re-reads the profiles, so the list matches the folder each time the menu opens.
    fn appendProfiles(self: *Icon, io: std.Io, profile_menu: win32.HMENU, current_profile: []const u8) void {
        self.freeProfiles();
        self.profiles = config_mod.listProfiles(self.allocator, io) catch |err| blk: {
            slog.err("Failed to enumerate profiles: {}", .{err});
            break :blk .empty;
        };

        if (self.profiles.items.len == 0) {
            appendItem(profile_menu, 0, lang.text("(No profiles found)"), .{ .is_enabled = false });
            return;
        }
        const shown = self.profiles.items[0..@min(self.profiles.items.len, MAX_PROFILE_ITEMS)];
        for (shown, 0..) |profile, i| {
            appendItem(profile_menu, IDM_PROFILE_BASE + i, config_mod.profileDisplayName(profile), .{ .is_checked = std.mem.eql(u8, profile, current_profile) });
        }
    }

    pub fn handleMenuCommand(self: *const Icon, command_id: u16, app: *App) void {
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
                slog.info("Opening the update notice from the tray menu", .{});
                knots_host.showUpdate();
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

/// Adds the update item, naming the new version, but only while an update is waiting.
fn appendUpdate(menu: win32.HMENU, io: std.Io, arena: std.mem.Allocator) void {
    var version_buffer: [VERSION_TEXT_MAX]u8 = undefined;
    const version = update.g_update_status.terminatedVersion(io, &version_buffer) orelse return;
    const label = lang.format(arena, "Update to {version}\u{2026}", .{ .version = version }) catch |err| {
        slog.warn("Failed to word the tray's update item: {}", .{err});
        return;
    };
    appendItem(menu, IDM_UPDATE, label, .{});
    appendSeparator(menu);
}

/// Each group's item ID is `id_base` plus its index.
fn appendGroupMenu(menu: win32.HMENU, arena: std.mem.Allocator, groups: []const config_mod.HotkeyGroup, id_base: usize, label: []const u8) void {
    const group_menu = win32.CreatePopupMenu() orelse {
        slog.err("Failed to create the '{s}' submenu", .{label});
        return;
    };
    if (groups.len == 0) appendItem(group_menu, 0, lang.text("(No groups found)"), .{ .is_enabled = false });
    for (groups[0..@min(groups.len, MAX_GROUP_ITEMS)], 0..) |group, i| {
        const name = if (group.name.len > 0) group.name else lang.format(arena, hotkey_groups.UNNAMED_GROUP_FORMAT, .{ .n = i + 1 }) catch |err| {
            slog.warn("Failed to name unnamed group {d} for the tray menu: {}", .{ i + 1, err });
            continue;
        };
        appendItem(group_menu, id_base + i, name, .{});
    }
    appendSubmenu(menu, group_menu, label);
}

fn appendItem(menu: win32.HMENU, id: usize, text: []const u8, state: ItemState) void {
    var flags: win32.UINT = win32.MF_STRING;
    if (state.is_checked) flags |= win32.MF_CHECKED;
    if (!state.is_enabled) flags |= win32.MF_GRAYED;
    if (!win32.appendMenuText(menu, flags, id, text)) slog.warn("Failed to add '{s}' to the tray menu", .{text});
}

/// Takes ownership of `submenu`: `menu` destroys it, or this does if it can't be added.
fn appendSubmenu(menu: win32.HMENU, submenu: win32.HMENU, text: []const u8) void {
    if (win32.appendMenuText(menu, win32.MF_POPUP, @intFromPtr(submenu), text)) return;
    slog.warn("Failed to add the '{s}' submenu to the tray menu", .{text});
    _ = win32.DestroyMenu(submenu);
}

fn appendSeparator(menu: win32.HMENU) void {
    _ = win32.AppendMenuW(menu, win32.MF_SEPARATOR, 0, null);
}
