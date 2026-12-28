//! Which gamelog lines raise a notification, and of what type.
const std = @import("std");
const notification = @import("notification.zig");
const lines = @import("../chatlog/lines.zig");
const log_strings = @import("../chatlog/log_strings.zig");
const log_template = @import("../chatlog/log_template.zig");

const Notification = notification.Notification;
const Pattern = log_template.Pattern;

/// The other client languages' wording for question lines, tried once the English rules find nothing.
const LOCALIZED_QUESTIONS = [_]LocalizedEvent{
    .{ .kind = .fleet_invite, .patterns = &log_strings.FLEET_INVITES },
};

/// The other client languages' wording for notify lines, tried in order: an observatory decloak has to come before a proximity one.
const LOCALIZED_NOTIFICATIONS = [_]LocalizedEvent{
    .{ .kind = .fleet_follow, .patterns = &log_strings.FLEET_FOLLOWS },
    .{ .kind = .fleet_regroup, .patterns = &log_strings.FLEET_REGROUPS },
    .{ .kind = .fleet_disband, .patterns = &log_strings.FLEET_DISBANDS },
    .{ .kind = .jump_cloning, .patterns = &log_strings.CLONE_JUMPS },
    .{ .kind = .mining_compression, .patterns = &log_strings.COMPRESSIONS },
    .{ .kind = .asteroid_depleted, .patterns = &log_strings.ASTEROIDS_DEPLETED },
    .{ .kind = .cargo_full, .patterns = &log_strings.CARGO_FULL },
    .{ .kind = .observatory_decloak, .patterns = &log_strings.PULSE_DECLOAKS },
    .{ .kind = .decloak, .patterns = &log_strings.PROXIMITY_DECLOAKS },
    .{ .kind = .cloak_failed, .patterns = &log_strings.CLOAK_FAILURES },
    .{ .kind = .crystal_broke, .patterns = &log_strings.CRYSTALS_BROKEN },
    .{ .kind = .laser_out_of_range, .patterns = &log_strings.MINING_RANGES },
    .{ .kind = .out_of_charges, .patterns = &log_strings.MODULES_OUT_OF_CHARGES },
    .{ .kind = .self_destruct, .patterns = &log_strings.SELF_DESTRUCTS, .state = .started },
    .{ .kind = .self_destruct, .patterns = &log_strings.SELF_DESTRUCT_ABORTS, .state = .aborted },
    .{ .kind = .docking, .patterns = &log_strings.DOCKING_REFUSALS },
    .{ .kind = .autopilot_reached, .patterns = &log_strings.WAYPOINTS_REACHED },
    .{ .kind = .autopilot_approaching, .patterns = &log_strings.AUTOPILOT_APPROACHES },
    .{ .kind = .jump_range, .patterns = &log_strings.JUMP_RANGES },
    .{ .kind = .warp_bubble, .patterns = &log_strings.WARP_BUBBLES },
    .{ .kind = .warp_path_bubble, .patterns = &log_strings.WARP_PATH_BUBBLES },
    .{ .kind = .aggression_cant_jump, .patterns = &log_strings.AGGRESSION_JUMPS },
    .{ .kind = .cloaked_cant_warp, .patterns = &log_strings.CLOAKED_WARPS },
};

/// The other client languages' wording for combat lines.
const LOCALIZED_COMBAT = [_]LocalizedEvent{
    .{ .kind = .warp_scrambled, .patterns = &log_strings.WARP_SCRAMBLES },
    .{ .kind = .warp_disrupted, .patterns = &log_strings.WARP_DISRUPTIONS },
    .{ .kind = .ecm_jammed, .patterns = &log_strings.JAMS },
    .{ .kind = .ecm_jammed, .patterns = &log_strings.TARGET_LOCKS_BROKEN },
};

/// Too little capacitor or fuel, read from notify and info lines alike.
const LOCALIZED_SHORTAGES = [_]LocalizedEvent{
    .{ .kind = .capacitor_empty, .patterns = &log_strings.CAPACITOR_SHORTFALLS },
    .{ .kind = .ansiblex_low_capacitor, .patterns = &log_strings.ANSIBLEX_SHORTFALLS },
    .{ .kind = .fuel_missing, .patterns = &log_strings.FUEL_SHORTAGES },
};

/// The other client languages' wording for untyped lines.
const LOCALIZED_UNTYPED = [_]LocalizedEvent{
    .{ .kind = .conversation_invite, .patterns = &log_strings.CONVERSATION_INVITES },
};

const LocalizedEvent = struct {
    kind: notification.Kind,
    patterns: []const Pattern,
    state: ?notification.State = null,
};

