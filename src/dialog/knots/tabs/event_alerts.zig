//! The configuration window's Game Events tab: a list of game events beside the selected one's settings, including what triggers it; main thread only.
const std = @import("std");
const ui = @import("ui");
const config = @import("../../../config.zig");
const notification = @import("../../../notifications/notification.zig");
const template = @import("../../../notifications/template.zig");
const look = @import("../../../thumbnail/look.zig");
const list_look = @import("../../../panels/list_look.zig");
const theme = @import("../../../panels/theme.zig");
const palette = @import("../../../palette.zig");
const session = @import("../session.zig");
const bind = @import("../bind.zig");
const pickers = @import("../pickers.zig");
const style = @import("../style.zig");
const widgets = @import("../widgets.zig");
const glyphs = @import("../glyphs.zig");
const roster_mod = @import("../roster.zig");
const chatlog = @import("chatlog.zig");
const lang = @import("../../../lang/lang.zig");
const window_mod = @import("../window.zig");
const log = @import("../../../log.zig");

const Rect = ui.component.Rect;
const Text = ui.component.Text;
const Button = ui.component.Button;
const Canvas = ui.component.Canvas;
const Tooltip = ui.component.Tooltip;
const TypeRef = session.Ref(config.Alert);
const Window = window_mod.Window;
const slog = log.Scoped("dialog_knots");

/// Holds notification.defaultText, which the box and its preview both show.
const DEFAULT_TEXT_SIZE = 128;
/// A chip's left and right borders together.
const CHIP_BORDERS = 2;
const EXCLUDE_WEAPONS_LABEL = "Exclude Weapons";

/// Every type by category, then as declared, except the chat ones, which the Chat Events tab's rules set.
const TYPES_IN_ORDER = blk: {
    var ordered: [std.enums.values(notification.Kind).len]notification.Kind = undefined;
    var listed_count: usize = 0;
    for (std.enums.values(notification.Category)) |category| {
        if (category == .chat) continue;
        for (std.enums.values(notification.Kind)) |notification_type| {
            if (notification.categoryOf(notification_type) != category) continue;
            ordered[listed_count] = notification_type;
            listed_count += 1;
        }
    }
    const listed = ordered[0..listed_count].*;
    break :blk listed;
};

const TextField = enum { custom_text, custom_text_alt };

/// Kept from one opening of the window to the next.
pub const Kept = struct {
    selected: notification.Kind = TYPES_IN_ORDER[0],
    /// Where a placeholder chip inserts, per type; the first box until another is focused.
    last_text_field: std.EnumArray(notification.Kind, TextField) = .initFill(.custom_text),
};

/// A notification type's own settings; its `index`, for keys and the sound picker, is the type's tag.
pub fn typeRef(window: *Window, notification_type: notification.Kind) TypeRef {
    const configs = &window.session.profile().target.notifications.type_configs;
    return .{ .session = window.session, .document = .profile, .target = configs.map.getPtr(notification_type), .layout = .none, .index = @backingInt(notification_type) };
}

pub fn show(window: *Window, context: *ui.Frame) !void {
    const is_enabled = window.session.profile().target.notifications.enabled;
    if (!is_enabled) {
        try window.widgets.noticeWithButton(context, .src(@src()), "Game Events requires alerts switched on in the Alert Options tab.", "Go to Alert Options", .{ .page = .notifications });
    } else if (!window.session.global().target.chatlog.enabled) {
        try window.widgets.noticeWithButton(context, .src(@src()), "Without Log Monitoring, only alerts for your own actions, like Profile Switch, are shown.", "Go to Log Monitoring", chatlog.PLACE);
    }
    const section = try window.widgets.openSection(context, "Game Events", "How each game event alerts you. Pick an event on the left to edit it.", &style.card_columns);
    const options = try window.widgets.openFillGroup(context, .src(@src()), is_enabled);
    const columns = Rect{ .key = .src(@src()), .style = &style.card_columns };
    _ = try columns.open(context);
    try typeRoster(window, context);
    // Drawn only while one of its two events is selected, so the search would miss it.
    window.search.captureText(lang.text(EXCLUDE_WEAPONS_LABEL));
    try typeDetail(window, context, window.kept.event_alerts.selected);
    try columns.close(context);
    try options.close(context);
    try section.close(context);
}

