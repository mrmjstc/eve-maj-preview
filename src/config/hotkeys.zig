//! The profile's hotkeys: global actions and the cycling groups.
const std = @import("std");
const wire = @import("wire.zig");
const key_list = @import("key_list.zig");

const KeyList = key_list.KeyList;

pub const Hotkeys = struct {
    require_eve_focus: bool = false,
    reset_group_index_on_non_group_focus: bool = false,
    allow_hotkey_auto_repeat: bool = false,
    exact_hotkey_modifiers: bool = false,
    hotkey_minimize_all: KeyList = .empty,
    hotkey_close_all: KeyList = .empty,
    hotkey_close_active: KeyList = .empty,
    hotkey_toggle_visibility: KeyList = .empty,
    hotkey_toggle_auto_minimize: KeyList = .empty,
    hotkey_toggle_alert_mute: KeyList = .empty,
    hotkey_toggle_exclusion: KeyList = .empty,
    hotkey_next_excluded: KeyList = .empty,
    hotkey_previous_excluded: KeyList = .empty,
    hotkey_suspend: KeyList = .empty,
    hotkey_exit_app: KeyList = .empty,
    hotkey_cycle_notified: KeyList = .empty,
    hotkey_previous_notified: KeyList = .empty,
    hotkey_move_to_saved_positions: KeyList = .empty,
    hotkey_toggle_dragging: KeyList = .empty,
    hotkey_toggle_travel_mode: KeyList = .empty,
    hotkey_toggle_notification_history: KeyList = .empty,
    hotkey_clear_notification_history: KeyList = .empty,
    hotkey_toggle_map_panel: KeyList = .empty,
    hotkey_toggle_intel_panel: KeyList = .empty,
    hotkey_toggle_panel_click_through: KeyList = .empty,

    pub const Wire = wire.Wire(Hotkeys);
};

/// Only what the profile saves; cycle state lives in hotkeys/membership.zig and hotkeys/cycling.zig.
pub const HotkeyGroup = struct {
    name: []const u8 = "",
    characters: std.ArrayList([]const u8) = .empty,
    forward_key: KeyList = .empty,
    backward_key: KeyList = .empty,
    /// Hover a thumbnail and press this to toggle that character in or out of the group.
    assign_key: KeyList = .empty,
    minimize_key: KeyList = .empty,
    /// Closes every running client in the group, ignoring the Close All exclusions.
    close_key: KeyList = .empty,
    /// Membership is runtime-only; assign-key edits are never saved.
    temporary_membership: bool = false,
    /// Draws the group's name on its members' thumbnails.
    show_badge: bool = false,
    /// Appends queued not-logged-in clients to the end of this group's cycle.
    include_not_logged_in: bool = false,
    /// Cycling stops at the first/last member instead of wrapping, refocusing it if focus has moved away.
    stop_at_ends: bool = false,
    /// Cycles each system's members together, systems in the order of their first member.
    same_system_first: bool = false,
    /// The dialog's handle across renames and reorders; 0 until assigned (see config/patch.zig).
    id: u32 = 0,

    pub const runtime_fields = [_][]const u8{"id"};

    /// Fits "Hotkey Group " and any usize.
    pub const display_name_size = 40;

    pub const Wire = wire.Wire(HotkeyGroup);

    /// Its name, or English "Hotkey Group N" counting from 1 when unnamed; borrows from self or `buffer`.
    pub fn displayName(self: *const HotkeyGroup, buffer: *[display_name_size]u8, index: usize) []const u8 {
        if (self.name.len > 0) return self.name;
        return std.mem.print(buffer, "Hotkey Group {}", .{index + 1}) catch unreachable;
    }

    /// A temporary group's members exist only while the app runs, so it's saved without them.
    pub fn toWire(self: *const HotkeyGroup) Wire {
        var saved = wire.toWire(HotkeyGroup, self.*);
        if (self.temporary_membership) saved.characters = &.{};
        return saved;
    }
};

const testing = std.testing;

test "displayName numbers an unnamed group from 1 and keeps a given name" {
    var buffer: [HotkeyGroup.display_name_size]u8 = undefined;
    try testing.expectEqualStrings("Hotkey Group 3", (HotkeyGroup{}).displayName(&buffer, 2));
    try testing.expectEqualStrings("Miners", (HotkeyGroup{ .name = "Miners" }).displayName(&buffer, 2));
}