/// Classifies an HTML-stripped gamelog line, null if it needs no popup; field slices borrow from `event_text` or the static system names.
pub fn classify(event_text: []const u8) ?Notification {
    // EVE gamelog format: "[ timestamp ] (type) message"
    var text_start_index: usize = 0;
    if (std.mem.find(u8, event_text, "]")) |close_bracket| {
        text_start_index = close_bracket + 1;
    }

    const remaining = std.mem.trim(u8, event_text[text_start_index..], " \t\r\n");

    if (std.mem.startsWith(u8, remaining, "(question)")) {
        return parseQuestionEvent(remaining["(question)".len..]);
    } else if (std.mem.startsWith(u8, remaining, "(notify)")) {
        return parseNotifyEvent(remaining["(notify)".len..]);
    } else if (std.mem.startsWith(u8, remaining, "(None)")) {
        return parseNoneEvent(remaining["(None)".len..]);
    } else if (std.mem.startsWith(u8, remaining, "(combat)")) {
        return parseCombatEvent(remaining["(combat)".len..]);
    } else if (std.mem.startsWith(u8, remaining, "(info)")) {
        return shortageEvent(std.mem.trim(u8, remaining["(info)".len..], " \t\r\n"));
    } else if (std.mem.startsWith(u8, remaining, "(hint)")) {
        return null;
    }

    return genericEvent(remaining);
}

fn textBefore(text: []const u8, suffix: []const u8) ?[]const u8 {
    const end = std.mem.find(u8, text, suffix) orelse return null;
    return nonEmpty(text[0..end]);
}

fn textAfter(text: []const u8, prefix: []const u8) ?[]const u8 {
    const start = std.mem.find(u8, text, prefix) orelse return null;
    return nonEmpty(text[start + prefix.len ..]);
}

fn textAfterLast(text: []const u8, prefix: []const u8) ?[]const u8 {
    const start = std.mem.findLast(u8, text, prefix) orelse return null;
    return nonEmpty(text[start + prefix.len ..]);
}

fn textBetween(text: []const u8, prefix: []const u8, suffix: []const u8) ?[]const u8 {
    const start = (std.mem.find(u8, text, prefix) orelse return null) + prefix.len;
    const end = std.mem.findPos(u8, text, start, suffix) orelse return null;
    return nonEmpty(text[start..end]);
}

fn withoutPrefix(name: ?[]const u8, prefix: []const u8) ?[]const u8 {
    const value = name orelse return null;
    if (!std.mem.startsWith(u8, value, prefix)) return value;
    return nonEmpty(value[prefix.len..]);
}

fn withoutYour(name: ?[]const u8) ?[]const u8 {
    return withoutPrefix(name, "Your ");
}

fn nonEmpty(text: []const u8) ?[]const u8 {
    const trimmed = std.mem.trim(u8, text, " \t.");
    return if (trimmed.len == 0) null else trimmed;
}

fn genericEvent(message: []const u8) ?Notification {
    const cleaned = std.mem.trim(u8, message, " \t\r\n.");
    if (cleaned.len == 0) return null;
    return .{ .notification_type = .generic, .source = cleaned };
}

fn parseQuestionEvent(message: []const u8) ?Notification {
    const trimmed = std.mem.trim(u8, message, " \t\r\n");

    // "<a href...>NAME</a> wants you to join their fleet, do you accept?"
    if (std.mem.find(u8, trimmed, "wants you to join their fleet") != null) {
        return .{ .notification_type = .fleet_invite, .source = textBefore(trimmed, " wants you to join their fleet") };
    }

    return localizedEvent(&LOCALIZED_QUESTIONS, trimmed);
}

