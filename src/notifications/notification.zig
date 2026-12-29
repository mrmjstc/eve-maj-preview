//! Notification types, their categories, placeholders, and each type's wording.
const std = @import("std");
const template = @import("template.zig");
const log = @import("../log.zig");

const Placeholder = template.Placeholder;
const slog = log.Scoped("notification");

/// Stands in for a character's name in previews, and in tests that have none to use.
pub const SAMPLE_CHARACTER = "Your Pilot";
/// The most a notification's text holds once its placeholders are filled; template.render cuts the rest.
pub const TEXT_MAX: usize = 128;

const CHARACTER: Placeholder = .{ .name = "character", .field = .character };
const CHARACTER_ONLY = [_]Placeholder{CHARACTER};
const PILOT = [_]Placeholder{ .{ .name = "pilot", .field = .source }, CHARACTER };
const LEADER = [_]Placeholder{ .{ .name = "leader", .field = .source }, CHARACTER };
const COMPRESSION = [_]Placeholder{ .{ .name = "ore", .field = .source }, .{ .name = "result", .field = .target }, CHARACTER };
const MODULE = [_]Placeholder{ .{ .name = "module", .field = .source }, CHARACTER };
const FUEL = [_]Placeholder{ .{ .name = "module", .field = .source }, .{ .name = "fuel", .field = .target }, CHARACTER };
const CRYSTAL = [_]Placeholder{ .{ .name = "module", .field = .source }, .{ .name = "crystal", .field = .target }, CHARACTER };
const ATTACKER = [_]Placeholder{ .{ .name = "attacker", .field = .source }, CHARACTER };
const JAMMER = [_]Placeholder{ .{ .name = "attacker", .field = .source }, .{ .name = "module", .field = .target }, CHARACTER };
const OBJECT = [_]Placeholder{ .{ .name = "object", .field = .source }, CHARACTER };
const DESTINATION = [_]Placeholder{ .{ .name = "system", .field = .target }, CHARACTER };
const LEFT_BEHIND = [_]Placeholder{ .{ .name = "system", .field = .source }, .{ .name = "group_system", .field = .target }, CHARACTER };
const GROUP = [_]Placeholder{ .{ .name = "group", .field = .target }, CHARACTER };
const PROFILE = [_]Placeholder{.{ .name = "profile", .field = .target }};
const MESSAGE = [_]Placeholder{ .{ .name = "message", .field = .source }, CHARACTER };
const CHAT_PILOT: Placeholder = .{ .name = "pilot", .field = .source };
const CHAT_CHANNEL: Placeholder = .{ .name = "channel", .field = .channel };
const CHAT_MESSAGE: Placeholder = .{ .name = "message", .field = .message };
const CHAT_INTEL = [_]Placeholder{ .{ .name = "system", .field = .target }, .{ .name = "jumps", .field = .jumps }, CHAT_PILOT, CHAT_CHANNEL, CHAT_MESSAGE, CHARACTER };
const CHAT_KEYWORD = [_]Placeholder{ .{ .name = "keyword", .field = .target }, CHAT_PILOT, CHAT_CHANNEL, CHAT_MESSAGE, CHARACTER };
/// {jumps} is spelled out here by intelText; custom wording gets the bare number.
const CHAT_INTEL_WORDING = "{system} ({jumps}): {message}";
/// For a message that said nothing but the system's name.
const CHAT_INTEL_BARE_WORDING = "{system} ({jumps})";
/// For a system a client is in, where the distance says nothing.
const CHAT_INTEL_HERE_WORDING = "{system}: {message}";
const CHAT_INTEL_HERE_BARE_WORDING = "{system}";
/// Fits " jumps" after a jump count.
const JUMPS_TEXT_MAX = 16;
const CHAT_KEYWORD_WORDING = "{channel}: {message}";

/// The start of a notification's text, drawn in its own colour.
pub const Lead = struct {
    /// Bytes of the text.
    length: usize,
    color: u32,
};