/// Call it for one type per frame: its keys are the same for every type, so a second call would clash.
pub fn alertSettings(window: *Window, context: *ui.Frame, ref: TypeRef, notification_type: notification.Kind, sound_target: pickers.Target) !void {
    try customText(window, context, ref, notification_type);

    const behavior = try window.widgets.openSubsection(context, .str("knots.events.behavior"), "Behavior", "When the alert holds back, and whether it's read aloud.");
    try window.bind.toggle(context, ref, "suppress_when_focused", "Suppress While Focused");
    try window.widgets.hintText(context, .src(@src()), "No alert while you're on that character; Alert History still lists it.");
    try window.bind.toggle(context, ref, "suppress_when_clicked", "Suppress After Click");
    try window.widgets.hintText(context, .src(@src()), "No alert for Alert Options' Suppress After Click For time after you click that character.");
    try window.bind.toggle(context, ref, "show_hidden_thumbnail", "Show Thumbnail Even If Hidden");
    try window.widgets.hintText(context, .src(@src()), "Only for as long as the alert lasts.");
    try window.bind.toggle(context, ref, "tts_enabled", "Speak Aloud (TTS)");
    try window.widgets.hintText(context, .src(@src()), "Reads the alert out loud. Voice settings are on the Alert Options tab.");
    try behavior.close(context);

    const border = try window.widgets.openSubsection(context, .str("knots.events.border"), "Border", "How the alert marks its thumbnail.");
    try window.bind.toggle(context, ref, "show_border", "Show Border");
    try window.widgets.hintText(context, .src(@src()), "Marks the thumbnail with a colored border during the alert.");
    // A hidden border has no colour to set and nothing to flash.
    const border_options = try window.widgets.openGroup(context, .src(@src()), ref.get("show_border"));
    try window.bind.toggle(context, ref, "flash_border", "Flash Border");
    try window.widgets.hintText(context, .src(@src()), "Makes the border blink.");
    const defaults: config.Thumbnail = .{};
    try window.bind.optionalColor(context, ref, "border_color", "Border Color", defaults.inactive_border_color);
    try window.widgets.hintText(context, .src(@src()), "Reset uses the default color.");
    try border_options.close(context);
    try border.close(context);
    try sound(window, context, ref, sound_target);
}

/// Fires an alert on every client with the settings the window has for it, saved or not.
pub fn testAlert(window: *Window, notification_type: notification.Kind, alert: config.Alert) void {
    const notifier = window.session.notifier() orelse {
        slog.warn("Failed to test alert: the app isn't running", .{});
        return;
    };
    notifier.showTest(notification_type, alert) catch |err| {
        slog.err("Failed to test alert: {}", .{err});
        window.status.show(.failure, "Failed to test alert: {err}", .{ .err = err });
    };
}

/// The short name keeps the roster narrow; the details' heading uses the full one.
fn typeShortLabel(notification_type: notification.Kind) []const u8 {
    return lang.text(englishShortLabel(notification_type));
}

/// Returns whether it was clicked.
fn typeRow(window: *Window, context: *ui.Frame, notification_type: notification.Kind, is_selected: bool) !bool {
    const index = @backingInt(notification_type);
    const row = Button{ .key = ui.Key.str("knots.events.row").indexed(index), .style = roster_mod.rowStyle(is_selected) };
    const response = try widgets.openRosterRow(context, row);
    const shown = typeShortLabel(notification_type);
    window.search.captureText(shown);
    window.search.captureText(lang.text(englishLabel(notification_type)));
    try context.ui().setAccessibilityName(response.id, shown);
    const ref = typeRef(window, notification_type);
    const is_enabled: bool = ref.get("enabled");
    try context.e(Rect{ .key = ui.Key.str("knots.events.dot").indexed(index), .style = if (is_enabled) &style.event_dot_on else &style.event_dot_off });
    try context.e(Text{
        .selectable = false,
        .key = ui.Key.str("knots.events.name").indexed(index),
        .content = shown,
        .style = roster_mod.nameStyle(.{ .is_selected = is_selected, .is_off = !is_enabled }),
    });
    if (ref.get("tts_enabled")) try marker(context, ui.Key.str("knots.events.marker.tts").indexed(index), .speech, "Speaks aloud");
    if (ref.get("sound_enabled")) try marker(context, ui.Key.str("knots.events.marker.sound").indexed(index), .speaker, "Plays a custom sound");
    try row.close(context);
    return response.clicked;
}