fn parseNotifyEvent(message: []const u8) ?Notification {
    const trimmed = std.mem.trim(u8, message, " \t\r\n");

    // "Following [leader] in warp"
    if (std.mem.startsWith(u8, trimmed, "Following ") and std.mem.find(u8, trimmed, " in warp") != null) {
        return .{ .notification_type = .fleet_follow, .source = textBetween(trimmed, "Following ", " in warp") };
    }

    // "Regrouping to [leader]"
    if (std.mem.find(u8, trimmed, "Regrouping to ") != null) {
        return .{ .notification_type = .fleet_regroup, .source = textAfter(trimmed, "Regrouping to ") };
    }

    if (std.mem.find(u8, trimmed, "Your fleet is disbanding") != null) {
        return .{ .notification_type = .fleet_disband };
    }

    if (std.mem.find(u8, trimmed, "Starting clone jumping") != null) {
        return .{ .notification_type = .jump_cloning };
    }

    // "Successfully compressed [ore] into [count] [compressed]"
    if (std.mem.find(u8, trimmed, "Successfully compressed") != null) {
        return .{
            .notification_type = .mining_compression,
            .source = textBetween(trimmed, "compressed ", " into "),
            .target = textAfter(trimmed, " into "),
        };
    }

    // "[miner] deactivates as it finds the resource it was harvesting a pale shadow of its former glory."
    if (std.mem.find(u8, trimmed, "a pale shadow of its former glory") != null) {
        return .{ .notification_type = .asteroid_depleted, .source = withoutYour(textBefore(trimmed, " deactivates as it finds")) };
    }

    // "Your [module] has completed operations. Ship's cargo hold is full."
    if (std.mem.find(u8, trimmed, "cargo hold is full") != null) {
        return .{ .notification_type = .cargo_full, .source = withoutYour(textBefore(trimmed, " has completed operations")) };
    }

    // Checked before the proximity decloak below, whose wording this also contains.
    if (std.mem.find(u8, trimmed, "cloak deactivates") != null and
        std.mem.find(u8, trimmed, "Mobile Observatory") != null)
    {
        return .{ .notification_type = .observatory_decloak };
    }

    // "Your cloak deactivates due to proximity to a nearby [source]"
    if (std.mem.find(u8, trimmed, "cloak deactivates") != null) {
        return .{ .notification_type = .decloak, .source = withoutPrefix(textAfter(trimmed, "proximity to "), "a nearby ") };
    }

    // "Your cloaking systems are unable to activate due to your ship being within..."
    if (std.mem.find(u8, trimmed, "cloaking systems are unable to activate") != null) {
        return .{ .notification_type = .cloak_failed };
    }

    // "[module] deactivates due to the destruction of the [crystal] it was fitted with."
    if (std.mem.find(u8, trimmed, "deactivates due to the destruction") != null) {
        return .{
            .notification_type = .crystal_broke,
            .source = withoutYour(textBefore(trimmed, " deactivates due to the destruction")),
            .target = textBetween(trimmed, "destruction of the ", " it was fitted with") orelse textAfter(trimmed, "destruction of the "),
        };
    }

    // "[module] deactivates without transfering ore to your cargo hold because your ship has strayed to a distance of 30725.48 m, beyond..."
    if (std.mem.find(u8, trimmed, "deactivates without transfering ore") != null) {
        return .{ .notification_type = .laser_out_of_range, .source = withoutYour(textBefore(trimmed, " deactivates without transfering")) };
    }

    // "Torpedo Launcher II has run out of charges", from any module that takes charges, cap boosters included.
    if (std.mem.find(u8, trimmed, " has run out of charges") != null) {
        return .{ .notification_type = .out_of_charges, .source = textBefore(trimmed, " has run out of charges") };
    }

    // Checks for "Your" to avoid triggering on other players' self-destructs.
    if (std.mem.find(u8, trimmed, "Your") != null and std.mem.find(u8, trimmed, "will self-destruct in") != null) {
        return .{ .notification_type = .self_destruct, .state = .started };
    }
    if (std.mem.find(u8, trimmed, "You have aborted the self-destruct") != null) {
        return .{ .notification_type = .self_destruct, .state = .aborted };
    }

    if (std.mem.find(u8, trimmed, "You cannot do that while docking") != null) {
        return .{ .notification_type = .docking };
    }

    if (std.mem.find(u8, trimmed, "Autopilot disabled - Waypoint reached") != null) {
        return .{ .notification_type = .autopilot_reached };
    }

    if (std.mem.find(u8, trimmed, "Autopilot approaching target") != null) {
        return .{ .notification_type = .autopilot_approaching };
    }

    // "Please get within 2500 meters of the stargate to jump."
    if (std.mem.find(u8, trimmed, "get within") != null and std.mem.find(u8, trimmed, "stargate to jump") != null) {
        return .{ .notification_type = .jump_range };
    }

    // "You are within a warp disruption zone. Get 20000.0 meters from Warp Disrupt Probe to warp."
    if (std.mem.find(u8, trimmed, "within a warp disruption zone") != null) {
        return .{ .notification_type = .warp_bubble, .source = textBetween(trimmed, "meters from ", " to warp") };
    }

    // "You cannot enter warp because Warp Disrupt Probe is intersecting your warp path."
    if (std.mem.find(u8, trimmed, " is intersecting your warp path") != null) {
        return .{ .notification_type = .warp_path_bubble, .source = textBetween(trimmed, "because ", " is intersecting") };
    }

    // "The stargate denies you permission to jump for the moment due to your recent acts of aggression."
    if (std.mem.find(u8, trimmed, "recent acts of aggression") != null) {
        return .{ .notification_type = .aggression_cant_jump };
    }

    if (std.mem.find(u8, trimmed, "You cannot warp while you are cloaked") != null) {
        return .{ .notification_type = .cloaked_cant_warp };
    }

    if (lines.conduitDestination(trimmed)) |system| return .{ .notification_type = .conduit_jump, .target = system };
    if (std.mem.find(u8, trimmed, "Conduit Field") != null and std.mem.find(u8, trimmed, "jumps you to") != null) {
        return .{ .notification_type = .conduit_jump };
    }

    return shortageEvent(trimmed) orelse localizedEvent(&LOCALIZED_NOTIFICATIONS, trimmed);
}

/// Too little capacitor or fuel, which the game logs as a notify line, or as an info line when the message has a title.
fn shortageEvent(message: []const u8) ?Notification {
    // "Large Shield Booster II requires 120.0 units of charge. The capacitor has only 40.0 units."
    if (std.mem.find(u8, message, " units of charge. The capacitor has only ") != null) {
        // A jump drive's wording names no module: "Jumping requires 2000.0 units of charge..."
        const module = if (std.mem.startsWith(u8, message, "Jumping ")) null else textBefore(message, " requires ");
        return .{ .notification_type = .capacitor_empty, .source = module };
    }

    // "This Ansiblex gate does not have enough capacitor charge remaining (1500 GJ) for you to jump."
    if (std.mem.find(u8, message, "Ansiblex gate does not have enough capacitor charge remaining") != null) {
        return .{ .notification_type = .ansiblex_low_capacitor };
    }

    // "Capital Industrial Core II requires your ship to be loaded with Heavy Water in order to perform this function..."
    if (std.mem.find(u8, message, " requires your ship to be loaded with ") != null) {
        return .{
            .notification_type = .fuel_missing,
            .source = textBefore(message, " requires your ship"),
            .target = textBetween(message, "loaded with ", " in order to"),
        };
    }

    // "This jump destination requires 500 units of Helium Isotopes, but you only have 20 in your cargo hold."
    if (std.mem.startsWith(u8, message, "This jump destination requires ")) {
        return .{ .notification_type = .fuel_missing, .target = textBetween(message, " of ", ", but ") };
    }

    return localizedEvent(&LOCALIZED_SHORTAGES, message);
}