pub const Kind = enum {
    fleet_invite,
    fleet_follow,
    fleet_regroup,
    fleet_disband,
    conversation_invite,
    mining_compression,
    asteroid_depleted,
    mining_idle,
    mining_stopped,
    cargo_full,
    taking_damage,
    attacked_by_player,
    energy_neutralized,
    stopped_shooting,
    warp_scrambled,
    warp_disrupted,
    ecm_jammed,
    decloak,
    observatory_decloak,
    cloak_failed,
    crystal_broke,
    laser_out_of_range,
    out_of_charges,
    capacitor_empty,
    fuel_missing,
    ansiblex_low_capacitor,
    self_destruct,
    docking,
    autopilot_reached,
    autopilot_approaching,
    jump_range,
    aggression_cant_jump,
    cloaked_cant_warp,
    warp_bubble,
    warp_path_bubble,
    conduit_jump,
    jump_cloning,
    system_change,
    travel_left_behind,
    chat_intel,
    chat_keyword,
    group_membership,
    cycle_exclusion,
    hotkey_suspend,
    profile_switch,
    auto_minimize_toggle,
    saved_position_move,
    generic,
};

/// For the History Panel's category filter buttons, and the order the config dialog lists types in.
pub const Category = enum {
    fleet,
    mining,
    combat,
    navigation,
    chat,
    general,
};

pub const State = enum { on, off, added, removed, suspended, resumed, excluded, included, started, aborted };

/// A notification before it's rendered to text.
pub const Notification = struct {
    notification_type: Kind,
    state: ?State = null,
    /// Borrowed.
    source: ?[]const u8 = null,
    /// Borrowed.
    target: ?[]const u8 = null,
    /// Borrowed; chat alerts only.
    channel: ?[]const u8 = null,
    /// Borrowed; chat alerts only.
    message: ?[]const u8 = null,
    /// Borrowed; chat alerts only, and already text, as the template only fills in text.
    jumps: ?[]const u8 = null,
    /// Which of the profile's chat alert rules raised it, whose settings then replace the type's.
    chat_rule_index: ?usize = null,
    /// Shared by one alert's copies, queued in a row; only the first shown makes a sound or a history entry.
    alert_group: ?u64 = null,
};

/// Null or empty uses the default wording.
pub const CustomText = struct {
    /// Borrowed.
    primary: ?[]const u8 = null,
    /// Borrowed; used when the notification is in its type's altState.
    alt: ?[]const u8 = null,
};

pub fn categoryOf(notification_type: Kind) Category {
    return switch (notification_type) {
        .fleet_invite, .fleet_follow, .fleet_regroup, .fleet_disband => .fleet,
        .mining_compression, .asteroid_depleted, .mining_idle, .mining_stopped, .cargo_full, .crystal_broke, .laser_out_of_range => .mining,
        .taking_damage, .attacked_by_player, .energy_neutralized, .stopped_shooting, .warp_scrambled, .warp_disrupted, .ecm_jammed, .decloak, .observatory_decloak, .cloak_failed, .out_of_charges, .capacitor_empty, .fuel_missing, .self_destruct, .warp_bubble, .warp_path_bubble => .combat,
        .docking, .autopilot_reached, .autopilot_approaching, .jump_range, .aggression_cant_jump, .cloaked_cant_warp, .ansiblex_low_capacitor, .conduit_jump, .jump_cloning, .system_change, .travel_left_behind => .navigation,
        .chat_intel, .chat_keyword => .chat,
        .conversation_invite, .group_membership, .cycle_exclusion, .hotkey_suspend, .profile_switch, .auto_minimize_toggle, .saved_position_move, .generic => .general,
    };
}

/// How much of a chat intel alert's `shown_text` is its system; null for other types, or custom wording that doesn't start with it.
pub fn systemLeadLength(notification: Notification, shown_text: []const u8) ?usize {
    if (notification.notification_type != .chat_intel) return null;
    const system = notification.target orelse return null;
    return if (std.mem.startsWith(u8, shown_text, system)) system.len else null;
}

