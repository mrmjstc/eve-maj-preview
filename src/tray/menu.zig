//! What the tray's menu lists, read from the app as it opens, and what each item does; each system's tray draws it.
const std = @import("std");
const config_mod = @import("../config.zig");
const update = @import("../update.zig");
const app_mod = @import("../app.zig");
const host = @import("../dialog/knots/host.zig");
const hotkey_groups = @import("../dialog/knots/tabs/hotkey_groups.zig");
const click_through = @import("../panels/click_through.zig");
const url = @import("../protocol/url.zig");
const lang = @import("../lang/lang.zig");
const log = @import("../log.zig");

const App = app_mod.App;
const slog = log.Scoped("tray");

const ID_EXIT = 1001;
const ID_UPDATE = 1002;
const ID_TOGGLE_DRAGGING = 1003;
const ID_SUSPEND_HOTKEYS = 1004;
const ID_TOGGLE_AUTO_MINIMIZE = 1005;
const ID_TOGGLE_VISIBILITY = 1006;
/// What double-clicking the icon runs too.
pub const ID_OPEN_CONFIG = 1007;
const ID_CLOSE_ALL_CLIENTS = 1008;
const ID_TOGGLE_NOTIFICATION_HISTORY = 1009;
const ID_CLEAR_NOTIFICATION_HISTORY = 1010;
const ID_TOGGLE_TRAVEL_MODE = 1011;
const ID_MOVE_TO_SAVED_POSITIONS = 1012;
const ID_TOGGLE_ALERT_MUTE = 1013;
const ID_TOGGLE_MAP_PANEL = 1014;
const ID_TOGGLE_INTEL_PANEL = 1015;
const ID_MINIMIZE_ALL_CLIENTS = 1016;
const ID_TOGGLE_PANEL_CLICK_THROUGH = 1017;
const ID_PROFILE_BASE = 2000;
const ID_CLOSE_GROUP_BASE = 3000;
const ID_MINIMIZE_GROUP_BASE = 4000;

/// Keeps profile item IDs inside their range above ID_PROFILE_BASE.
const MAX_PROFILE_ITEMS = 1000;

/// Keeps each group submenu's item IDs inside their range above its base.
const MAX_GROUP_ITEMS = 1000;

/// Long enough for any release's version; the About tab uses the same size.
const VERSION_TEXT_MAX = 64;

/// The items that run a global action, as a hotkey or protocol link would; the rest the tray handles itself.
const MENU_ACTIONS = [_]Action{
    .{ .id = ID_TOGGLE_DRAGGING, .action = .toggle_dragging },
    .{ .id = ID_TOGGLE_AUTO_MINIMIZE, .action = .toggle_auto_minimize },
    .{ .id = ID_TOGGLE_TRAVEL_MODE, .action = .toggle_travel_mode },
    .{ .id = ID_TOGGLE_VISIBILITY, .action = .toggle_visibility },
    .{ .id = ID_MOVE_TO_SAVED_POSITIONS, .action = .move_to_saved_positions },
    .{ .id = ID_TOGGLE_NOTIFICATION_HISTORY, .action = .toggle_notification_history },
    .{ .id = ID_CLEAR_NOTIFICATION_HISTORY, .action = .clear_notification_history },
    .{ .id = ID_TOGGLE_MAP_PANEL, .action = .toggle_map_panel },
    .{ .id = ID_TOGGLE_INTEL_PANEL, .action = .toggle_intel_panel },
    .{ .id = ID_TOGGLE_PANEL_CLICK_THROUGH, .action = .toggle_panel_click_through },
    .{ .id = ID_TOGGLE_ALERT_MUTE, .action = .toggle_alert_mute },
    .{ .id = ID_SUSPEND_HOTKEYS, .action = .suspend_hotkeys },
    .{ .id = ID_MINIMIZE_ALL_CLIENTS, .action = .minimize_all },
    .{ .id = ID_CLOSE_ALL_CLIENTS, .action = .close_all },
};
/// The items Commands.run runs itself, which no menu action may take.
const OWN_ITEMS = [_]u16{ ID_EXIT, ID_OPEN_CONFIG, ID_UPDATE };