/// `message` must already be HTML-stripped; the interpreter handles damage and lost energy, which it tells by colour.
fn parseCombatEvent(message: []const u8) ?Notification {
    const trimmed = std.mem.trim(u8, message, " \t\r\n");

    // Must end in "to you!" - a scramble landing on someone else instead reads "...to [target name]!".
    if (std.mem.find(u8, trimmed, "Warp scramble attempt") != null and
        std.mem.endsWith(u8, trimmed, "to you!"))
    {
        return .{ .notification_type = .warp_scrambled, .source = textBetween(trimmed, "attempt from ", " to you!") };
    }

    // Same "to you!" requirement as the scramble check above.
    if (std.mem.find(u8, trimmed, "Warp disruption attempt") != null and
        std.mem.endsWith(u8, trimmed, "to you!"))
    {
        return .{ .notification_type = .warp_disrupted, .source = textBetween(trimmed, "attempt from ", " to you!") };
    }

    // "You're jammed by [ship] <[corp]>[alliance] [pilot] - [module]"
    if (std.mem.startsWith(u8, trimmed, "You're jammed by ")) {
        return .{
            .notification_type = .ecm_jammed,
            .source = textBetween(trimmed, "jammed by ", " - ") orelse textAfter(trimmed, "jammed by "),
            .target = textAfter(trimmed, " - "),
        };
    }

    // "Your target locks broken by Widow [CONDI] [CLGF] [Some Pilot] - - Burst Jammer II": a player's name ends in its own dash.
    if (std.mem.startsWith(u8, trimmed, "Your target locks broken by ")) {
        return .{
            .notification_type = .ecm_jammed,
            .source = textBetween(trimmed, "broken by ", " - ") orelse textAfter(trimmed, "broken by "),
            .target = textAfterLast(trimmed, " - "),
        };
    }

    // Damage starts with its amount and is the busiest line, so it skips the patterns.
    if (trimmed.len == 0 or std.ascii.isDigit(trimmed[0])) return null;
    return localizedEvent(&LOCALIZED_COMBAT, trimmed);
}

fn parseNoneEvent(message: []const u8) ?Notification {
    const trimmed = std.mem.trim(u8, message, " \t\r\n");

    // The chatlog interpreter reads jumps as system changes.
    if (lines.jumpDestination(trimmed) != null) return null;

    // "<a href...>NAME</a> is inviting you to a conversation"
    if (std.mem.find(u8, trimmed, "is inviting you to a conversation") != null) {
        return .{ .notification_type = .conversation_invite, .source = textBefore(trimmed, " is inviting you to a conversation") };
    }

    return localizedEvent(&LOCALIZED_UNTYPED, trimmed) orelse genericEvent(trimmed);
}

/// A line in another client language, read from the game's own wording.
fn localizedEvent(events: []const LocalizedEvent, message: []const u8) ?Notification {
    for (events) |event| {
        const captures = log_template.matchAny(event.patterns, message) orelse continue;
        return .{ .notification_type = event.kind, .state = event.state, .source = captures.source, .target = captures.target };
    }
    return null;
}

const testing = std.testing;
const activity_lines = @import("../activity/lines.zig");

fn classifiedType(line: []const u8) ?notification.Kind {
    const classified = classify(line) orelse return null;
    return classified.notification_type;
}