/// Feedback for something the user just did, as opposed to a game event.
pub fn isUserAction(notification_type: Kind) bool {
    return switch (notification_type) {
        .group_membership, .cycle_exclusion, .hotkey_suspend, .profile_switch, .auto_minimize_toggle, .saved_position_move => true,
        .fleet_invite, .fleet_follow, .fleet_regroup, .fleet_disband, .conversation_invite, .mining_compression, .asteroid_depleted, .mining_idle, .mining_stopped, .cargo_full, .taking_damage, .attacked_by_player, .energy_neutralized, .stopped_shooting, .warp_scrambled, .warp_disrupted, .ecm_jammed, .decloak, .observatory_decloak, .cloak_failed, .crystal_broke, .laser_out_of_range, .out_of_charges, .capacitor_empty, .fuel_missing, .ansiblex_low_capacitor, .self_destruct, .docking, .autopilot_reached, .autopilot_approaching, .jump_range, .aggression_cant_jump, .cloaked_cant_warp, .warp_bubble, .warp_path_bubble, .conduit_jump, .jump_cloning, .system_change, .travel_left_behind, .chat_intel, .chat_keyword, .generic => false,
    };
}

/// notifyAll types, one popup for every client, have no `{character}`.
pub fn placeholders(notification_type: Kind) []const Placeholder {
    return switch (notification_type) {
        .fleet_invite, .conversation_invite => &PILOT,
        .fleet_follow, .fleet_regroup => &LEADER,
        .mining_compression => &COMPRESSION,
        .asteroid_depleted, .cargo_full, .laser_out_of_range, .out_of_charges, .capacitor_empty => &MODULE,
        .fuel_missing => &FUEL,
        .crystal_broke => &CRYSTAL,
        .attacked_by_player, .energy_neutralized, .warp_scrambled, .warp_disrupted => &ATTACKER,
        .ecm_jammed => &JAMMER,
        .decloak, .warp_bubble, .warp_path_bubble => &OBJECT,
        .system_change, .conduit_jump => &DESTINATION,
        .travel_left_behind => &LEFT_BEHIND,
        .chat_intel => &CHAT_INTEL,
        .chat_keyword => &CHAT_KEYWORD,
        .group_membership => &GROUP,
        .profile_switch => &PROFILE,
        .generic => &MESSAGE,
        .hotkey_suspend, .auto_minimize_toggle => &.{},
        .fleet_disband, .mining_idle, .mining_stopped, .taking_damage, .stopped_shooting, .observatory_decloak, .cloak_failed, .self_destruct, .docking, .autopilot_reached, .autopilot_approaching, .jump_range, .aggression_cant_jump, .cloaked_cant_warp, .ansiblex_low_capacitor, .jump_cloning, .cycle_exclusion, .saved_position_move => &CHARACTER_ONLY,
    };
}

/// A two-state type's second state, which has its own custom text.
pub fn altState(notification_type: Kind) ?State {
    return switch (notification_type) {
        .self_destruct => .aborted,
        .hotkey_suspend => .resumed,
        .auto_minimize_toggle => .off,
        .group_membership => .removed,
        .cycle_exclusion => .included,
        .fleet_invite, .fleet_follow, .fleet_regroup, .fleet_disband, .conversation_invite, .mining_compression, .asteroid_depleted, .mining_idle, .mining_stopped, .cargo_full, .taking_damage, .attacked_by_player, .energy_neutralized, .stopped_shooting, .warp_scrambled, .warp_disrupted, .ecm_jammed, .decloak, .observatory_decloak, .cloak_failed, .crystal_broke, .laser_out_of_range, .out_of_charges, .capacitor_empty, .fuel_missing, .ansiblex_low_capacitor, .docking, .autopilot_reached, .autopilot_approaching, .jump_range, .aggression_cant_jump, .cloaked_cant_warp, .warp_bubble, .warp_path_bubble, .conduit_jump, .jump_cloning, .system_change, .travel_left_behind, .chat_intel, .chat_keyword, .profile_switch, .saved_position_move, .generic => null,
    };
}