fn typeDetail(window: *Window, context: *ui.Frame, notification_type: notification.Kind) !void {
    const ref = typeRef(window, notification_type);
    const stack = try window.widgets.openScrollPane(context, .str("knots.events.detail"), style.subsection_scroll);
    const event = try window.widgets.openSubsection(context, .str("knots.events.event"), englishLabel(notification_type), "");
    var is_enabled: bool = ref.get("enabled");
    const enabled = try window.widgets.switchRowWithButton(context, ui.Key.str("knots.events.enabled").indexed(ref.index), "Enabled", "\u{25B6} Test", is_enabled, &is_enabled);
    if (enabled.is_flipped) ref.set("enabled", is_enabled);
    if (enabled.is_action_clicked) testAlert(window, notification_type, ref.target.*);
    try window.widgets.hintText(context, .src(@src()), "When off, this event never alerts.");
    try event.close(context);

    const rest = try window.widgets.openSubsectionGroup(context, .src(@src()), is_enabled);
    const timing = try window.widgets.openSubsection(context, .str("knots.events.timing"), "Timing", "How long the alert shows, and how soon it can show again.");
    try window.bind.number(context, ref, "duration_ms", "Duration", .{ .shows_seconds = true, .unit = "s" });
    try window.widgets.hintText(context, .src(@src()), "How long the alert shows; 0 keeps it until dismissed.");
    try window.bind.number(context, ref, "throttle_ms", "Cooldown", .{ .shows_seconds = true, .unit = "s" });
    try window.widgets.hintText(context, .src(@src()), "Repeats within this time don't alert; Alert History still lists them.");
    try timing.close(context);
    try trigger(window, context, notification_type);

    try alertSettings(window, context, ref, notification_type, .{ .sound_file = notification_type });
    try rest.close(context);
    try stack.close(context);
}

/// What makes the few events with settings of their own fire, under their Timing.
fn trigger(window: *Window, context: *ui.Frame, notification_type: notification.Kind) !void {
    if (notification_type == .travel_left_behind) {
        try travelTrigger(window, context);
    } else if (notification_type == .mining_idle) {
        try miningIdleTrigger(window, context);
    } else if (notification_type == .mining_stopped) {
        try miningStoppedTrigger(window, context);
    } else if (notification_type == .stopped_shooting) {
        try stoppedShootingTrigger(window, context);
    } else if (notification_type == .taking_damage or notification_type == .attacked_by_player) {
        try damageTrigger(window, context);
    }
}

fn travelTrigger(window: *Window, context: *ui.Frame) !void {
    const ref = window.session.profile().child("travel");
    const group = try window.widgets.openSubsection(context, .str("knots.events.travel"), "Travel Mode", "");
    try window.bind.toggle(context, ref, "enabled", "Enable Travel Mode");
    try window.widgets.hintText(context, .src(@src()), "Watches for characters left behind on a jump. Also on a hotkey and in the tray menu.");
    const options = try window.widgets.openGroup(context, .src(@src()), ref.get("enabled"));
    try window.bind.number(context, ref, "window_seconds", "Catch-Up Window", .{ .unit = "s" });
    try window.widgets.hintText(context, .src(@src()), "How long a character can fall behind before the alert.");
    try window.bind.segmented(context, ref, "threshold_mode", "Group Size Threshold", &.{ "Percentage", "Count" });
    try window.widgets.hintText(context, .src(@src()), "How big the group must be before anyone counts as left behind.");
    switch (ref.get("threshold_mode")) {
        .percent => {
            try window.bind.number(context, ref, "threshold_percent", "Minimum Percentage", .{ .unit = "%" });
            try window.widgets.hintText(context, .src(@src()), "How much of the group must jump together.");
        },
        .count => {
            try window.bind.number(context, ref, "threshold_count", "Minimum Count", .{ .unit = "characters", .singular_unit = "character" });
            try window.widgets.hintText(context, .src(@src()), "How many characters must jump together.");
        },
    }
    try options.close(context);
    try group.close(context);
}