test "classify maps each notify wording to its type" {
    const cases = [_]struct { []const u8, notification.Kind }{
        .{ "[ 2026.09.06 16:13:00 ] (notify) Following Some Pilot in warp", .fleet_follow },
        .{ "[ 2026.09.06 16:13:00 ] (notify) Regrouping to Some Pilot", .fleet_regroup },
        .{ "[ 2026.09.06 16:13:00 ] (notify) Your fleet is disbanding", .fleet_disband },
        .{ "[ 2026.09.06 16:13:00 ] (notify) Starting clone jumping", .jump_cloning },
        .{ "[ 2026.09.06 16:13:00 ] (notify) Successfully compressed Veldspar into 10 Compressed Veldspar", .mining_compression },
        .{ "[ 2026.09.06 16:13:00 ] (notify) Miner II deactivates as it finds the resource it was harvesting a pale shadow of its former glory.", .asteroid_depleted },
        .{ "[ 2026.09.06 16:13:00 ] (notify) Your Miner II has completed operations. Ship's cargo hold is full.", .cargo_full },
        .{ "[ 2026.09.06 16:13:00 ] (notify) Your cloak deactivates due to proximity to a nearby Stargate (Caldari System).", .decloak },
        .{ "[ 2026.09.06 16:13:00 ] (notify) Your cloaking systems are unable to activate due to your ship being within 2000 meters", .cloak_failed },
        .{ "[ 2026.09.06 16:13:00 ] (notify) Modulated Strip Miner II deactivates due to the destruction of the Veldspar Mining Crystal", .crystal_broke },
        .{ "[ 2026.08.12 20:00:26 ] (notify) Modulated Strip Miner II deactivates without transfering ore to your cargo hold because your ship has strayed to a distance of 30725.48 m, beyond its mining range of 19500.00 m.", .laser_out_of_range },
        .{ "[ 2026.09.06 16:13:00 ] (notify) Bomb Launcher II has run out of charges", .out_of_charges },
        .{ "[ 2026.09.06 16:13:00 ] (notify) You cannot do that while docking", .docking },
        .{ "[ 2026.09.06 16:13:00 ] (notify) Autopilot disabled - Waypoint reached", .autopilot_reached },
        .{ "[ 2026.09.06 16:13:00 ] (notify) Autopilot approaching target", .autopilot_approaching },
        .{ "[ 2026.09.06 16:13:00 ] (notify) Please get within 2500 meters of the stargate to jump.", .jump_range },
        .{ "[ 2026.09.06 16:13:00 ] (notify) You are within a warp disruption zone. Get 20000.0 meters from Warp Disrupt Probe to warp.", .warp_bubble },
        .{ "[ 2026.09.06 16:13:00 ] (notify) The stargate denies you permission to jump for the moment due to your recent acts of aggression.", .aggression_cant_jump },
        .{ "[ 2026.09.06 16:13:00 ] (notify) You cannot warp while you are cloaked.", .cloaked_cant_warp },
    };
    for (cases) |case| {
        try testing.expectEqual(case[1], classifiedType(case[0]).?);
    }
    try testing.expect(classify("[ 2026.09.06 16:13:00 ] (notify) Something the app doesn't know about") == null);
}

test "classify tells an observatory decloak from a proximity decloak" {
    try testing.expectEqual(notification.Kind.observatory_decloak, classifiedType("[ 2026.09.06 16:13:00 ] (notify) Your cloak deactivates due to a pulse from a Mobile Observatory.").?);
}

test "classify only raises a scramble or disruption aimed at you" {
    try testing.expectEqual(notification.Kind.warp_scrambled, classifiedType("[ 2026.09.06 16:13:00 ] (combat) Warp scramble attempt from Some Rat to you!").?);
    try testing.expectEqual(notification.Kind.warp_disrupted, classifiedType("[ 2026.09.06 16:13:00 ] (combat) Warp disruption attempt from Some Rat to you!").?);
    try testing.expect(classify("[ 2026.09.06 16:13:00 ] (combat) Warp scramble attempt from you to Some Rat!") == null);
    try testing.expect(classify("[ 2026.09.06 16:13:00 ] (combat) 484 from Some Rat - Heavy Missile - Hits") == null);
}

test "classify reads who jammed you and with what, but not your own jams" {
    const jammed = classify("[ 2026.11.27 06:01:52 ] (combat) You're jammed by Kitsune <CONDI>[U4D] Ti'Lin Moi Hiru  - Magnetometric ECM II").?;
    try testing.expectEqual(notification.Kind.ecm_jammed, jammed.notification_type);
    try testing.expectEqualStrings("Kitsune <CONDI>[U4D] Ti'Lin Moi Hiru", jammed.source.?);
    try testing.expectEqualStrings("Magnetometric ECM II", jammed.target.?);
    try testing.expect(classify("[ 2026.11.27 06:01:52 ] (combat) You jammed Some Rat - Magnetometric ECM II") == null);
}

test "classify reads who broke your locks with a burst jammer, and with what" {
    var buffer: [1024]u8 = undefined;
    const line = activity_lines.stripHtml("[ 2026.12.15 01:27:03 ] (combat) <color=0x77ffffff><font size=10>Your</font> <color=0xffffffff><b>target locks broken</b> <color=0x77ffffff><font size=10>by</font> <color=0xffffffff><b><font size=12><color=0xFFFFB300> <u><b>Widow</b></u></color></font><font size=12><color=0xFFFFFF66> [<b>CONDI</b>]</color></font> [<b>CLGF</b>]  [Some Pilot]<color=0xFFFFFFFF><b> -</b><color=0x77ffffff><font size=10> - Burst Jammer II</font>", &buffer);
    const jammed = classify(line).?;
    try testing.expectEqual(notification.Kind.ecm_jammed, jammed.notification_type);
    try testing.expectEqualStrings("Widow [CONDI] [CLGF]  [Some Pilot]", jammed.source.?);
    try testing.expectEqualStrings("Burst Jammer II", jammed.target.?);
}