/// Representative field values for the config dialog's Test button and preview.
pub fn sample(notification_type: Kind) Notification {
    return switch (notification_type) {
        .self_destruct => .{ .notification_type = notification_type, .state = .started },
        .cycle_exclusion => .{ .notification_type = notification_type, .state = .excluded },
        .hotkey_suspend => .{ .notification_type = notification_type, .state = .suspended },
        .auto_minimize_toggle => .{ .notification_type = notification_type, .state = .on },
        .group_membership => .{ .notification_type = notification_type, .state = .added, .target = "Hotkey Group 1" },
        .profile_switch => .{ .notification_type = notification_type, .target = "Default" },
        .system_change, .conduit_jump => .{ .notification_type = notification_type, .target = "Jita" },
        .travel_left_behind => .{ .notification_type = notification_type, .source = "Perimeter", .target = "Jita" },
        .chat_intel => .{
            .notification_type = notification_type,
            .source = "Some Pilot",
            .target = "Perimeter",
            .channel = "Intel",
            .message = "Perimeter spike 10",
            .jumps = "2",
        },
        .chat_keyword => .{
            .notification_type = notification_type,
            .source = "Some Pilot",
            .target = "bubble",
            .channel = "Fleet",
            .message = "bubble on the gate",
        },
        .generic => .{ .notification_type = notification_type, .source = "Generic notification" },
        .fleet_invite, .conversation_invite => .{ .notification_type = notification_type, .source = "Some Pilot" },
        .fleet_follow, .fleet_regroup => .{ .notification_type = notification_type, .source = "Fleet Commander" },
        .mining_compression => .{ .notification_type = notification_type, .source = "Veldspar", .target = "10 Compressed Veldspar" },
        .asteroid_depleted, .cargo_full => .{ .notification_type = notification_type, .source = "Miner II" },
        .out_of_charges => .{ .notification_type = notification_type, .source = "Torpedo Launcher II" },
        .capacitor_empty => .{ .notification_type = notification_type, .source = "Large Shield Booster II" },
        .fuel_missing => .{ .notification_type = notification_type, .source = "Capital Industrial Core II", .target = "Heavy Water" },
        .laser_out_of_range => .{ .notification_type = notification_type, .source = "Modulated Strip Miner II" },
        .crystal_broke => .{ .notification_type = notification_type, .source = "Modulated Strip Miner II", .target = "Veldspar Mining Crystal II" },
        .attacked_by_player, .energy_neutralized, .warp_scrambled, .warp_disrupted => .{ .notification_type = notification_type, .source = "Hostile Pilot" },
        .ecm_jammed => .{ .notification_type = notification_type, .source = "Hostile Pilot", .target = "Magnetometric ECM II" },
        .decloak => .{ .notification_type = notification_type, .source = "Guristas Pith Ship" },
        .warp_bubble, .warp_path_bubble => .{ .notification_type = notification_type, .source = "Warp Disrupt Probe" },
        .fleet_disband, .mining_idle, .mining_stopped, .taking_damage, .stopped_shooting, .observatory_decloak, .cloak_failed, .docking, .autopilot_reached, .autopilot_approaching, .jump_range, .aggression_cant_jump, .cloaked_cant_warp, .ansiblex_low_capacitor, .jump_cloning, .saved_position_move => .{ .notification_type = notification_type },
    };
}

/// Falls back to defaultText when unset or a used placeholder has no value; may borrow from `buffer` or `notification`.
pub fn text(notification: Notification, custom: CustomText, character_name: ?[]const u8, buffer: []u8) []const u8 {
    const is_alt = if (altState(notification.notification_type)) |alt| notification.state == alt else false;
    const custom_text = (if (is_alt) custom.alt else custom.primary) orelse return defaultText(notification, buffer);
    if (custom_text.len == 0) return defaultText(notification, buffer);

    return template.render(custom_text, placeholders(notification.notification_type), templateValues(notification, character_name), buffer) orelse {
        slog.debug("Custom {s} text uses a placeholder this event has no value for, using the default", .{@tagName(notification.notification_type)});
        return defaultText(notification, buffer);
    };
}

/// Borrows from both arguments.
pub fn templateValues(notification: Notification, character_name: ?[]const u8) template.Values {
    return .{
        .source = notification.source,
        .target = notification.target,
        .character = character_name,
        .channel = notification.channel,
        .message = notification.message,
        .jumps = notification.jumps,
    };
}

