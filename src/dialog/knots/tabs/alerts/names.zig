//! Which alerts the Game Alerts page lists, and what the Alerts tab calls them, in English.
const std = @import("std");
const notification = @import("../../../../notifications/notification.zig");

/// By category, then as declared, except the chat ones, which the Chat Alerts page's rules set.
pub const GAME_KINDS = blk: {
    var ordered: [std.enums.values(notification.Kind).len]notification.Kind = undefined;
    var listed_count: usize = 0;
    for (std.enums.values(notification.Category)) |category| {
        if (category == .chat) continue;
        for (std.enums.values(notification.Kind)) |kind| {
            if (notification.categoryOf(kind) != category) continue;
            ordered[listed_count] = kind;
            listed_count += 1;
        }
    }
    const listed = ordered[0..listed_count].*;
    break :blk listed;
};

pub fn full(kind: notification.Kind) []const u8 {
    return switch (kind) {
        .aggression_cant_jump => "Aggression Can't Jump",
        .ansiblex_low_capacitor => "Ansiblex Low Capacitor",
        .asteroid_depleted => "Asteroid Depleted",
        .attacked_by_player => "Attacked by Player",
        .auto_minimize_toggle => "Auto-Minimize Toggle",
        .autopilot_approaching => "Autopilot Approaching",
        .autopilot_reached => "Autopilot Reached",
        .capacitor_empty => "Capacitor Empty",
        .cargo_full => "Cargo Full",
        .chat_intel => "Chat Intel",
        .chat_keyword => "Chat Keyword",
        .cloak_failed => "Cloak Failed",
        .cloaked_cant_warp => "Cloaked Can't Warp",
        .conduit_jump => "Conduit Jump",
        .conversation_invite => "Conversation Invite",
        .crystal_broke => "Crystal Broke",
        .cycle_exclusion => "Cycle Exclusion",
        .decloak => "Decloak",
        .docking => "Docking",
        .ecm_jammed => "ECM Jammed",
        .energy_neutralized => "Energy Neutralized",
        .fleet_disband => "Fleet Disband",
        .fleet_follow => "Fleet Follow into Warp",
        .fleet_invite => "Fleet Invite",
        .fleet_regroup => "Fleet Regrouped",
        .fuel_missing => "Fuel Missing",
        .generic => "Generic",
        .group_membership => "Group Membership",
        .hotkey_suspend => "Hotkeys Suspended/Resumed",
        .jump_cloning => "Jump Cloning",
        .jump_range => "Jump Range",
        .laser_out_of_range => "Laser Out of Range",
        .mining_compression => "Mining Compression",
        .mining_idle => "Mining Idle",
        .mining_stopped => "Mining Stopped",
        .observatory_decloak => "Observatory Decloak",
        .out_of_charges => "Out of Charges",
        .profile_switch => "Profile Switch",
        .saved_position_move => "Moved to Saved Position",
        .self_destruct => "Self-Destruct",
        .stopped_shooting => "Stopped Shooting",
        .system_change => "System Change",
        .taking_damage => "Taking Damage",
        .travel_left_behind => "Left Behind",
        .warp_bubble => "Warp Disrupted Bubble",
        .warp_disrupted => "Warp Disrupted",
        .warp_path_bubble => "Bubble in Warp Path",
        .warp_scrambled => "Warp Scrambled",
    };
}

/// For the table, whose names have less room than `full`'s.
pub fn short(kind: notification.Kind) []const u8 {
    return switch (kind) {
        .aggression_cant_jump => "Aggression Timer",
        .ansiblex_low_capacitor => "Ansiblex Low Cap",
        .asteroid_depleted => "Asteroid Empty",
        .attacked_by_player => "Attacked by Player",
        .auto_minimize_toggle => "Auto-Minimize",
        .autopilot_approaching => "AP Approaching",
        .autopilot_reached => "Waypoint Reached",
        .capacitor_empty => "Cap Empty",
        .cargo_full => "Cargo Full",
        .chat_intel => "Chat Intel",
        .chat_keyword => "Chat Keyword",
        .cloak_failed => "Cloak Failed",
        .cloaked_cant_warp => "Cloaked Warp",
        .conduit_jump => "Conduit Jump",
        .conversation_invite => "Convo Invite",
        .crystal_broke => "Crystal Broke",
        .cycle_exclusion => "Cycle Exclusion",
        .decloak => "Decloak",
        .docking => "Docking",
        .ecm_jammed => "ECM Jammed",
        .energy_neutralized => "Energy Neutralized",
        .fleet_disband => "Fleet Disband",
        .fleet_follow => "Fleet Follow",
        .fleet_invite => "Fleet Invite",
        .fleet_regroup => "Fleet Regrouped",
        .fuel_missing => "Fuel Missing",
        .generic => "Generic",
        .group_membership => "Group Membership",
        .hotkey_suspend => "Hotkey Suspend",
        .jump_cloning => "Jump Cloning",
        .jump_range => "Jump Range",
        .laser_out_of_range => "Out of Range",
        .mining_compression => "Compression",
        .mining_idle => "Mining Idle",
        .mining_stopped => "Mining Stopped",
        .observatory_decloak => "Obs Decloak",
        .out_of_charges => "Out of Charges",
        .profile_switch => "Profile Switch",
        .saved_position_move => "Saved Position",
        .self_destruct => "Self-Destruct",
        .stopped_shooting => "Stopped Shooting",
        .system_change => "System Change",
        .taking_damage => "Taking Damage",
        .travel_left_behind => "Left Behind",
        .warp_bubble => "Warp Bubble",
        .warp_disrupted => "Warp Disrupted",
        .warp_path_bubble => "Bubble in Path",
        .warp_scrambled => "Warp Scrambled",
    };
}

pub fn ofCategory(category: notification.Category) []const u8 {
    return switch (category) {
        .fleet => "Fleet",
        .mining => "Mining",
        .combat => "Combat",
        .navigation => "Navigation",
        .chat => "Chat",
        .general => "General",
    };
}

/// ofCategory for a heading over a group of rows, which is in small capitals.
pub fn headingOf(category: notification.Category) []const u8 {
    return switch (category) {
        .fleet => "FLEET",
        .mining => "MINING",
        .combat => "COMBAT",
        .navigation => "NAVIGATION",
        .chat => "CHAT",
        .general => "GENERAL",
    };
}

/// Which of a two-state alert's texts a box holds.
pub fn ofState(state: notification.State) []const u8 {
    return switch (state) {
        .started => "Started",
        .aborted => "Aborted",
        .suspended => "Suspended",
        .resumed => "Resumed",
        .on => "On",
        .off => "Off",
        .added => "Added",
        .removed => "Removed",
        .excluded => "Excluded",
        .included => "Included",
    };
}