test "classify reads what lies across a refused warp's path" {
    const blocked = classify("[ 2026.12.19 20:11:42 ] (notify) You cannot enter warp because Warp Disrupt Probe is intersecting your warp path.").?;
    try testing.expectEqual(notification.Kind.warp_path_bubble, blocked.notification_type);
    try testing.expectEqualStrings("Warp Disrupt Probe", blocked.source.?);

    const german = classify("[ 2026.12.19 20:11:42 ] (notify) Sie können nicht in den Warpmodus eintreten, da sich Warp Disrupt Probe auf Ihrer Warproute befindet.").?;
    try testing.expectEqual(notification.Kind.warp_path_bubble, german.notification_type);
    try testing.expectEqualStrings("Warp Disrupt Probe", german.source.?);
}

test "classify reads self-destruct start and abort, but not another player's" {
    const started = classify("[ 2026.09.06 16:13:00 ] (notify) Your ship will self-destruct in 120 seconds.").?;
    try testing.expectEqual(notification.Kind.self_destruct, started.notification_type);
    try testing.expectEqual(notification.State.started, started.state.?);

    const aborted = classify("[ 2026.09.06 16:13:00 ] (notify) You have aborted the self-destruct sequence.").?;
    try testing.expectEqual(notification.State.aborted, aborted.state.?);

    try testing.expect(classify("[ 2026.09.06 16:13:00 ] (notify) Some Pilot's ship will self-destruct in 120 seconds.") == null);
}

test "classify reads fleet and conversation invites" {
    try testing.expectEqual(notification.Kind.fleet_invite, classifiedType("[ 2026.09.06 16:13:00 ] (question) Some Pilot wants you to join their fleet, do you accept?").?);
    try testing.expect(classify("[ 2026.09.06 16:13:00 ] (question) Are you sure you want to quit?") == null);
    try testing.expectEqual(notification.Kind.conversation_invite, classifiedType("[ 2026.09.06 16:13:00 ] (None) Some Pilot is inviting you to a conversation").?);
}

test "classify skips hints and jumps, and keeps untagged lines as generic" {
    try testing.expect(classify("[ 2026.09.06 23:07:39 ] (hint) Attempting to join a channel") == null);
    try testing.expect(classify("[ 2026.09.05 01:16:08 ] (None) Jumping from C-J6MT to 8-WYQZ") == null);
    try testing.expect(classify("[ 2026.09.05 01:16:08 ] (None) Springe von Jita nach Perimeter") == null);
    try testing.expect(classify("[ 2026.09.05 01:16:08 ] (None) 从<localized hint=\"Jita\">吉他*</localized>跳到<localized hint=\"Perimeter\">彼尔米特*</localized>") == null);

    const generic = classify("[ 2026.09.05 01:16:08 ] Session changed...").?;
    try testing.expectEqual(notification.Kind.generic, generic.notification_type);
    try testing.expectEqualStrings("Session changed", generic.source.?);
    try testing.expect(classify("[ 2026.09.05 01:16:08 ]  ...") == null);
}

test "classify reads who a fleet or conversation invite is from" {
    try testing.expectEqualStrings("Some Pilot", classify("[ 2026.09.06 16:13:00 ] (question) Some Pilot wants you to join their fleet, do you accept?").?.source.?);
    try testing.expectEqualStrings("Some Pilot", classify("[ 2026.09.06 16:13:00 ] (None) Some Pilot is inviting you to a conversation").?.source.?);
}

test "classify reads the fleet leader being followed or regrouped to" {
    try testing.expectEqualStrings("Fleet Commander", classify("[ 2026.09.06 16:13:00 ] (notify) Following Fleet Commander in warp").?.source.?);
    try testing.expectEqualStrings("Fleet Commander", classify("[ 2026.09.06 16:13:00 ] (notify) Regrouping to Fleet Commander").?.source.?);
}

test "classify reads the ore and result of a compression" {
    const compressed = classify("[ 2026.09.06 16:13:00 ] (notify) Successfully compressed Veldspar into 10 Compressed Veldspar").?;
    try testing.expectEqualStrings("Veldspar", compressed.source.?);
    try testing.expectEqualStrings("10 Compressed Veldspar", compressed.target.?);
}

test "classify reads the module, dropping a leading Your" {
    try testing.expectEqualStrings("Miner II", classify("[ 2026.09.06 16:13:00 ] (notify) Your Miner II deactivates as it finds the resource it was harvesting a pale shadow of its former glory.").?.source.?);
    try testing.expectEqualStrings("Miner II", classify("[ 2026.09.06 16:13:00 ] (notify) Miner II deactivates as it finds the resource it was harvesting a pale shadow of its former glory.").?.source.?);
    try testing.expectEqualStrings("Miner II", classify("[ 2026.09.06 16:13:00 ] (notify) Your Miner II has completed operations. Ship's cargo hold is full.").?.source.?);
}

test "classify reads any module running out of charges" {
    const modules = [_][]const u8{ "Torpedo Launcher II", "Small Capacitor Booster II", "Capital F-RX Compact Capacitor Booster", "Expanded Probe Launcher I" };
    var buffer: [128]u8 = undefined;
    for (modules) |module| {
        const line = try std.mem.print(&buffer, "[ 2026.12.18 21:04:11 ] (notify) {s} has run out of charges", .{module});
        const empty = classify(line).?;
        try testing.expectEqual(notification.Kind.out_of_charges, empty.notification_type);
        try testing.expectEqualStrings(module, empty.source.?);
    }
}