/// Built-in wording for each type; may borrow from `buffer` or `notification`.
pub fn defaultText(notification: Notification, buffer: []u8) []const u8 {
    return switch (notification.notification_type) {
        .fleet_invite => "Fleet invite",
        .fleet_follow => "Following",
        .fleet_regroup => "Regrouping",
        .fleet_disband => "Fleet disbanding",
        .conversation_invite => "Convo request",
        .jump_cloning => "Jump Cloning",
        .mining_compression => "Compressed",
        .asteroid_depleted => "Asteroid Depleted",
        .mining_idle => "Mining idle",
        .mining_stopped => "Mining stopped",
        .cargo_full => "Cargo full",
        .taking_damage => "Taking damage",
        .attacked_by_player => "Attacked by player",
        .energy_neutralized => "Energy neutralized",
        .stopped_shooting => "Stopped shooting",
        .warp_scrambled => "Warp Scrambled",
        .warp_disrupted, .warp_bubble => "Warp Disrupted",
        .warp_path_bubble => withField(buffer, "{s} in warp path", notification.source, "Bubble in warp path"),
        .ecm_jammed => "ECM Jammed",
        .decloak => "Decloaked",
        .observatory_decloak => "Observatory Decloak",
        .cloak_failed => "Can't cloak",
        .crystal_broke => "Crystal broke",
        .laser_out_of_range => "Laser out of range",
        .out_of_charges => withField(buffer, "{s} empty", notification.source, "Out of charges"),
        .capacitor_empty => withField(buffer, "Cap empty: {s}", notification.source, "Capacitor empty"),
        .fuel_missing => withField(buffer, "Out of {s}", notification.target, "Fuel missing"),
        .self_destruct => if (notification.state == .aborted) "Self-Destruct Aborted" else "Self-Destruct",
        .docking => "Docking",
        .autopilot_reached => "Waypoint reached",
        .autopilot_approaching => "Approaching",
        .jump_range => "Can't Jump: Range",
        .aggression_cant_jump => "Can't Jump: Aggression",
        .cloaked_cant_warp => "Can't Warp: Cloaked",
        .ansiblex_low_capacitor => "Ansiblex low on cap",
        .conduit_jump => withField(buffer, "Taking Conduit to {s}", notification.target, "Conduit Jump"),
        .system_change => withField(buffer, "Jumped to {s}", notification.target, "Jumped"),
        .travel_left_behind => withField(buffer, "Left behind in {s}", notification.source, "Left behind"),
        .chat_intel => intelText(notification, buffer),
        .chat_keyword => chatText(notification, CHAT_KEYWORD_WORDING, &CHAT_KEYWORD, "Chat keyword", buffer),
        .group_membership => if (notification.state == .removed)
            withField(buffer, "Removed from {s}", notification.target, "Removed from group")
        else
            withField(buffer, "Added to {s}", notification.target, "Added to group"),
        .cycle_exclusion => if (notification.state == .excluded) "Excluded" else "Included",
        .hotkey_suspend => if (notification.state == .suspended) "Hotkeys suspended" else "Hotkeys resumed",
        .profile_switch => withField(buffer, "Profile: {s}", notification.target, "Profile switched"),
        .auto_minimize_toggle => if (notification.state == .on) "Auto-minimize on" else "Auto-minimize off",
        .saved_position_move => "Moved to saved position",
        .generic => notification.source orelse "",
    };
}

/// Through the template rather than a format, so a long message is cut instead of losing the whole text.
fn chatText(notification: Notification, wording: []const u8, chat_placeholders: []const Placeholder, fallback: []const u8, buffer: []u8) []const u8 {
    return template.render(wording, chat_placeholders, templateValues(notification, null), buffer) orelse fallback;
}

