//! Hotkey IDs, the actions they trigger, and the table of global actions.
const std = @import("std");
const url = @import("../protocol/url.zig");

// Each kind of hotkey has a band of 1000 IDs; a cycle chain takes two IDs, one for each direction.
pub const HOTKEY_ID_CYCLE_GROUP_BASE: c_int = 0;

/// IDs in the group cycle band, before it runs into the global band.
pub const CYCLE_GROUP_SLOT_COUNT: usize = 1000;

const HOTKEY_ID_GLOBAL_ACTION_BASE: c_int = 1000;

pub const HOTKEY_ID_PER_CHARACTER_BASE: c_int = 2000;

pub const HOTKEY_ID_PROFILE_SWITCH_BASE: c_int = 3000;

pub const HOTKEY_ID_ASSIGN_GROUP_BASE: c_int = 4000;

pub const HOTKEY_ID_APP_HOTKEY_BASE: c_int = 5000;

pub const HOTKEY_ID_URL_HOTKEY_BASE: c_int = 6000;

pub const HOTKEY_ID_CLOSE_GROUP_BASE: c_int = 7000;

pub const HOTKEY_ID_MINIMIZE_GROUP_BASE: c_int = 8000;

pub const GLOBAL_BINDINGS = [_]GlobalBinding{
    .{ .action = .minimize_all, .protocol = .minimize_all, .field = "hotkey_minimize_all", .is_simple = true, .description = "minimize all clients" },
    .{ .action = .close_all, .protocol = .close_all, .field = "hotkey_close_all", .description = "close all clients" },
    .{ .action = .toggle_visibility, .protocol = .toggle_visibility, .field = "hotkey_toggle_visibility", .is_simple = true, .description = "toggle thumbnails visibility" },
    .{ .action = .next_profile, .protocol = .next_profile, .field = "hotkey_next_profile", .is_global_setting = true, .description = "cycle to next profile" },
    .{ .action = .previous_profile, .protocol = .previous_profile, .field = "hotkey_previous_profile", .is_global_setting = true, .description = "cycle to previous profile" },
    .{ .action = .toggle_exclusion, .protocol = .toggle_exclusion, .field = "hotkey_toggle_exclusion", .description = "toggle character exclusion from cycling" },
    .{ .action = .next_excluded, .protocol = .next_excluded, .field = "hotkey_next_excluded", .description = "cycle to next excluded character" },
    .{ .action = .previous_excluded, .protocol = .previous_excluded, .field = "hotkey_previous_excluded", .description = "cycle to previous excluded character" },
    SUSPEND_BINDING,
    .{ .action = .toggle_auto_minimize, .protocol = .toggle_auto_minimize, .field = "hotkey_toggle_auto_minimize", .description = "toggle auto-minimize mode" },
    .{ .action = .toggle_alert_mute, .protocol = .toggle_alert_mute, .field = "hotkey_toggle_alert_mute", .description = "mute/unmute TTS and sound alerts" },
    .{ .action = .cycle_notified, .protocol = .cycle_notified, .field = "hotkey_cycle_notified", .description = "cycle to most recently notified character" },
    .{ .action = .previous_notified, .protocol = .previous_notified, .field = "hotkey_previous_notified", .description = "cycle backward through notified characters" },
    .{ .action = .next_all_clients, .protocol = .next_all_clients, .field = "hotkey_cycle_all_clients_forward", .is_global_setting = true, .is_simple = true, .description = "cycle forward through all logged-in clients" },
    .{ .action = .previous_all_clients, .protocol = .previous_all_clients, .field = "hotkey_cycle_all_clients_backward", .is_global_setting = true, .is_simple = true, .description = "cycle backward through all logged-in clients" },
    .{ .action = .previous_client, .protocol = .previous_client, .field = "hotkey_previous_client", .is_global_setting = true, .description = "switch to the previously focused client" },
    .{ .action = .next_not_logged_in, .protocol = .next_not_logged_in, .field = "hotkey_cycle_not_logged_in_forward", .is_global_setting = true, .description = "cycle forward through not-logged-in clients" },
    .{ .action = .previous_not_logged_in, .protocol = .previous_not_logged_in, .field = "hotkey_cycle_not_logged_in_backward", .is_global_setting = true, .description = "cycle backward through not-logged-in clients" },
    .{ .action = .move_to_saved_positions, .protocol = .move_to_saved_positions, .field = "hotkey_move_to_saved_positions", .description = "move all clients to saved positions" },
    .{ .action = .return_to_last_app, .protocol = .return_to_last_app, .field = "hotkey_return_to_last_app", .is_global_setting = true, .description = "return focus to the last non-EVE app" },
    .{ .action = .next_app, .protocol = .next_app, .field = "hotkey_cycle_apps_forward", .is_global_setting = true, .description = "cycle forward through the app hotkeys' running apps" },
    .{ .action = .previous_app, .protocol = .previous_app, .field = "hotkey_cycle_apps_backward", .is_global_setting = true, .description = "cycle backward through the app hotkeys' running apps" },
    .{ .action = .exit_app, .protocol = .exit_app, .field = "hotkey_exit_app", .description = "exit the application" },
    .{ .action = .close_active, .protocol = .close_active, .field = "hotkey_close_active", .description = "close the focused client" },
    .{ .action = .toggle_dragging, .protocol = .toggle_dragging, .field = "hotkey_toggle_dragging", .description = "toggle thumbnail dragging" },
    .{ .action = .toggle_travel_mode, .protocol = .toggle_travel_mode, .field = "hotkey_toggle_travel_mode", .description = "toggle travel mode" },
    .{ .action = .toggle_notification_history, .protocol = .toggle_notification_history, .field = "hotkey_toggle_notification_history", .description = "show/hide the notification history" },
    .{ .action = .clear_notification_history, .protocol = .clear_notification_history, .field = "hotkey_clear_notification_history", .description = "clear the notification history" },
    .{ .action = .toggle_map_panel, .protocol = .toggle_map_panel, .field = "hotkey_toggle_map_panel", .description = "show/hide the map panel" },
    .{ .action = .toggle_intel_panel, .protocol = .toggle_intel_panel, .field = "hotkey_toggle_intel_panel", .description = "show/hide the intel panel" },
    .{ .action = .toggle_panel_click_through, .protocol = .toggle_panel_click_through, .field = "hotkey_toggle_panel_click_through", .description = "pause/resume the panels' click-through" },
};