test "classify reads which module lacks capacitor" {
    const booster = classify("[ 2026.11.04 18:33:57 ] (notify) Large Murky Compact Remote Shield Booster requires 355.5 units of charge. The capacitor has only 239.8 units.").?;
    try testing.expectEqual(notification.Kind.capacitor_empty, booster.notification_type);
    try testing.expectEqualStrings("Large Murky Compact Remote Shield Booster", booster.source.?);
    try testing.expectEqualStrings("50MN Microwarpdrive II", classify("[ 2026.12.02 16:44:06 ] (notify) 50MN Microwarpdrive II requires 128.0 units of charge. The capacitor has only 15.7 units.").?.source.?);

    const jump = classify("[ 2026.12.04 17:55:35 ] (info) Jumping requires 2000.0 units of charge. The capacitor has only 900.0 units.").?;
    try testing.expectEqual(notification.Kind.capacitor_empty, jump.notification_type);
    try testing.expect(jump.source == null);
}

test "classify tells an Ansiblex gate low on capacitor from your own ship" {
    try testing.expectEqual(notification.Kind.ansiblex_low_capacitor, classifiedType("[ 2026.11.04 19:16:15 ] (notify) This Ansiblex gate does not have enough capacitor charge remaining (150000.0 GJ) for you to jump.").?);
    try testing.expectEqual(notification.Kind.ansiblex_low_capacitor, classifiedType("[ 2026.11.04 19:16:15 ] (notify) Ce portail Ansiblex n'a plus assez de charge de capaciteur (150000,0\u{00A0}GJ) pour vous permettre de sauter. Vous pourrez réessayer une fois qu'il se sera suffisamment rechargé.").?);
}

test "classify reads the module and fuel a shortage names" {
    const core = classify("[ 2026.12.04 17:55:35 ] (notify) Capital Industrial Core II requires your ship to be loaded with Heavy Water in order to perform this function. Unfortunately, a thorough search of your vessel failed to locate enough of the necessary fuel in a single stack.").?;
    try testing.expectEqual(notification.Kind.fuel_missing, core.notification_type);
    try testing.expectEqualStrings("Capital Industrial Core II", core.source.?);
    try testing.expectEqualStrings("Heavy Water", core.target.?);

    const jump = classify("[ 2026.12.04 17:55:35 ] (info) This jump destination requires 1,500 units of Helium Isotopes, but you only have 20 in your cargo hold.").?;
    try testing.expectEqual(notification.Kind.fuel_missing, jump.notification_type);
    try testing.expectEqualStrings("Helium Isotopes", jump.target.?);
}

test "classify raises no alert for other info lines" {
    try testing.expect(classify("[ 2026.11.22 18:37:21 ] (info) Your wallet contains only 11,907,787.01 ISK, but you require 32,500,000.00 ISK to complete this operation.") == null);
}

test "classify reads another language's capacitor and fuel shortages" {
    const booster = classify("[ 2026.11.04 18:33:57 ] (notify) Large Shield Booster II benötigt 120,0 Ladeeinheiten. Der Energiespeicher hat aber nur 40,0 Einheiten.").?;
    try testing.expectEqual(notification.Kind.capacitor_empty, booster.notification_type);
    try testing.expectEqualStrings("Large Shield Booster II", booster.source.?);

    const core = classify("[ 2026.12.04 17:55:35 ] (notify) Для использования функции Capital Industrial Core II в ваш корабль необходимо загрузить Heavy Water. К сожалению, после тщательного поиска на вашем корабле не было обнаружено достаточно топлива в единой стопке.").?;
    try testing.expectEqual(notification.Kind.fuel_missing, core.notification_type);
    try testing.expectEqualStrings("Capital Industrial Core II", core.source.?);
    try testing.expectEqualStrings("Heavy Water", core.target.?);
}

test "classify reads the module and crystal when a crystal breaks" {
    const broke = classify("[ 2026.09.06 16:13:00 ] (notify) Modulated Strip Miner II deactivates due to the destruction of the Veldspar Mining Crystal II.").?;
    try testing.expectEqualStrings("Modulated Strip Miner II", broke.source.?);
    try testing.expectEqualStrings("Veldspar Mining Crystal II", broke.target.?);
}

test "classify ends the crystal's name before 'it was fitted with'" {
    const broke = classify("[ 2026.09.06 16:13:00 ] (notify) Modulated Strip Miner II deactivates due to the destruction of the Complex Asteroid Mining Crystal Type B II it was fitted with. ").?;
    try testing.expectEqualStrings("Complex Asteroid Mining Crystal Type B II", broke.target.?);
}

test "classify reads who scrambled or disrupted you" {
    try testing.expectEqualStrings("Some Rat", classify("[ 2026.09.06 16:13:00 ] (combat) Warp scramble attempt from Some Rat to you!").?.source.?);
    try testing.expectEqualStrings("Some Rat", classify("[ 2026.09.06 16:13:00 ] (combat) Warp disruption attempt from Some Rat to you!").?.source.?);
}