/// The wording leads with the system, so the message drops its name; custom wording still gets the whole message.
fn intelText(notification: Notification, buffer: []u8) []const u8 {
    var shown = notification;
    var is_bare = false;
    var message_buffer: [TEXT_MAX]u8 = undefined;
    var jumps_buffer: [JUMPS_TEXT_MAX]u8 = undefined;
    if (notification.jumps) |jumps| {
        shown.jumps = if (std.mem.eql(u8, jumps, "1")) withField(&jumps_buffer, "{s} jump", jumps, jumps) else withField(&jumps_buffer, "{s} jumps", jumps, jumps);
    }
    if (notification.target) |system| {
        if (notification.message) |message| {
            const trimmed = withoutName(message, system, &message_buffer);
            shown.message = trimmed;
            is_bare = trimmed.len == 0;
        }
    }
    const is_here = if (notification.jumps) |jumps| std.mem.eql(u8, jumps, "0") else false;
    const wording = if (is_here)
        (if (is_bare) CHAT_INTEL_HERE_BARE_WORDING else CHAT_INTEL_HERE_WORDING)
    else
        (if (is_bare) CHAT_INTEL_BARE_WORDING else CHAT_INTEL_WORDING);
    return chatText(shown, wording, &CHAT_INTEL, "Chat intel", buffer);
}

/// `message` without whole-word matches of `name` in any case, or the punctuation that leaves at its ends; cut to `out`'s length, pointing into it.
fn withoutName(message: []const u8, name: []const u8, out: []u8) []const u8 {
    var length: usize = 0;
    var index: usize = 0;
    while (index < message.len) {
        if (isNameAt(message, name, index)) {
            index += name.len;
            if (index < message.len and message[index] == ' ') index += 1;
            continue;
        }
        if (length == out.len) break;
        out[length] = message[index];
        length += 1;
        index += 1;
    }
    return std.mem.trim(u8, out[0..length], " ,:;*");
}

fn isNameAt(message: []const u8, name: []const u8, index: usize) bool {
    if (!std.ascii.startsWithIgnoreCase(message[index..], name)) return false;
    const end = index + name.len;
    const is_start_clear = index == 0 or !isNameByte(message[index - 1]);
    return is_start_clear and (end == message.len or !isNameByte(message[end]));
}

/// Hyphens count, as they're part of many system names; bytes of a multi-byte character too.
fn isNameByte(byte: u8) bool {
    return std.ascii.isAlphanumeric(byte) or byte == '-' or byte >= 0x80;
}

fn withField(buffer: []u8, comptime format: []const u8, field: ?[]const u8, fallback: []const u8) []const u8 {
    const value = field orelse return fallback;
    return std.mem.print(buffer, format, .{value}) catch |err| {
        slog.warn("Failed to fit notification text for '{f}', using \"{s}\": {}", .{ log.gameText(value), fallback, err });
        return fallback;
    };
}

const testing = std.testing;

test "defaultText inserts the target, or falls back without one" {
    var buffer: [64]u8 = undefined;
    try testing.expectEqualStrings("Taking Conduit to Ahbazon", defaultText(.{ .notification_type = .conduit_jump, .target = "Ahbazon" }, &buffer));
    try testing.expectEqualStrings("Conduit Jump", defaultText(.{ .notification_type = .conduit_jump }, &buffer));
    try testing.expectEqualStrings("Jumped to Jita", defaultText(.{ .notification_type = .system_change, .target = "Jita" }, &buffer));
    try testing.expectEqualStrings("Left behind in Perimeter", defaultText(.{
        .notification_type = .travel_left_behind,
        .source = "Perimeter",
        .target = "Jita",
    }, &buffer));
    try testing.expectEqualStrings("Profile switched", defaultText(.{ .notification_type = .profile_switch }, &buffer));
}

test "defaultText names what ran out, or falls back without it" {
    var buffer: [64]u8 = undefined;
    try testing.expectEqualStrings("Torpedo Launcher II empty", defaultText(.{ .notification_type = .out_of_charges, .source = "Torpedo Launcher II" }, &buffer));
    try testing.expectEqualStrings("Cap empty: Large Shield Booster II", defaultText(.{ .notification_type = .capacitor_empty, .source = "Large Shield Booster II" }, &buffer));
    try testing.expectEqualStrings("Capacitor empty", defaultText(.{ .notification_type = .capacitor_empty }, &buffer));
    try testing.expectEqualStrings("Out of Heavy Water", defaultText(.{ .notification_type = .fuel_missing, .source = "Capital Industrial Core II", .target = "Heavy Water" }, &buffer));
    try testing.expectEqualStrings("Fuel missing", defaultText(.{ .notification_type = .fuel_missing }, &buffer));
}