/// Also re-registered on its own while hotkeys are suspended, so it can resume them.
pub const SUSPEND_BINDING: GlobalBinding = .{
    .action = .suspend_hotkeys,
    .protocol = .suspend_hotkeys,
    .field = "hotkey_suspend",
    .is_simple = true,
    .description = "suspend/resume all hotkeys",
};

/// Characters sharing one per-character hotkey.
pub const CharacterGroup = struct {
    /// Borrows from the registered plan.Plan.
    character_indices: []const usize,
    current_index: ?usize = null,
};

/// Hotkey groups sharing one cycle combo, cycled as one list.
pub const GroupChain = struct {
    /// In hotkey_groups order; borrows from the registered plan.Plan, or from the caller for one run outside a press.
    group_indices: []const usize,
    is_forward: bool,
};

pub const HotkeyAction = union(enum) {
    cycle_group: GroupChain,
    activate_character: CharacterGroup,
    assign_group: struct {
        group_index: usize,
    },
    close_group: struct {
        group_index: usize,
    },
    minimize_group: struct {
        group_index: usize,
    },
    minimize_all: void,
    close_all: void,
    toggle_visibility: void,
    next_profile: void,
    previous_profile: void,
    switch_to_profile: struct {
        profile_index: usize,
    },
    toggle_exclusion: void,
    next_excluded: void,
    previous_excluded: void,
    suspend_hotkeys: void,
    toggle_auto_minimize: void,
    toggle_alert_mute: void,
    cycle_notified: void,
    previous_notified: void,
    next_all_clients: void,
    previous_all_clients: void,
    previous_client: void,
    next_not_logged_in: void,
    previous_not_logged_in: void,
    move_to_saved_positions: void,
    return_to_last_app: void,
    next_app: void,
    previous_app: void,
    exit_app: void,
    close_active: void,
    toggle_dragging: void,
    toggle_travel_mode: void,
    toggle_notification_history: void,
    clear_notification_history: void,
    toggle_map_panel: void,
    toggle_intel_panel: void,
    toggle_panel_click_through: void,
    activate_app: struct {
        app_index: usize,
    },
    open_url: struct {
        url_index: usize,
    },
};