fn miningIdleTrigger(window: *Window, context: *ui.Frame) !void {
    const ref = window.session.profile().child("mining");
    const group = try window.widgets.openSubsection(context, .str("knots.events.mining_idle"), "Detection", "");
    try window.bind.number(context, ref, "idle_alert_window_seconds", "Idle Time", .{ .unit = "s" });
    try window.widgets.hintText(context, .src(@src()), "How long a laser can sit idle before the alert.");
    try group.close(context);
}

fn miningStoppedTrigger(window: *Window, context: *ui.Frame) !void {
    const ref = window.session.profile().child("mining");
    const group = try window.widgets.openSubsection(context, .str("knots.events.mining_stopped"), "Detection", "");
    try window.bind.number(context, ref, "stopped_alert_window_seconds", "Silence Window", .{ .unit = "s" });
    try window.widgets.hintText(context, .src(@src()), "How long without mining before the alert.");
    try group.close(context);
}

fn stoppedShootingTrigger(window: *Window, context: *ui.Frame) !void {
    const ref = window.session.profile().child("combat");
    const group = try window.widgets.openSubsection(context, .str("knots.events.stopped_shooting"), "Detection", "");
    try window.bind.number(context, ref, "stopped_alert_window_seconds", "Silence Window", .{ .unit = "s" });
    try window.widgets.hintText(context, .src(@src()), "How long without a shot before the alert, once shooting has lasted 15 seconds. Misses and drones count as shots.");
    try group.close(context);
}

/// The one setting both damage alerts share.
fn damageTrigger(window: *Window, context: *ui.Frame) !void {
    const ref = window.session.profile().child("combat");
    const group = try window.widgets.openSubsection(context, .str("knots.events.damage"), "Detection", "");
    try window.bind.text(context, ref, "damage_alert_excluded_weapons", EXCLUDE_WEAPONS_LABEL, "e.g. Smartbomb, Warp Scrambler");
    try window.widgets.hintText(context, .src(@src()), "Weapon names to ignore, separated by commas. Stops only the Taking Damage and Attacked by Player alerts; the damage still counts.");
    try group.close(context);
}

/// In English, capitalised like the sidebar's headings; boxedText translates it.
fn categoryHeading(category: notification.Category) []const u8 {
    return switch (category) {
        .fleet => "FLEET",
        .mining => "MINING",
        .combat => "COMBAT",
        .navigation => "NAVIGATION",
        .chat => "CHAT",
        .general => "GENERAL",
    };
}