comptime {
    for (MENU_ACTIONS, 0..) |item, index| {
        const id_text = std.fmt.comptimePrint("{d}", .{item.id});
        if (item.id >= ID_PROFILE_BASE) @compileError("tray item " ++ id_text ++ " runs into the profile and group submenus' IDs");
        if (std.mem.findScalar(u16, &OWN_ITEMS, item.id) != null) @compileError("tray item " ++ id_text ++ " is one the tray handles itself");
        for (MENU_ACTIONS[index + 1 ..]) |other| {
            if (other.id == item.id) @compileError("tray item " ++ id_text ++ " runs two actions");
            if (other.action == item.action) @compileError("tray action " ++ @tagName(item.action) ++ " has two items");
        }
    }
}

/// A menu item and the global action it runs.
const Action = struct {
    id: u16,
    action: url.GlobalAction,
};

/// An item in one of the group submenus.
const GroupCommand = struct {
    group_index: usize,
    action: url.GroupAction,
};

/// One line of the menu.
pub const Entry = struct {
    /// What Commands.run is handed when it's picked; 0 for one that runs nothing.
    id: u16 = 0,
    /// Borrowed from `lang`, the profile list or the arena the menu was built in.
    label: []const u8,
    is_checked: bool = false,
    /// Turns something on or off, so macOS keeps the menu open for the next one.
    is_switch: bool = false,
    is_enabled: bool = true,
    /// What double-clicking the icon runs, which Windows shows in bold.
    is_default: bool = false,
    /// A separator follows it.
    has_rule_below: bool = false,
    /// Allocated in the arena the menu was built in; null for an item.
    submenu: ?[]const Entry = null,
};

