//! Which gamelog lines raise a notification, and of what type.
const std = @import("std");
const notification = @import("notification.zig");
const lines = @import("../chatlog/lines.zig");

const Notification = notification.Notification;
const NotificationType = notification.NotificationType;

/// Classifies an HTML-stripped gamelog line, null if it needs no popup; field slices borrow from `event_text`.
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
    return .{ .notification_type = .Generic, .source = cleaned };
}

fn parseQuestionEvent(message: []const u8) ?Notification {
    const trimmed = std.mem.trim(u8, message, " \t\r\n");

    // "<a href...>NAME</a> wants you to join their fleet, do you accept?"
    if (std.mem.find(u8, trimmed, "wants you to join their fleet")) |_| {
        return .{ .notification_type = .FleetInvite, .source = textBefore(trimmed, " wants you to join their fleet") };
    }

    return null;
}

fn parseNotifyEvent(message: []const u8) ?Notification {
    const trimmed = std.mem.trim(u8, message, " \t\r\n");

    // "Following [leader] in warp"
    if (std.mem.startsWith(u8, trimmed, "Following ") and std.mem.find(u8, trimmed, " in warp") != null) {
        return .{ .notification_type = .FleetFollow, .source = textBetween(trimmed, "Following ", " in warp") };
    }

    // "Regrouping to [leader]"
    if (std.mem.find(u8, trimmed, "Regrouping to ") != null) {
        return .{ .notification_type = .FleetRegroup, .source = textAfter(trimmed, "Regrouping to ") };
    }

    if (std.mem.find(u8, trimmed, "Your fleet is disbanding") != null) {
        return .{ .notification_type = .FleetDisband };
    }

    if (std.mem.find(u8, trimmed, "Starting clone jumping") != null) {
        return .{ .notification_type = .JumpCloning };
    }

    // "Successfully compressed [ore] into [count] [compressed]"
    if (std.mem.find(u8, trimmed, "Successfully compressed") != null) {
        return .{
            .notification_type = .MiningCompression,
            .source = textBetween(trimmed, "compressed ", " into "),
            .target = textAfter(trimmed, " into "),
        };
    }

    // "[miner] deactivates as it finds the resource it was harvesting a pale shadow of its former glory."
    if (std.mem.find(u8, trimmed, "a pale shadow of its former glory") != null) {
        return .{ .notification_type = .AsteroidDepleted, .source = withoutYour(textBefore(trimmed, " deactivates as it finds")) };
    }

    // "Your [module] has completed operations. Ship's cargo hold is full."
    if (std.mem.find(u8, trimmed, "cargo hold is full") != null) {
        return .{ .notification_type = .CargoFull, .source = withoutYour(textBefore(trimmed, " has completed operations")) };
    }

    // Checked before the proximity decloak below, whose wording this also contains.
    if (std.mem.find(u8, trimmed, "cloak deactivates") != null and
        std.mem.find(u8, trimmed, "Mobile Observatory") != null)
    {
        return .{ .notification_type = .ObservatoryDecloak };
    }

    // "Your cloak deactivates due to proximity to a nearby [source]"
    if (std.mem.find(u8, trimmed, "cloak deactivates") != null) {
        return .{ .notification_type = .Decloak, .source = withoutPrefix(textAfter(trimmed, "proximity to "), "a nearby ") };
    }

    // "Your cloaking systems are unable to activate due to your ship being within..."
    if (std.mem.find(u8, trimmed, "cloaking systems are unable to activate") != null) {
        return .{ .notification_type = .CloakFailed };
    }

    // "[module] deactivates due to the destruction of the [crystal] it was fitted with."
    if (std.mem.find(u8, trimmed, "deactivates due to the destruction") != null) {
        return .{
            .notification_type = .CrystalBroke,
            .source = withoutYour(textBefore(trimmed, " deactivates due to the destruction")),
            .target = textBetween(trimmed, "destruction of the ", " it was fitted with") orelse textAfter(trimmed, "destruction of the "),
        };
    }

    // "Bomb Launcher II has run out of charges"
    if (std.mem.find(u8, trimmed, "Bomb Launcher") != null and std.mem.find(u8, trimmed, "has run out of charges") != null) {
        return .{ .notification_type = .BombLauncherEmpty, .source = textBefore(trimmed, " has run out of charges") };
    }

    // Checks for "Your" to avoid triggering on other players' self-destructs.
    if (std.mem.find(u8, trimmed, "Your") != null and std.mem.find(u8, trimmed, "will self-destruct in") != null) {
        return .{ .notification_type = .SelfDestruct, .state = .started };
    }
    if (std.mem.find(u8, trimmed, "You have aborted the self-destruct") != null) {
        return .{ .notification_type = .SelfDestruct, .state = .aborted };
    }

    if (std.mem.find(u8, trimmed, "You cannot do that while docking") != null) {
        return .{ .notification_type = .Docking };
    }

    if (std.mem.find(u8, trimmed, "Autopilot disabled - Waypoint reached") != null) {
        return .{ .notification_type = .AutopilotReached };
    }

    if (std.mem.find(u8, trimmed, "Autopilot approaching target") != null) {
        return .{ .notification_type = .AutopilotApproaching };
    }

    // "Please get within 2500 meters of the stargate to jump."
    if (std.mem.find(u8, trimmed, "get within") != null and std.mem.find(u8, trimmed, "stargate to jump") != null) {
        return .{ .notification_type = .JumpRange };
    }

    // "You are within a warp disruption zone. Get 20000.0 meters from Warp Disrupt Probe to warp."
    if (std.mem.find(u8, trimmed, "within a warp disruption zone") != null) {
        return .{ .notification_type = .WarpBubble, .source = textBetween(trimmed, "meters from ", " to warp") };
    }

    // "The stargate denies you permission to jump for the moment due to your recent acts of aggression."
    if (std.mem.find(u8, trimmed, "recent acts of aggression") != null) {
        return .{ .notification_type = .AggressionCantJump };
    }

    if (std.mem.find(u8, trimmed, "You cannot warp while you are cloaked") != null) {
        return .{ .notification_type = .CloakedCantWarp };
    }

    if (lines.conduitDestination(trimmed)) |system| return .{ .notification_type = .ConduitJump, .target = system };
    if (std.mem.find(u8, trimmed, "Conduit Field") != null and std.mem.find(u8, trimmed, "jumps you to") != null) {
        return .{ .notification_type = .ConduitJump };
    }

    return null;
}