pub const ActionTag = std.meta.Tag(HotkeyAction);

/// A global action: which config field binds it, and the protocol URL action that also triggers it.
pub const GlobalBinding = struct {
    action: ActionTag,
    protocol: url.GlobalAction,
    /// Name of the KeyList field, on Global when `is_global_setting`, else on the profile's Config.hotkeys.
    field: []const u8,
    is_global_setting: bool = false,
    /// On Simple Mode's Hotkeys page, so it stays registered while Simple Mode is on.
    is_simple: bool = false,
    description: []const u8,
};

pub fn bandId(base: c_int, index: usize) c_int {
    return base + @as(c_int, @intCast(index));
}

/// Global actions carry no payload, so the tag alone identifies both the action and its hotkey ID.
pub fn globalId(action: ActionTag) c_int {
    return bandId(HOTKEY_ID_GLOBAL_ACTION_BASE, @backingInt(action));
}

pub fn actionFor(comptime action: ActionTag) HotkeyAction {
    return @unionInit(HotkeyAction, @tagName(action), {});
}

/// The setting that binds a global action; a compile error for any other.
pub fn fieldFor(comptime action: ActionTag) []const u8 {
    for (GLOBAL_BINDINGS) |binding| {
        if (binding.action == action) return binding.field;
    }
    @compileError(@tagName(action) ++ " has no global binding");
}

/// The global action the setting `field` binds; a compile error for any other.
pub fn bindingOf(comptime field: []const u8) GlobalBinding {
    for (GLOBAL_BINDINGS) |binding| {
        if (std.mem.eql(u8, binding.field, field)) return binding;
    }
    @compileError(field ++ " isn't a global binding");
}

/// Every GlobalAction maps to exactly one binding; checked at compile time below.
pub fn fromProtocol(action: url.GlobalAction) HotkeyAction {
    inline for (GLOBAL_BINDINGS) |binding| {
        if (binding.protocol == action) return actionFor(binding.action);
    }
    unreachable;
}

comptime {
    // Every action is compared with every binding, which passes the default 1000.
    @setEvalBranchQuota(4000);
    for (std.enums.values(url.GlobalAction)) |tag| {
        var match_count: usize = 0;
        for (GLOBAL_BINDINGS) |binding| {
            if (binding.protocol == tag) match_count += 1;
        }
        if (match_count != 1) @compileError("url.GlobalAction." ++ @tagName(tag) ++ " must map to exactly one global binding");
    }
}

const testing = std.testing;

test "fromProtocol maps each URL action to the hotkey action of the same name" {
    for (std.enums.values(url.GlobalAction)) |action| {
        try testing.expectEqualStrings(@tagName(action), @tagName(std.meta.activeTag(fromProtocol(action))));
    }
}

test "global hotkey IDs stay inside their band" {
    for (GLOBAL_BINDINGS) |binding| {
        const id = globalId(binding.action);
        try testing.expect(id >= HOTKEY_ID_GLOBAL_ACTION_BASE and id < HOTKEY_ID_PER_CHARACTER_BASE);
    }
}

test "bandId offsets from the band's base" {
    try testing.expectEqual(3002, bandId(HOTKEY_ID_PROFILE_SWITCH_BASE, 2));
    try testing.expectEqual(HOTKEY_ID_CYCLE_GROUP_BASE, bandId(HOTKEY_ID_CYCLE_GROUP_BASE, 0));
}