/// The menu's profiles, which a profile item's ID indexes into, kept from one opening to the command it runs; main thread only.
pub const Commands = struct {
    allocator: std.mem.Allocator,
    /// Owned, freed by deinit or the next build.
    profiles: std.ArrayList([]const u8) = .empty,

    pub fn init(allocator: std.mem.Allocator) Commands {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *Commands) void {
        self.freeProfiles();
    }

    /// Borrows from `arena`, and from the profile list until the next build.
    pub fn build(self: *Commands, arena: std.mem.Allocator, app: *App) ![]const Entry {
        const config = &app.store.live;
        var entries: std.ArrayList(Entry) = .empty;

        // The update item goes first, where it's easy to see and far from Close All Clients.
        if (try updateLabel(app.io, arena)) |label| {
            try entries.append(arena, .{ .id = ID_UPDATE, .label = label, .has_rule_below = true });
        }
        try entries.append(arena, .{ .id = ID_OPEN_CONFIG, .label = lang.text("Open EVE-Maj Preview Settings"), .is_default = true });
        try entries.append(arena, .{ .label = lang.text("Load Profile"), .submenu = try self.profileEntries(arena, app.io, config.profile_name), .has_rule_below = true });

        const view_mode = config.display.view_mode;
        const are_thumbnails_shown = if (app.rebuilt.thumbnail_set) |thumbnail_set| thumbnail_set.thumbnailsShown() else false;
        // The client list follows the thumbnails' visibility, so the one item names whichever the view shows.
        const visibility_label: ?[]const u8 = switch (view_mode) {
            .thumbnails => lang.text("Show Thumbnails"),
            .client_list => lang.text("Show Client List"),
            .thumbnails_and_list => lang.text("Show Thumbnails and Client List"),
            .nothing => null,
        };
        // Simple Mode turns off the panels and features most of the items below show and switch.
        const is_simple_mode = config.is_simple_mode;
        if (visibility_label) |label| try entries.append(arena, .{ .id = ID_TOGGLE_VISIBILITY, .label = label, .is_switch = true, .is_checked = are_thumbnails_shown, .has_rule_below = is_simple_mode });
        if (!is_simple_mode) {
            const panels = &app.persistent.panels;
            const presence = app.panelPresence();
            try entries.append(arena, .{ .id = ID_TOGGLE_MAP_PANEL, .label = lang.text("Show Map"), .is_switch = true, .is_checked = panels.isShown(.map, config, presence) });
            try entries.append(arena, .{ .id = ID_TOGGLE_INTEL_PANEL, .label = lang.text("Show Intel Panel"), .is_switch = true, .is_checked = panels.isShown(.intel, config, presence) });
            try entries.append(arena, .{ .id = ID_TOGGLE_NOTIFICATION_HISTORY, .label = lang.text("Show Alert History"), .is_switch = true, .is_checked = panels.isShown(.history, config, presence) });
            if (click_through.isUsed(config)) {
                try entries.append(arena, .{ .id = ID_TOGGLE_PANEL_CLICK_THROUGH, .label = lang.text("Enable Panel Click Through"), .is_switch = true, .is_checked = !panels.click_through.is_paused });
            }
            try entries.append(arena, .{ .id = ID_CLEAR_NOTIFICATION_HISTORY, .label = lang.text("Clear Alert History"), .has_rule_below = true });

            // Dragging only moves thumbnails, so the item is hidden when the view has none or Click Through is on.
            if (view_mode.showsThumbnails() and !config.interaction.click_through) {
                try entries.append(arena, .{ .id = ID_TOGGLE_DRAGGING, .label = lang.text("Enable Dragging"), .is_switch = true, .is_checked = config.interaction.enable_dragging });
            }
            try entries.append(arena, .{ .id = ID_TOGGLE_AUTO_MINIMIZE, .label = lang.text("Enable Auto-Minimize"), .is_switch = true, .is_checked = app.persistent.auto_minimizer.isEnabled(config) });
            try entries.append(arena, .{ .id = ID_TOGGLE_TRAVEL_MODE, .label = lang.text("Enable Travel Mode"), .is_switch = true, .is_checked = config.travel.enabled, .has_rule_below = true });
        }

        if (app.rebuilt.hotkey_manager) |manager| {
            try entries.append(arena, .{ .id = ID_SUSPEND_HOTKEYS, .label = lang.text("Suspend Hotkeys"), .is_switch = true, .is_checked = manager.areHotkeysSuspended(), .has_rule_below = is_simple_mode });
        }
        if (!is_simple_mode) try entries.append(arena, .{ .id = ID_TOGGLE_ALERT_MUTE, .label = lang.text("Mute Audio Alerts"), .is_switch = true, .is_checked = app.persistent.notifications.alert_effects.is_muted, .has_rule_below = true });

        // Ordered from least to most destructive, ending with Close All Clients.
        if (!is_simple_mode) try entries.append(arena, .{ .id = ID_MOVE_TO_SAVED_POSITIONS, .label = lang.text("Move Windows to Saved Positions") });
        try entries.append(arena, .{ .id = ID_MINIMIZE_ALL_CLIENTS, .label = lang.text("Minimize All Clients") });
        if (!is_simple_mode) {
            // The saved groups, which a group command runs against, as from a hotkey or link.
            const saved_groups = app.store.saved.hotkey_groups.items;
            try entries.append(arena, .{ .label = lang.text("Minimize Group"), .submenu = try groupEntries(arena, saved_groups, ID_MINIMIZE_GROUP_BASE) });
            try entries.append(arena, .{ .label = lang.text("Close Group"), .submenu = try groupEntries(arena, saved_groups, ID_CLOSE_GROUP_BASE) });
        }
        try entries.append(arena, .{ .id = ID_CLOSE_ALL_CLIENTS, .label = lang.text("Close All Clients"), .has_rule_below = true });
        try entries.append(arena, .{ .id = ID_EXIT, .label = lang.text("Exit") });
        return entries.items;
    }

    /// Runs the item with `id`, from the menu build last listed.
    pub fn run(self: *const Commands, id: u16, app: *App) void {
        if (id >= ID_PROFILE_BASE and id < ID_PROFILE_BASE + MAX_PROFILE_ITEMS) {
            const index = id - ID_PROFILE_BASE;
            if (index >= self.profiles.items.len) return;
            slog.info("Profile selected from menu: {s}", .{self.profiles.items[index]});
            app.requestProfileSwitch(self.profiles.items[index]);
            return;
        }
        if (groupCommand(id)) |command| {
            slog.info("Group {s} requested from system tray", .{@tagName(command.action)});
            app.runHotkeyOutcome(app.commands().runGroupAt(command.action, command.group_index, app.rebuilt.thumbnail_set));
            return;
        }
        if (globalAction(id)) |action| {
            slog.info("Running {s} from the system tray", .{@tagName(action)});
            app.runHotkeyOutcome(app.commands().runGlobal(action, app.rebuilt.thumbnail_set));
            return;
        }
        switch (id) {
            ID_EXIT => {
                slog.info("Exit requested from system tray", .{});
                app_mod.requestExit();
            },
            ID_OPEN_CONFIG => {
                slog.info("Opening configuration dialog from system tray", .{});
                host.open();
            },
            ID_UPDATE => {
                slog.info("Opening the update notice from the tray menu", .{});
                host.showUpdate();
            },
            else => {},
        }
    }

    /// Re-reads the profiles, so the list matches the folder each time the menu opens.
    fn profileEntries(self: *Commands, arena: std.mem.Allocator, io: std.Io, current_profile: []const u8) ![]const Entry {
        self.freeProfiles();
        self.profiles = config_mod.listProfiles(self.allocator, io) catch |err| blk: {
            slog.err("Failed to enumerate profiles: {}", .{err});
            break :blk .empty;
        };
        if (self.profiles.items.len == 0) {
            const none = try arena.alloc(Entry, 1);
            none[0] = .{ .label = lang.text("(No profiles found)"), .is_enabled = false };
            return none;
        }
        const shown = self.profiles.items[0..@min(self.profiles.items.len, MAX_PROFILE_ITEMS)];
        const entries = try arena.alloc(Entry, shown.len);
        for (shown, entries, 0..) |profile, *entry, i| {
            entry.* = .{ .id = @intCast(ID_PROFILE_BASE + i), .label = config_mod.profileDisplayName(profile), .is_checked = std.mem.eql(u8, profile, current_profile) };
        }
        return entries;
    }

    fn freeProfiles(self: *Commands) void {
        for (self.profiles.items) |profile| self.allocator.free(profile);
        self.profiles.deinit(self.allocator);
        self.profiles = .empty;
    }
};