fn englishLabel(notification_type: notification.Kind) []const u8 {
    return switch (notification_type) {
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

fn englishShortLabel(notification_type: notification.Kind) []const u8 {
    return switch (notification_type) {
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

fn englishStateLabel(state: notification.State) []const u8 {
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

/// Grouped under category headings; each row's dot is filled while its event is enabled.
fn typeRoster(window: *Window, context: *ui.Frame) !void {
    const card = Rect{ .key = .src(@src()), .style = &style.roster_card };
    _ = try card.open(context);
    const roster = Rect{ .key = .src(@src()), .style = try rosterStyle(context) };
    _ = try roster.open(context);
    const rows = try window.widgets.openScrollPane(context, .str("knots.events.rows"), style.roster_scroll);
    var last_category: ?notification.Category = null;
    for (TYPES_IN_ORDER) |notification_type| {
        const category = notification.categoryOf(notification_type);
        if (last_category != category) {
            last_category = category;
            try widgets.boxedText(context, ui.Key.str("knots.events.category").indexed(@backingInt(category)), categoryHeading(category), &style.roster_category, &style.tab_category_text);
        }
        const is_selected = notification_type == window.kept.event_alerts.selected;
        if (try typeRow(window, context, notification_type, is_selected) and !is_selected) {
            window.kept.event_alerts.selected = notification_type;
            context.requestRedraw();
        }
    }
    try rows.close(context);
    try roster.close(context);
    try card.close(context);
}

/// Widened so names' longest words don't break beside a dot and marker.
fn rosterStyle(context: *ui.Frame) !*const ui.Style {
    var widest: f32 = 0;
    for (TYPES_IN_ORDER) |notification_type| {
        var words = std.mem.tokenizeScalar(u8, typeShortLabel(notification_type), ' ');
        while (words.next()) |word| widest = @max(widest, try widgets.textWidth(context, word, &style.roster_name_selected));
    }
    const frame_padding = comptime style.roster.padding.?;
    const row_padding = comptime style.roster_row.padding.?;
    const row_gap = comptime style.roster_row.gap.?;
    const around = frame_padding.left() + frame_padding.right() + style.ROW_SCROLLBAR_GUTTER + row_padding.left() + row_padding.right() + style.EVENT_DOT_SIZE + 2 * row_gap + style.ROSTER_MARKER_SIZE;
    const width = std.math.clamp(@ceil(widest + around), style.ROSTER_WIDTH, style.ROSTER_MAX_WIDTH);
    return widgets.withWidth(context, &style.roster, width);
}

fn marker(context: *ui.Frame, key: ui.Key, glyph: glyphs.Glyph, tip: []const u8) !void {
    const tooltip = Tooltip{ .key = key, .content = lang.text(tip) };
    _ = try tooltip.open(context);
    const glyph_key = widgets.partKey(key, .glyph);
    try context.e(Canvas{
        .key = glyph_key,
        .commands = try glyphs.commands(context.arena(), glyph, style.ROSTER_MARKER_SIZE, style.MUTED.value),
        .style = &style.roster_marker,
    });
    try tooltip.close(context);
}

fn customText(window: *Window, context: *ui.Frame, ref: TypeRef, notification_type: notification.Kind) !void {
    const primary_sample = notification.sample(notification_type);
    var alt_sample: ?notification.Notification = null;
    if (notification.altState(notification_type)) |state| {
        alt_sample = primary_sample;
        alt_sample.?.state = state;
    }
    const group = try window.widgets.openSubsection(context, .str("knots.events.text"), "Custom Text", "What the alert says on thumbnails and in the Client List.");
    try textBox(window, context, ref, notification_type, .custom_text, primary_sample, alt_sample != null);
    if (alt_sample) |sample| try textBox(window, context, ref, notification_type, .custom_text_alt, sample, true);

    try placeholderChips(window, context, ref, notification_type);

    try preview(context, notification_type, .custom_text, ref.get("custom_text"), primary_sample);
    if (alt_sample) |sample| try preview(context, notification_type, .custom_text_alt, ref.get("custom_text_alt"), sample);
    // After the text, since speech and Alert History still use it while it's hidden.
    try window.bind.toggle(context, ref, "show_text", "Show Text");
    try window.widgets.hintText(context, .src(@src()), "Off hides the text on thumbnails and the client list. Borders, sound, speech and Alert History still work.");
    const shown_text = try window.widgets.openGroup(context, .src(@src()), ref.get("show_text"));
    try window.bind.optionalColor(context, ref, "text_color", "Text Color", window.session.profile().target.notifications.color);
    try window.widgets.hintText(context, .src(@src()), "Reset uses the Alert text's color on the Appearance tab.");
    if (window.session.showsClientList()) {
        const profile = window.session.profile().target;
        try window.bind.optionalColor(context, ref, "chip_color", "Chip Color", list_look.pillFill(theme.chosen(profile.panel_theme), palette.ERROR, profile.list_view.notification_chip_color));
        try window.widgets.hintText(context, .src(@src()), "Behind the text in the Client List. Reset uses the Client List's chip color.");
    }
    if (notification_type == .chat_intel) {
        try window.bind.toggle(context, ref, "color_system_name", "Color System Name");
        try window.widgets.hintText(context, .src(@src()), "Uses the same color as the system's name on thumbnails, when the text starts with the system.");
    }
    try shown_text.close(context);
    try group.close(context);
}

/// A row per run of chips that fits, since knots only wraps text.
fn placeholderChips(window: *Window, context: *ui.Frame, ref: TypeRef, notification_type: notification.Kind) !void {
    const arena = context.arena();
    const placeholders = notification.placeholders(notification_type);
    const tokens = try arena.alloc([]const u8, placeholders.len);
    for (placeholders, tokens) |placeholder, *token| token.* = try arena.print("{{{s}}}", .{placeholder.name});

    var first: usize = 0;
    while (first < tokens.len) {
        const end = try chipRowEnd(context, tokens, first);
        const row = Rect{ .key = ui.Key.str("knots.events.chip.row").indexed(first), .style = &style.chip_row };
        _ = try row.open(context);
        const box = Rect{ .key = ui.Key.str("knots.events.chip.box").indexed(first), .style = &style.chip_box };
        _ = try box.open(context);
        for (tokens[first..end], first..) |token, index| {
            if (try tagChip(context, ui.Key.str("knots.events.chip").indexed(index), token)) insertToken(window, context, ref, notification_type, token);
        }
        try box.close(context);
        try row.close(context);
        first = end;
    }
}

/// The index just past the last of `tokens`, from `first`, that fits on one row; always at least one past `first`.
fn chipRowEnd(context: *ui.Frame, tokens: []const []const u8, first: usize) !usize {
    const padding = comptime style.placeholder_chip.padding.?;
    const gap = comptime style.chip_box.gap.?;
    var used: f32 = 0;
    var end = first;
    while (end < tokens.len) : (end += 1) {
        const width = try widgets.textWidth(context, tokens[end], &style.placeholder_chip) + padding.left() + padding.right() + CHIP_BORDERS;
        const needed = if (end == first) width else used + gap + width;
        if (end > first and needed > style.CHIP_BOX_WIDTH) break;
        used = needed;
    }
    return end;
}

fn tagChip(context: *ui.Frame, key: ui.Key, token: []const u8) !bool {
    const tip = Tooltip{ .key = key, .content = lang.text("Inserts this into the text at the cursor.") };
    _ = try tip.open(context);
    const is_clicked = (try context.interact(Button{ .key = widgets.partKey(key, .wrapped), .label = token, .style = &style.placeholder_chip })).clicked;
    try tip.close(context);
    return is_clicked;
}

fn textBox(window: *Window, context: *ui.Frame, ref: TypeRef, notification_type: notification.Kind, comptime field: TextField, sample: notification.Notification, has_states: bool) !void {
    const name = @tagName(field);
    const state = sample.state orelse .on;
    const label = if (has_states) englishStateLabel(state) else "Text";
    const row = try window.widgets.openBinding(context, ui.Key.str("knots.events.text:" ++ name).indexed(ref.index), label);
    var buffer: [DEFAULT_TEXT_SIZE]u8 = undefined;
    // The box keeps its placeholder until the frame is drawn, so it can't point at this stack buffer.
    try window.bind.styledTextBox(context, ref, name, try context.arena().dupe(u8, notification.defaultText(sample, &buffer)), &style.custom_text_input);
    if (context.ui().focused(bind.boxKey(ref, name).hash())) window.kept.event_alerts.last_text_field.set(notification_type, field);
    const clear_name = lang.text("Clear Text");
    if (try widgets.crossButton(context, ui.Key.str("knots.events.text.clear:" ++ name).indexed(ref.index), if (has_states) try window.widgets.rowAction(context, clear_name) else clear_name)) {
        ref.set(name, null);
    }
    try row.close(context);
    try window.widgets.hintText(context, ui.Key.str("knots.events.text.hint:" ++ name).indexed(ref.index), "Leave empty for the gray default. Type \\n for a new line.");
}

/// Inserts at the caret of the box last focused.
fn insertToken(window: *Window, context: *ui.Frame, ref: TypeRef, notification_type: notification.Kind, token: []const u8) void {
    switch (window.kept.event_alerts.last_text_field.get(notification_type)) {
        inline .custom_text, .custom_text_alt => |field| {
            const name = @tagName(field);
            const current = ref.get(name) orelse "";
            const caret_state = context.ui().state.get(.text_input, bind.boxKey(ref, name).hash());
            const caret = @min(if (caret_state) |state| state.selection.caret else current.len, current.len);
            const inserted = std.mem.concat(context.arena(), u8, &.{ current[0..caret], token, current[caret..] }) catch |err| {
                slog.err("Failed to insert '{s}' into the custom text: {}", .{ token, err });
                return;
            };
            ref.set(name, inserted);
            if (caret_state) |state| state.selection = .at(@intCast(caret + token.len));
        },
    }
}

/// The text with sample values, or the default text while the box is empty, cut to the lines a thumbnail shows.
fn preview(context: *ui.Frame, notification_type: notification.Kind, comptime field: TextField, custom: ?[]const u8, sample: notification.Notification) !void {
    var default_buffer: [DEFAULT_TEXT_SIZE]u8 = undefined;
    var render_buffer: [notification.TEXT_MAX]u8 = undefined;
    const typed = std.mem.trim(u8, custom orelse "", " ");
    const shown = if (typed.len == 0) notification.defaultText(sample, &default_buffer) else template.render(typed, notification.placeholders(notification_type), notification.templateValues(sample, notification.SAMPLE_CHARACTER), &render_buffer) orelse typed;
    var lines = std.mem.splitScalar(u8, shown, '\n');
    var kept: std.ArrayList(u8) = .empty;
    var line_count: usize = 0;
    while (lines.next()) |line| : (line_count += 1) {
        if (line_count == look.MAX_LINES_PER_NOTIFICATION) break;
        if (line_count > 0) try kept.append(context.arena(), '\n');
        try kept.appendSlice(context.arena(), line);
    }
    // Under the text box, like the placeholder chips.
    const key = ui.Key.str("knots.events.preview:" ++ @tagName(field)).indexed(@backingInt(notification_type));
    const row = Rect{ .key = key, .style = &style.chip_row };
    _ = try row.open(context);
    try widgets.boxedText(context, key.indexed(1), try lang.format(context.arena(), "Preview: {text}", .{ .text = kept.items }), &style.chip_box, &style.hint);
    try row.close(context);
}

fn sound(window: *Window, context: *ui.Frame, ref: TypeRef, sound_target: pickers.Target) !void {
    const group = try window.widgets.openSubsection(context, .str("knots.events.sound"), "Sound", "A sound of your own, played with the alert.");
    try window.bind.toggle(context, ref, "sound_enabled", "Play Custom Sound");
    try window.widgets.hintText(context, .src(@src()), "Plays a sound file of your choice with the alert.");
    const options = try window.widgets.openGroup(context, .src(@src()), ref.get("sound_enabled"));
    const row = try window.widgets.openBinding(context, .src(@src()), "Sound File");
    const path = ref.get("sound_path") orelse "";
    // The file's name only; the full path is what's saved.
    try widgets.boxedText(context, .src(@src()), if (path.len == 0) "None" else std.Io.Dir.path.basename(path), &style.path_box, if (path.len == 0) &style.path_text_empty else &style.path_text);
    if (path.len > 0 and try widgets.crossButton(context, .src(@src()), lang.text("Clear Sound File"))) ref.set("sound_path", null);
    if ((try context.interact(Button{ .key = .src(@src()), .label = lang.text("Browse"), .style = &style.plain_button })).clicked) window.host.browseSoundFile(sound_target);
    try row.close(context);
    try window.widgets.hintText(context, .src(@src()), "A WAV or MP3 file.");
    try window.bind.slider(context, ref, "sound_volume", "Volume", .{ .display = .percent });
    try window.widgets.hintText(context, .src(@src()), "Only affects this alert's sound.");
    try options.close(context);
    try group.close(context);
}