test "defaultText falls back when the text doesn't fit the buffer" {
    var buffer: [8]u8 = undefined;
    try testing.expectEqualStrings("Jumped", defaultText(.{ .notification_type = .system_change, .target = "Jita" }, &buffer));
}

test "defaultText words each state" {
    var buffer: [64]u8 = undefined;
    try testing.expectEqualStrings("Self-Destruct", defaultText(.{ .notification_type = .self_destruct, .state = .started }, &buffer));
    try testing.expectEqualStrings("Self-Destruct Aborted", defaultText(.{ .notification_type = .self_destruct, .state = .aborted }, &buffer));
    try testing.expectEqualStrings("Added to Wing A", defaultText(.{ .notification_type = .group_membership, .state = .added, .target = "Wing A" }, &buffer));
    try testing.expectEqualStrings("Removed from Wing A", defaultText(.{
        .notification_type = .group_membership,
        .state = .removed,
        .target = "Wing A",
    }, &buffer));
    try testing.expectEqualStrings("Hotkeys suspended", defaultText(.{ .notification_type = .hotkey_suspend, .state = .suspended }, &buffer));
    try testing.expectEqualStrings("Hotkeys resumed", defaultText(.{ .notification_type = .hotkey_suspend, .state = .resumed }, &buffer));
    try testing.expectEqualStrings("Auto-minimize off", defaultText(.{ .notification_type = .auto_minimize_toggle, .state = .off }, &buffer));
}

test "defaultText cuts a long chat message rather than dropping it" {
    var buffer: [24]u8 = undefined;
    const long_message: Notification = .{ .notification_type = .chat_keyword, .channel = "Fleet", .message = "bubble on the gate and more besides" };
    try testing.expectEqualStrings("Fleet: bubble on the gat", defaultText(long_message, &buffer));
    try testing.expectEqualStrings("Chat keyword", defaultText(.{ .notification_type = .chat_keyword }, &buffer));
}

test "defaultText leads intel with the system and how far off it is" {
    var buffer: [64]u8 = undefined;
    const intel: Notification = .{ .notification_type = .chat_intel, .target = "Perimeter", .message = "Perimeter 3 hostiles on gate", .jumps = "1" };
    try testing.expectEqualStrings("Perimeter (1 jump): 3 hostiles on gate", defaultText(intel, &buffer));
    var further = intel;
    further.jumps = "2";
    try testing.expectEqualStrings("Perimeter (2 jumps): 3 hostiles on gate", defaultText(further, &buffer));
}

test "defaultText leaves the distance out of intel in a client's own system" {
    var buffer: [64]u8 = undefined;
    const intel: Notification = .{ .notification_type = .chat_intel, .target = "Perimeter", .message = "Perimeter 3 hostiles on gate", .jumps = "0" };
    try testing.expectEqualStrings("Perimeter: 3 hostiles on gate", defaultText(intel, &buffer));
    var bare = intel;
    bare.message = "Perimeter";
    try testing.expectEqualStrings("Perimeter", defaultText(bare, &buffer));
}

test "systemLeadLength covers a leading system, in intel alone" {
    const intel: Notification = .{ .notification_type = .chat_intel, .target = "Perimeter" };
    try testing.expectEqual(9, systemLeadLength(intel, "Perimeter (1 jump): gang"));
    try testing.expectEqual(null, systemLeadLength(intel, "1: Perimeter gang"));
    try testing.expectEqual(null, systemLeadLength(.{ .notification_type = .chat_keyword, .target = "bubble" }, "bubble up"));
}

test "custom wording gets the bare jump count and the whole message" {
    var buffer: [64]u8 = undefined;
    const intel: Notification = .{ .notification_type = .chat_intel, .target = "Perimeter", .message = "Perimeter gang", .jumps = "2" };
    try testing.expectEqualStrings("2: Perimeter gang", text(intel, .{ .primary = "{jumps}: {message}" }, null, &buffer));
}