/// Null for the items the tray handles itself.
fn globalAction(id: u16) ?url.GlobalAction {
    for (MENU_ACTIONS) |item| {
        if (item.id == id) return item.action;
    }
    return null;
}

/// Null when `id` is outside both group submenus' ranges.
fn groupCommand(id: u16) ?GroupCommand {
    if (id >= ID_MINIMIZE_GROUP_BASE and id < ID_MINIMIZE_GROUP_BASE + MAX_GROUP_ITEMS) {
        return .{ .group_index = id - ID_MINIMIZE_GROUP_BASE, .action = .minimize };
    }
    if (id >= ID_CLOSE_GROUP_BASE and id < ID_CLOSE_GROUP_BASE + MAX_GROUP_ITEMS) {
        return .{ .group_index = id - ID_CLOSE_GROUP_BASE, .action = .close };
    }
    return null;
}

/// Names the new version, but only while an update is waiting.
fn updateLabel(io: std.Io, arena: std.mem.Allocator) !?[]const u8 {
    var version_buffer: [VERSION_TEXT_MAX]u8 = undefined;
    const version = update.g_update_status.terminatedVersion(io, &version_buffer) orelse return null;
    return try lang.format(arena, "Update to {version}\u{2026}", .{ .version = version });
}

/// Each group's item ID is `id_base` plus its index.
fn groupEntries(arena: std.mem.Allocator, groups: []const config_mod.HotkeyGroup, id_base: u16) ![]const Entry {
    if (groups.len == 0) {
        const none = try arena.alloc(Entry, 1);
        none[0] = .{ .label = lang.text("(No groups found)"), .is_enabled = false };
        return none;
    }
    const shown = groups[0..@min(groups.len, MAX_GROUP_ITEMS)];
    const entries = try arena.alloc(Entry, shown.len);
    for (shown, entries, 0..) |group, *entry, i| {
        const name = if (group.name.len > 0) group.name else try lang.format(arena, hotkey_groups.UNNAMED_GROUP_FORMAT, .{ .n = i + 1 });
        entry.* = .{ .id = @intCast(id_base + i), .label = name };
    }
    return entries;
}

const testing = std.testing;

test "a group item's ID names its submenu's action and the group's index" {
    try testing.expectEqual(GroupCommand{ .group_index = 2, .action = .minimize }, groupCommand(ID_MINIMIZE_GROUP_BASE + 2).?);
    try testing.expectEqual(GroupCommand{ .group_index = 0, .action = .close }, groupCommand(ID_CLOSE_GROUP_BASE).?);
    try testing.expectEqual(GroupCommand{ .group_index = MAX_GROUP_ITEMS - 1, .action = .minimize }, groupCommand(ID_MINIMIZE_GROUP_BASE + MAX_GROUP_ITEMS - 1).?);
}

test "IDs outside the group submenus run no group command" {
    try testing.expect(groupCommand(ID_PROFILE_BASE) == null);
    try testing.expect(groupCommand(ID_EXIT) == null);
    try testing.expect(groupCommand(ID_MINIMIZE_GROUP_BASE + MAX_GROUP_ITEMS) == null);
}

test "each action's item runs it, and the tray's own items run none" {
    for (MENU_ACTIONS) |item| try testing.expectEqual(item.action, globalAction(item.id).?);
    for (OWN_ITEMS) |id| try testing.expect(globalAction(id) == null);
    try testing.expect(globalAction(ID_PROFILE_BASE) == null);
}