/// Only scrambles, disruptions and jams pop up; damage lines feed the DPS tracker instead, and `message` must already be HTML-stripped.
fn parseCombatEvent(message: []const u8) ?Notification {
    const trimmed = std.mem.trim(u8, message, " \t\r\n");

    // Must end in "to you!" - a scramble landing on someone else instead reads "...to [target name]!".
    if (std.mem.find(u8, trimmed, "Warp scramble attempt") != null and
        std.mem.endsWith(u8, trimmed, "to you!"))
    {
        return .{ .notification_type = .WarpScrambled, .source = textBetween(trimmed, "attempt from ", " to you!") };
    }

    // Same "to you!" requirement as the scramble check above.
    if (std.mem.find(u8, trimmed, "Warp disruption attempt") != null and
        std.mem.endsWith(u8, trimmed, "to you!"))
    {
        return .{ .notification_type = .WarpDisrupted, .source = textBetween(trimmed, "attempt from ", " to you!") };
    }

    // "You're jammed by [ship] <[corp]>[alliance] [pilot] - [module]"
    if (std.mem.startsWith(u8, trimmed, "You're jammed by ")) {
        return .{
            .notification_type = .EcmJammed,
            .source = textBetween(trimmed, "jammed by ", " - ") orelse textAfter(trimmed, "jammed by "),
            .target = textAfter(trimmed, " - "),
        };
    }

    return null;
}

fn parseNoneEvent(message: []const u8) ?Notification {
    const trimmed = std.mem.trim(u8, message, " \t\r\n");

    // The chatlog interpreter reads jumps as system changes.
    if (std.mem.startsWith(u8, trimmed, "Jumping from")) {
        return null;
    }

    // "<a href...>NAME</a> is inviting you to a conversation"
    if (std.mem.find(u8, trimmed, "is inviting you to a conversation") != null) {
        return .{ .notification_type = .ConversationInvite, .source = textBefore(trimmed, " is inviting you to a conversation") };
    }

    return genericEvent(trimmed);
}

const testing = std.testing;

fn classifiedType(line: []const u8) ?NotificationType {
    const classified = classify(line) orelse return null;
    return classified.notification_type;
}

test "classify maps each notify wording to its type" {
    const cases = [_]struct { []const u8, NotificationType }{
        .{ "[ 2026.09.06 16:13:00 ] (notify) Following Some Pilot in warp", .FleetFollow },
        .{ "[ 2026.09.06 16:13:00 ] (notify) Regrouping to Some Pilot", .FleetRegroup },
        .{ "[ 2026.09.06 16:13:00 ] (notify) Your fleet is disbanding", .FleetDisband },
        .{ "[ 2026.09.06 16:13:00 ] (notify) Starting clone jumping", .JumpCloning },
        .{ "[ 2026.09.06 16:13:00 ] (notify) Successfully compressed Veldspar into 10 Compressed Veldspar", .MiningCompression },
        .{ "[ 2026.09.06 16:13:00 ] (notify) Miner II deactivates as it finds the resource it was harvesting a pale shadow of its former glory.", .AsteroidDepleted },
        .{ "[ 2026.09.06 16:13:00 ] (notify) Your Miner II has completed operations. Ship's cargo hold is full.", .CargoFull },
        .{ "[ 2026.09.06 16:13:00 ] (notify) Your cloak deactivates due to proximity to a nearby Stargate (Caldari System).", .Decloak },
        .{ "[ 2026.09.06 16:13:00 ] (notify) Your cloaking systems are unable to activate due to your ship being within 2000 meters", .CloakFailed },
        .{ "[ 2026.09.06 16:13:00 ] (notify) Modulated Strip Miner II deactivates due to the destruction of the Veldspar Mining Crystal", .CrystalBroke },
        .{ "[ 2026.09.06 16:13:00 ] (notify) Bomb Launcher II has run out of charges", .BombLauncherEmpty },
        .{ "[ 2026.09.06 16:13:00 ] (notify) You cannot do that while docking", .Docking },
        .{ "[ 2026.09.06 16:13:00 ] (notify) Autopilot disabled - Waypoint reached", .AutopilotReached },
        .{ "[ 2026.09.06 16:13:00 ] (notify) Autopilot approaching target", .AutopilotApproaching },
        .{ "[ 2026.09.06 16:13:00 ] (notify) Please get within 2500 meters of the stargate to jump.", .JumpRange },
        .{ "[ 2026.09.06 16:13:00 ] (notify) You are within a warp disruption zone. Get 20000.0 meters from Warp Disrupt Probe to warp.", .WarpBubble },
        .{ "[ 2026.09.06 16:13:00 ] (notify) The stargate denies you permission to jump for the moment due to your recent acts of aggression.", .AggressionCantJump },
        .{ "[ 2026.09.06 16:13:00 ] (notify) You cannot warp while you are cloaked.", .CloakedCantWarp },
    };
    for (cases) |case| {
        try testing.expectEqual(case[1], classifiedType(case[0]).?);
    }
    try testing.expect(classify("[ 2026.09.06 16:13:00 ] (notify) Something the app doesn't know about") == null);
}