test "defaultText shows intel that only named the system without a dangling colon" {
    var buffer: [64]u8 = undefined;
    const intel: Notification = .{ .notification_type = .chat_intel, .target = "Perimeter", .message = "Perimeter", .jumps = "1" };
    try testing.expectEqualStrings("Perimeter (1 jump)", defaultText(intel, &buffer));
}

test "withoutName takes out the whole name in any case, wherever it sits" {
    var buffer: [64]u8 = undefined;
    try testing.expectEqualStrings("Kllaus Fehrnah", withoutName("Kllaus Fehrnah HED-GP", "HED-GP", &buffer));
    try testing.expectEqualStrings("hostile", withoutName("c-j6mt hostile", "C-J6MT", &buffer));
    try testing.expectEqualStrings("3 hostiles", withoutName("Perimeter, 3 hostiles", "Perimeter", &buffer));
    try testing.expectEqualStrings("spike", withoutName("New Caldari spike", "New Caldari", &buffer));
    try testing.expectEqualStrings("gang gone", withoutName("Hek gang Hek gone", "Hek", &buffer));
    try testing.expectEqualStrings("9+", withoutName("G-Q5JU* 9+", "G-Q5JU", &buffer));
    try testing.expectEqualStrings("Shiroji", withoutName("Shiroji N3-JBX*", "N3-JBX", &buffer));
}

test "withoutName leaves a name inside a longer word or system" {
    var buffer: [64]u8 = undefined;
    try testing.expectEqualStrings("Hekate gang", withoutName("Hekate gang", "Hek", &buffer));
    try testing.expectEqualStrings("X-1QGA hostile", withoutName("X-1QGA hostile", "1QGA", &buffer));
}

test "text fills custom wording, picking the alt state's own" {
    var buffer: [64]u8 = undefined;
    const custom: CustomText = .{ .primary = "{character} invited by {pilot}", .alt = "unused" };
    try testing.expectEqualStrings("Main invited by Some Pilot", text(.{ .notification_type = .fleet_invite, .source = "Some Pilot" }, custom, "Main", &buffer));

    const self_destruct: CustomText = .{ .primary = "Boom", .alt = "Phew" };
    try testing.expectEqualStrings("Boom", text(.{ .notification_type = .self_destruct, .state = .started }, self_destruct, null, &buffer));
    try testing.expectEqualStrings("Phew", text(.{ .notification_type = .self_destruct, .state = .aborted }, self_destruct, null, &buffer));
}

test "text falls back to the default wording when unset or missing a value" {
    var buffer: [64]u8 = undefined;
    try testing.expectEqualStrings("Fleet invite", text(.{ .notification_type = .fleet_invite }, .{}, null, &buffer));
    try testing.expectEqualStrings("Fleet invite", text(.{ .notification_type = .fleet_invite }, .{ .primary = "" }, null, &buffer));
    try testing.expectEqualStrings("Fleet invite", text(.{ .notification_type = .fleet_invite }, .{ .primary = "From {pilot}" }, null, &buffer));
    try testing.expectEqualStrings("Self-Destruct Aborted", text(.{ .notification_type = .self_destruct, .state = .aborted }, .{ .primary = "Boom" }, null, &buffer));
}

test "every placeholder a type offers is filled by its sample" {
    for (std.enums.values(Kind)) |notification_type| {
        const example = sample(notification_type);
        for (placeholders(notification_type)) |placeholder| {
            const value = switch (placeholder.field) {
                .source => example.source,
                .target => example.target,
                .character => SAMPLE_CHARACTER,
                .channel => example.channel,
                .message => example.message,
                .jumps => example.jumps,
            };
            try testing.expect(value != null);
        }
    }
}

test "every notification type's sample has wording" {
    var buffer: [64]u8 = undefined;
    for (std.enums.values(Kind)) |notification_type| {
        try testing.expect(defaultText(sample(notification_type), &buffer).len > 0);
    }
}