test "classify reads what decloaked you or holds you in a bubble" {
    try testing.expectEqualStrings("Purifier", classify("[ 2026.09.06 16:13:00 ] (notify) Your cloak deactivates due to proximity to a nearby Purifier.").?.source.?);
    try testing.expectEqualStrings("Guristas Pith Ship", classify("[ 2026.09.06 16:13:00 ] (notify) Your cloak deactivates due to proximity to Guristas Pith Ship.").?.source.?);
    try testing.expectEqualStrings("Warp Disrupt Probe", classify("[ 2026.09.06 16:13:00 ] (notify) You are within a warp disruption zone. Get 20000.0 meters from Warp Disrupt Probe to warp.").?.source.?);
}

test "classify leaves a field unset when the line has no name in it" {
    try testing.expect(classify("[ 2026.09.06 16:13:00 ] (notify) Following  in warp").?.source == null);
    try testing.expect(classify("[ 2026.09.06 16:13:00 ] (notify) Your fleet is disbanding").?.source == null);
}

test "classify reads the conduit destination" {
    const conduit = classify("[ 2026.09.06 16:13:01 ] (notify) The Conduit Field activated by Some Pilot jumps you to Ahbazon.").?;
    try testing.expectEqual(notification.Kind.conduit_jump, conduit.notification_type);
    try testing.expectEqualStrings("Ahbazon", conduit.target.?);
}

test "classify reads other client languages' alerts" {
    const cases = [_]struct { []const u8, notification.Kind }{
        .{ "[ 2026.09.06 16:13:00 ] (notify) Folge Fleet Commander in den Warp", .fleet_follow },
        .{ "[ 2026.09.06 16:13:00 ] (notify) Ihre Flotte wurde aufgelöst", .fleet_disband },
        .{ "[ 2026.09.06 16:13:00 ] (notify) 你的<localized hint=\"Miner II\">采矿器 II*</localized>完成了操作。舰船的货柜舱满了。", .cargo_full },
        .{ "[ 2026.09.06 16:13:00 ] (notify) Miner II отключается, теряя руду в пространстве, так как вы отдалились на 30725.48 м от цели, что превышает радиус действия в 19500.00 м.", .laser_out_of_range },
        .{ "[ 2026.09.06 16:13:00 ] (notify) 由于附近的Stargate的影响，你的隐形状态已解除。", .decloak },
        .{ "[ 2026.09.06 16:13:00 ] (notify) Маскировка выключается из-за импульса ловушки Mobile Observatory.", .observatory_decloak },
        .{ "[ 2026.09.06 16:13:00 ] (notify) Pilotage automatique en phase d'approche de la cible", .autopilot_approaching },
        .{ "[ 2026.09.06 16:13:00 ] (combat) Попытка варп-глушения: источник Some Rat, цель вы!", .warp_scrambled },
        .{ "[ 2026.09.06 16:13:00 ] (None) Some Pilot lädt Sie zu einem Gespräch ein.", .conversation_invite },
    };
    for (cases) |case| {
        var buffer: [512]u8 = undefined;
        const stripped = activity_lines.stripHtml(case[0], &buffer);
        try testing.expectEqual(case[1], classifiedType(stripped).?);
    }
}

test "classify reads who and what from another language's alert" {
    const invite = classify("[ 2026.07.13 01:53:44 ] (question) 示例角色B邀请你加入舰队，是否接受？注意：攻击己方舰队队员是未经统合部批准的行为，警方会对此作出回应，你的安全等级也会降低。").?;
    try testing.expectEqual(notification.Kind.fleet_invite, invite.notification_type);
    try testing.expectEqualStrings("示例角色B", invite.source.?);

    const jammed = classify("[ 2026.11.27 06:01:52 ] (combat) Sie wurden gestört von Kitsune [U4D] Some Pilot - Magnetometric ECM II").?;
    try testing.expectEqualStrings("Kitsune [U4D] Some Pilot", jammed.source.?);
    try testing.expectEqualStrings("Magnetometric ECM II", jammed.target.?);

    const started = classify("[ 2026.09.06 16:13:00 ] (notify) あなたの Rifter は 120秒 後に自爆します").?;
    try testing.expectEqual(notification.Kind.self_destruct, started.notification_type);
    try testing.expectEqual(notification.State.started, started.state.?);
}

test "classify reads another language's module out of charges" {
    const empty = classify("[ 2026.09.06 16:13:00 ] (notify) Heavy Missile Launcher II ist die Munition ausgegangen").?;
    try testing.expectEqual(notification.Kind.out_of_charges, empty.notification_type);
    try testing.expectEqualStrings("Heavy Missile Launcher II", empty.source.?);
}

test "classify leaves another language's damage and unknown lines alone" {
    try testing.expect(classify("[ 2026.07.13 02:06:45 ] (combat) 2 对 Some Pilot - Civilian Gatling Railgun - 命中") == null);
    try testing.expect(classify("[ 2026.07.13 02:06:45 ] (notify) 一条未知的消息") == null);
}