test "classify tells an observatory decloak from a proximity decloak" {
    try testing.expectEqual(NotificationType.ObservatoryDecloak, classifiedType("[ 2026.09.06 16:13:00 ] (notify) Your cloak deactivates due to a pulse from a Mobile Observatory.").?);
}

test "classify only raises a scramble or disruption aimed at you" {
    try testing.expectEqual(NotificationType.WarpScrambled, classifiedType("[ 2026.09.06 16:13:00 ] (combat) Warp scramble attempt from Some Rat to you!").?);
    try testing.expectEqual(NotificationType.WarpDisrupted, classifiedType("[ 2026.09.06 16:13:00 ] (combat) Warp disruption attempt from Some Rat to you!").?);
    try testing.expect(classify("[ 2026.09.06 16:13:00 ] (combat) Warp scramble attempt from you to Some Rat!") == null);
    try testing.expect(classify("[ 2026.09.06 16:13:00 ] (combat) 484 from Some Rat - Heavy Missile - Hits") == null);
}

test "classify reads who jammed you and with what, but not your own jams" {
    const jammed = classify("[ 2026.11.27 06:01:52 ] (combat) You're jammed by Kitsune <CONDI>[U4D] Ti'Lin Moi Hiru  - Magnetometric ECM II").?;
    try testing.expectEqual(NotificationType.EcmJammed, jammed.notification_type);
    try testing.expectEqualStrings("Kitsune <CONDI>[U4D] Ti'Lin Moi Hiru", jammed.source.?);
    try testing.expectEqualStrings("Magnetometric ECM II", jammed.target.?);
    try testing.expect(classify("[ 2026.11.27 06:01:52 ] (combat) You jammed Some Rat - Magnetometric ECM II") == null);
}

test "classify reads self-destruct start and abort, but not another player's" {
    const started = classify("[ 2026.09.06 16:13:00 ] (notify) Your ship will self-destruct in 120 seconds.").?;
    try testing.expectEqual(NotificationType.SelfDestruct, started.notification_type);
    try testing.expectEqual(notification.State.started, started.state.?);

    const aborted = classify("[ 2026.09.06 16:13:00 ] (notify) You have aborted the self-destruct sequence.").?;
    try testing.expectEqual(notification.State.aborted, aborted.state.?);

    try testing.expect(classify("[ 2026.09.06 16:13:00 ] (notify) Some Pilot's ship will self-destruct in 120 seconds.") == null);
}

test "classify reads fleet and conversation invites" {
    try testing.expectEqual(NotificationType.FleetInvite, classifiedType("[ 2026.09.06 16:13:00 ] (question) Some Pilot wants you to join their fleet, do you accept?").?);
    try testing.expect(classify("[ 2026.09.06 16:13:00 ] (question) Are you sure you want to quit?") == null);
    try testing.expectEqual(NotificationType.ConversationInvite, classifiedType("[ 2026.09.06 16:13:00 ] (None) Some Pilot is inviting you to a conversation").?);
}

test "classify skips hints and jumps, and keeps untagged lines as generic" {
    try testing.expect(classify("[ 2026.09.06 23:07:39 ] (hint) Attempting to join a channel") == null);
    try testing.expect(classify("[ 2026.09.05 01:16:08 ] (None) Jumping from C-J6MT to 8-WYQZ") == null);

    const generic = classify("[ 2026.09.05 01:16:08 ] Session changed...").?;
    try testing.expectEqual(NotificationType.Generic, generic.notification_type);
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
    try testing.expectEqualStrings("Bomb Launcher II", classify("[ 2026.09.06 16:13:00 ] (notify) Bomb Launcher II has run out of charges").?.source.?);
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
    try testing.expectEqual(NotificationType.ConduitJump, conduit.notification_type);
    try testing.expectEqualStrings("Ahbazon", conduit.target.?);
}
