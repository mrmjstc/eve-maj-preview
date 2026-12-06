//! The configuration window's Game Events tab: a list of game events beside the selected one's settings, including what triggers it; main thread only.
const std = @import("std");
const ui = @import("ui");
const config = @import("../../../config.zig");
const notification = @import("../../../notifications/notification.zig");
const template = @import("../../../notifications/template.zig");
const look = @import("../../../thumbnail/look.zig");
const list_look = @import("../../../panels/list_look.zig");
const session = @import("../session.zig");
const bind = @import("../bind.zig");
const host = @import("../host.zig");
const pickers = @import("../pickers.zig");
const status = @import("../status.zig");
const style = @import("../style.zig");
const widgets = @import("../widgets.zig");
const glyphs = @import("../glyphs.zig");
const lang = @import("../../../lang/lang.zig");
const window_mod = @import("../window.zig");
const log = @import("../../../log.zig");

const Rect = ui.component.Rect;
const Text = ui.component.Text;
const Button = ui.component.Button;
const Canvas = ui.component.Canvas;
const Tooltip = ui.component.Tooltip;
const NotificationType = notification.NotificationType;
const TypeRef = session.Ref(config.NotificationTypeConfig);
const Window = window_mod.Window;
const slog = log.Scoped("dialog_knots");

const CUSTOM_TEXT_MAX_LENGTH = 100;
/// Holds notification.defaultText, which the box and its preview both show.
const DEFAULT_TEXT_SIZE = 128;
/// knots' Tooltip keys its popup and text as its own key indexed 1 and 2, so what it wraps takes this.
const TOOLTIP_CHILD_INDEX = 3;
/// A chip's left and right borders together.
const CHIP_BORDERS = 2;

/// Every type, by category, then as declared; chat rules have settings of their own instead, on the Chat Events tab.
const TYPES_IN_ORDER = blk: {
    var ordered: [std.enums.values(NotificationType).len]NotificationType = undefined;
    var listed_count: usize = 0;
    for (std.enums.values(notification.NotificationCategory)) |category| {
        if (category == .Chat) continue;
        for (std.enums.values(NotificationType)) |notification_type| {
            if (notification.notificationCategory(notification_type) != category) continue;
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
    selected: NotificationType = TYPES_IN_ORDER[0],
    /// Where a placeholder chip inserts, per type; the first box until another is focused.
    last_text_field: std.EnumArray(NotificationType, TextField) = .initFill(.custom_text),
};

/// A notification type's own settings, by its index in NotificationType.
pub fn typeRef(window: *Window, index: usize) TypeRef {
    const configs = &window.session.profile().ptr.notifications.type_configs;
    return .{ .session = window.session, .doc = .profile, .ptr = &configs.map.values[index], .layout = .none, .index = index };
}

pub fn show(window: *Window, context: *ui.Frame) !void {
    const is_enabled = window.session.profile().ptr.notifications.enabled;
    if (!is_enabled) {
        try window.widgets.noticeWithButton(context, .src(@src()), "Game Events requires alerts switched on in the Alert Options tab.", "Go to Alert Options", .notifications);
    } else if (!window.session.global().ptr.chatlog.enabled) {
        try window.widgets.noticeWithButton(context, .src(@src()), "Without Log Monitoring, only alerts for your own actions, like Profile Switch, are shown.", "Go to Log Monitoring", .log_monitoring);
    }
    const section = try window.widgets.openSection(context, "Game Events", "How each game event alerts you. Pick an event on the left to edit it.", &style.fill_section);
    const options = try window.widgets.openFillGroup(context, .src(@src()), is_enabled);
    const master_detail = Rect{ .key = .src(@src()), .style = &style.master_detail_fill };
    _ = try master_detail.open(context);
    try typeRoster(window, context);
    try typeDetail(window, context, window.kept.event_alerts.selected);
    try master_detail.close(context);
    try options.close(context);
    try section.close(context);
}

/// Not in a frame that also draws another's, as the search's index would: their keys would clash.
pub fn alertSettings(window: *Window, context: *ui.Frame, ref: TypeRef, notification_type: NotificationType, sound_target: pickers.Target, sound_index: usize) !void {
    try customText(window, context, ref, notification_type);
    try window.widgets.separator(context, .str("knots.events.separator.text"));

    const behavior = try window.widgets.openFieldGroup(context, .str("knots.events.behavior"), "Behavior");
    try window.bind.toggle(context, ref, "suppress_when_focused", "Suppress While Focused");
    try window.widgets.hintText(context, .src(@src()), "No alert while you're on that character; Alert History still lists it.");
    try window.bind.toggle(context, ref, "suppress_when_clicked", "Suppress After Click");
    try window.widgets.hintText(context, .src(@src()), "No alert briefly after you click that character; Alert History still lists it.");
    try window.bind.toggle(context, ref, "show_hidden_thumbnail", "Show Thumbnail Even If Hidden");
    try window.widgets.hintText(context, .src(@src()), "Only for as long as the alert lasts.");
    try window.bind.toggle(context, ref, "tts_enabled", "Speak Aloud (TTS)");
    try window.widgets.hintText(context, .src(@src()), "Reads the alert out loud. Voice settings are on the Alert Options tab.");
    try behavior.close(context);
    try window.widgets.separator(context, .str("knots.events.separator.behavior"));

    const border = try window.widgets.openFieldGroup(context, .str("knots.events.border"), "Border");
    try window.bind.toggle(context, ref, "show_border", "Show Border");
    try window.widgets.hintText(context, .src(@src()), "Marks the thumbnail with a colored border during the alert.");
    // A hidden border has no colour to set and nothing to flash.
    const border_options = try window.widgets.openGroup(context, .src(@src()), ref.get("show_border"));
    try window.bind.toggle(context, ref, "flash_border", "Flash Border");
    try window.widgets.hintText(context, .src(@src()), "Makes the border blink.");
    const defaults = config.ThumbnailConfig{};
    try window.bind.optionalColor(context, ref, "border_color", "Border Color", defaults.inactiveBorderColor);
    try window.widgets.hintText(context, .src(@src()), "Reset uses the default color.");
    try border_options.close(context);
    try border.close(context);
    try window.widgets.separator(context, .str("knots.events.separator.border"));

    try sound(window, context, ref, sound_target, sound_index);
}

/// Fires an alert on every client with the settings the window has for it, saved or not.
pub fn testAlert(window: *Window, notification_type: NotificationType, alert: config.NotificationTypeConfig) void {
    const notifier = window.session.notifier() orelse {
        slog.warn("Failed to test alert: the app isn't running", .{});
        return;
    };
    notifier.showTest(notification_type, alert) catch |err| {
        slog.err("Failed to test alert: {}", .{err});
        window.status.show(.failure, "Failed to test alert: {err}", .{ .err = err });
    };
}

/// The short name keeps the roster narrow; the detail header uses the full one.
fn typeShortLabel(notification_type: NotificationType) []const u8 {
    return lang.text(englishShortLabel(notification_type));
}

/// Returns whether it was clicked.
fn typeRow(window: *Window, context: *ui.Frame, notification_type: NotificationType, is_selected: bool) !bool {
    const index = @backingInt(notification_type);
    const row = Button{ .key = ui.Key.str("knots.events.row").indexed(index), .style = if (is_selected) &style.roster_row_selected else &style.roster_row };
    const response = try widgets.openRosterRow(context, row);
    const shown = typeShortLabel(notification_type);
    try context.ui().setAccessibilityName(response.id, shown);
    const ref = typeRef(window, index);
    try context.e(Rect{ .key = ui.Key.str("knots.events.dot").indexed(index), .style = if (ref.get("enabled")) &style.event_dot_on else &style.event_dot_off });
    try context.e(Text{
        .selectable = false,
        .key = ui.Key.str("knots.events.name").indexed(index),
        .content = shown,
        .style = if (is_selected) &style.roster_name_selected else &style.roster_name,
    });
    if (ref.get("tts_enabled")) try marker(context, ui.Key.str("knots.events.marker.tts").indexed(index), .speech, "Speaks aloud");
    if (ref.get("sound_enabled")) try marker(context, ui.Key.str("knots.events.marker.sound").indexed(index), .speaker, "Plays a custom sound");
    try row.close(context);
    return response.clicked;
}

fn typeDetail(window: *Window, context: *ui.Frame, notification_type: NotificationType) !void {
    const ref = typeRef(window, @backingInt(notification_type));
    const stack = try window.widgets.openScrollPane(context, .str("knots.events.detail"), style.detail_scroll);
    const previous_rows = window.widgets.useDetailRows();
    defer window.widgets.restoreRows(previous_rows);

    const header = try window.widgets.openDetailHeader(context, .src(@src()), null);
    try context.e(Text{ .selectable = false, .key = .src(@src()), .content = typeLabel(notification_type), .style = &style.roster_name_selected });
    var is_enabled: bool = ref.get("enabled");
    if ((try context.interact(Button{ .key = .src(@src()), .label = lang.text("\u{25B6} Test"), .disabled = !is_enabled, .style = &style.plain_button })).clicked) {
        testAlert(window, notification_type, ref.ptr.*);
    }
    try header.close(context);
    if (try window.widgets.switchRow(context, ui.Key.str("knots.events.enabled").indexed(ref.index), "Enabled", &is_enabled)) ref.set("enabled", is_enabled);
    try window.widgets.hintText(context, .src(@src()), "When off, this event never alerts.");
    try window.widgets.separator(context, .str("knots.events.separator.enabled"));

    const rest = try window.widgets.openGroup(context, .src(@src()), is_enabled);
    const timing = try window.widgets.openFieldGroup(context, .str("knots.events.timing"), "Timing");
    try window.bind.number(context, ref, "duration_ms", "Duration", .{ .shows_seconds = true, .unit = "s" });
    try window.widgets.hintText(context, .src(@src()), "How long the alert shows; 0 keeps it until dismissed.");
    try window.bind.number(context, ref, "throttle_ms", "Cooldown", .{ .shows_seconds = true, .unit = "s" });
    try window.widgets.hintText(context, .src(@src()), "Repeats within this time don't alert; Alert History still lists them.");
    try timing.close(context);
    try window.widgets.separator(context, .str("knots.events.separator.timing"));
    try trigger(window, context, notification_type);

    try alertSettings(window, context, ref, notification_type, .sound_file, ref.index);
    try rest.close(context);
    try stack.close(context);
}

/// What makes the few events with settings of their own fire, under their Timing.
fn trigger(window: *Window, context: *ui.Frame, notification_type: NotificationType) !void {
    if (notification_type == .TravelLeftBehind) {
        try travelTrigger(window, context);
    } else if (notification_type == .MiningIdle) {
        try miningIdleTrigger(window, context);
    } else if (notification_type == .MiningStopped) {
        try miningStoppedTrigger(window, context);
    }
}

fn travelTrigger(window: *Window, context: *ui.Frame) !void {
    const ref = window.session.profile().child("travel");
    const group = try window.widgets.openFieldGroup(context, .str("knots.events.travel"), "Travel Mode");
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
    try window.widgets.separator(context, .str("knots.events.separator.travel"));
}

fn miningIdleTrigger(window: *Window, context: *ui.Frame) !void {
    const ref = window.session.profile().child("mining");
    try miningNotice(window, context);
    const group = try window.widgets.openFieldGroup(context, .str("knots.events.mining_idle"), "Detection");
    const options = try window.widgets.openGroup(context, .src(@src()), isMiningTracked(window));
    try window.bind.number(context, ref, "idle_alert_window_seconds", "Detection Window", .{ .unit = "s" });
    try window.widgets.hintText(context, .src(@src()), "The time mining cycles are counted over.");
    try window.bind.number(context, ref, "idle_alert_threshold", "Minimum Cycles", .{ .unit = "cycles", .singular_unit = "cycle" });
    try window.widgets.hintText(context, .src(@src()), "Fewer mining cycles than this in the window counts as slow.");
    try options.close(context);
    try group.close(context);
    try window.widgets.separator(context, .str("knots.events.separator.mining_idle"));
}

fn miningStoppedTrigger(window: *Window, context: *ui.Frame) !void {
    const ref = window.session.profile().child("mining");
    try miningNotice(window, context);
    const group = try window.widgets.openFieldGroup(context, .str("knots.events.mining_stopped"), "Detection");
    const options = try window.widgets.openGroup(context, .src(@src()), isMiningTracked(window));
    try window.bind.number(context, ref, "stopped_alert_window_seconds", "Silence Window", .{ .unit = "s" });
    try window.widgets.hintText(context, .src(@src()), "How long without mining before the alert.");
    try options.close(context);
    try group.close(context);
    try window.widgets.separator(context, .str("knots.events.separator.mining_stopped"));
}

/// The mining alerts are worked out from the mining rate, so they need it on.
fn miningNotice(window: *Window, context: *ui.Frame) !void {
    if (isMiningTracked(window)) return;
    try window.widgets.notice(context, .src(@src()), "Needs the mining rate switched on, from its text on the thumbnail or client list preview.");
}

/// The thumbnails' or the client list's mining rate is shown, which is when the tracker behind these alerts runs.
fn isMiningTracked(window: *Window) bool {
    return window.session.profile().ptr.tracksMining();
}

fn typeLabel(notification_type: NotificationType) []const u8 {
    return lang.text(englishLabel(notification_type));
}

/// In English, capitalised like the sidebar's headings; boxedText translates it.
fn categoryHeading(category: notification.NotificationCategory) []const u8 {
    return switch (category) {
        .Fleet => "FLEET",
        .Mining => "MINING",
        .Combat => "COMBAT",
        .Navigation => "NAVIGATION",
        .Chat => "CHAT",
        .General => "GENERAL",
    };
}

fn englishLabel(notification_type: NotificationType) []const u8 {
    return switch (notification_type) {
        .AggressionCantJump => "Aggression Can't Jump",
        .AsteroidDepleted => "Asteroid Depleted",
        .AutoMinimizeToggle => "Auto-Minimize Toggle",
        .AutopilotApproaching => "Autopilot Approaching",
        .AutopilotReached => "Autopilot Reached",
        .BombLauncherEmpty => "Bomb Launcher Empty",
        .CargoFull => "Cargo Full",
        .ChatIntel => "Chat Intel",
        .ChatKeyword => "Chat Keyword",
        .CloakFailed => "Cloak Failed",
        .CloakedCantWarp => "Cloaked Can't Warp",
        .ConduitJump => "Conduit Jump",
        .ConversationInvite => "Conversation Invite",
        .CrystalBroke => "Crystal Broke",
        .CycleExclusion => "Cycle Exclusion",
        .Decloak => "Decloak",
        .Docking => "Docking",
        .EcmJammed => "ECM Jammed",
        .FleetDisband => "Fleet Disband",
        .FleetFollow => "Fleet Follow into Warp",
        .FleetInvite => "Fleet Invite",
        .FleetRegroup => "Fleet Regrouped",
        .Generic => "Generic",
        .GroupMembership => "Group Membership",
        .HotkeySuspend => "Hotkeys Suspended/Resumed",
        .JumpCloning => "Jump Cloning",
        .JumpRange => "Jump Range",
        .MiningCompression => "Mining Compression",
        .MiningIdle => "Mining Idle",
        .MiningStopped => "Mining Stopped",
        .ObservatoryDecloak => "Observatory Decloak",
        .ProfileSwitch => "Profile Switch",
        .SavedPositionMove => "Moved to Saved Position",
        .SelfDestruct => "Self-Destruct",
        .SystemChange => "System Change",
        .TakingDamage => "Taking Damage",
        .TravelLeftBehind => "Left Behind",
        .WarpBubble => "Warp Disrupted Bubble",
        .WarpDisrupted => "Warp Disrupted",
        .WarpScrambled => "Warp Scrambled",
    };
}

fn englishShortLabel(notification_type: NotificationType) []const u8 {
    return switch (notification_type) {
        .AggressionCantJump => "Aggression Timer",
        .AsteroidDepleted => "Asteroid Empty",
        .AutoMinimizeToggle => "Auto-Minimize",
        .AutopilotApproaching => "AP Approaching",
        .AutopilotReached => "Waypoint Reached",
        .BombLauncherEmpty => "Out of Bombs",
        .CargoFull => "Cargo Full",
        .ChatIntel => "Chat Intel",
        .ChatKeyword => "Chat Keyword",
        .CloakFailed => "Cloak Failed",
        .CloakedCantWarp => "Cloaked Warp",
        .ConduitJump => "Conduit Jump",
        .ConversationInvite => "Convo Invite",
        .CrystalBroke => "Crystal Broke",
        .CycleExclusion => "Cycle Exclusion",
        .Decloak => "Decloak",
        .Docking => "Docking",
        .EcmJammed => "ECM Jammed",
        .FleetDisband => "Fleet Disband",
        .FleetFollow => "Fleet Follow",
        .FleetInvite => "Fleet Invite",
        .FleetRegroup => "Fleet Regrouped",
        .Generic => "Generic",
        .GroupMembership => "Group Membership",
        .HotkeySuspend => "Hotkey Suspend",
        .JumpCloning => "Jump Cloning",
        .JumpRange => "Jump Range",
        .MiningCompression => "Compression",
        .MiningIdle => "Mining Idle",
        .MiningStopped => "Mining Stopped",
        .ObservatoryDecloak => "Obs Decloak",
        .ProfileSwitch => "Profile Switch",
        .SavedPositionMove => "Saved Position",
        .SelfDestruct => "Self-Destruct",
        .SystemChange => "System Change",
        .TakingDamage => "Taking Damage",
        .TravelLeftBehind => "Left Behind",
        .WarpBubble => "Warp Bubble",
        .WarpDisrupted => "Warp Disrupted",
        .WarpScrambled => "Warp Scrambled",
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
    const roster = Rect{ .key = .src(@src()), .style = try rosterStyle(context) };
    _ = try roster.open(context);
    const rows = try window.widgets.openScrollPane(context, .str("knots.events.rows"), style.roster_scroll);
    var last_category: ?notification.NotificationCategory = null;
    for (TYPES_IN_ORDER) |notification_type| {
        const category = notification.notificationCategory(notification_type);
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
    const glyph_key = key.indexed(TOOLTIP_CHILD_INDEX);
    try context.e(Canvas{
        .key = glyph_key,
        .commands = try glyphs.commands(context.arena(), glyph, style.ROSTER_MARKER_SIZE, try glyphs.snapOffset(context, glyph_key), style.MUTED.value),
        .style = &style.roster_marker,
    });
    try tooltip.close(context);
}

fn customText(window: *Window, context: *ui.Frame, ref: TypeRef, notification_type: NotificationType) !void {
    const primary_sample = notification.sample(notification_type);
    const alt_state = notification.altState(notification_type);
    const group = try window.widgets.openFieldGroup(context, .str("knots.events.text"), "Custom Text");
    try window.bind.toggle(context, ref, "show_text", "Show Text");
    try window.widgets.hintText(context, .src(@src()), "Off hides the text on thumbnails and the client list. Borders, sound, speech and Alert History still work.");
    try textBox(window, context, ref, notification_type, .custom_text, primary_sample, alt_state != null);
    if (alt_state) |state| {
        var alt_sample = primary_sample;
        alt_sample.state = state;
        try textBox(window, context, ref, notification_type, .custom_text_alt, alt_sample, true);
    }

    try placeholderChips(window, context, ref, notification_type);

    try preview(context, notification_type, .custom_text, ref.get("custom_text"), primary_sample);
    if (alt_state) |state| {
        var alt_sample = primary_sample;
        alt_sample.state = state;
        try preview(context, notification_type, .custom_text_alt, ref.get("custom_text_alt"), alt_sample);
    }
    const shown_text = try window.widgets.openGroup(context, .src(@src()), ref.get("show_text"));
    try window.bind.optionalColor(context, ref, "text_color", "Text Color", window.session.profile().ptr.notifications.color);
    try window.widgets.hintText(context, .src(@src()), "Reset uses the Alert text's color on the Appearance tab.");
    if (window.session.showsClientList()) {
        try window.bind.optionalColor(context, ref, "chip_color", "Chip Color", list_look.pillFill(list_look.BADGE_ALERT, window.session.profile().ptr.listView.notificationChipColor));
        try window.widgets.hintText(context, .src(@src()), "Behind the text in the Client List. Reset uses the Client List's chip color.");
    }
    if (notification_type == .ChatIntel) {
        try window.bind.toggle(context, ref, "color_system_name", "Color System Name");
        try window.widgets.hintText(context, .src(@src()), "Uses the same color as the system's name on thumbnails, when the text starts with the system.");
    }
    try shown_text.close(context);
    try group.close(context);
}

/// A row per run of chips that fits, since knots only wraps text.
fn placeholderChips(window: *Window, context: *ui.Frame, ref: TypeRef, notification_type: NotificationType) !void {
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

/// Past the last of `tokens` from `first` that fits on a row; always takes at least one.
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
    const is_clicked = (try context.interact(Button{ .key = key.indexed(TOOLTIP_CHILD_INDEX), .label = token, .style = &style.placeholder_chip })).clicked;
    try tip.close(context);
    return is_clicked;
}

fn textBox(window: *Window, context: *ui.Frame, ref: TypeRef, notification_type: NotificationType, comptime field: TextField, sample: notification.Notification, has_states: bool) !void {
    const name = @tagName(field);
    const state = sample.state orelse .on;
    const label = if (has_states) englishStateLabel(state) else "Text";
    const row = try window.widgets.openBinding(context, ui.Key.str("knots.events.text:" ++ name).indexed(ref.index), label);
    var buffer: [DEFAULT_TEXT_SIZE]u8 = undefined;
    // The box keeps its placeholder until the frame is drawn, so it can't point at this stack buffer.
    try window.bind.styledTextBox(context, ref, name, try context.arena().dupe(u8, notification.defaultText(sample, &buffer)), &style.custom_text_input);
    if (context.ui().focused(bind.boxKey(ref, name).hash())) window.kept.event_alerts.last_text_field.set(notification_type, field);
    if ((try context.interact(Button{ .key = ui.Key.str("knots.events.text.clear:" ++ name).indexed(ref.index), .label = "\u{00D7}", .style = &style.icon_button_danger_text })).clicked) {
        ref.set(name, null);
    }
    try row.close(context);
    try window.widgets.hintText(context, ui.Key.str("knots.events.text.hint:" ++ name).indexed(ref.index), "Leave empty for the gray default. Type \\n for a new line.");
}

/// Inserts at the caret of the box last focused, as long as it still fits.
fn insertToken(window: *Window, context: *ui.Frame, ref: TypeRef, notification_type: NotificationType, token: []const u8) void {
    switch (window.kept.event_alerts.last_text_field.get(notification_type)) {
        inline .custom_text, .custom_text_alt => |field| {
            const name = @tagName(field);
            const current = ref.get(name) orelse "";
            if (current.len + token.len > CUSTOM_TEXT_MAX_LENGTH) return;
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

/// Mirrors notifications/template.zig's render with each placeholder's sample value.
fn preview(context: *ui.Frame, notification_type: NotificationType, comptime field: TextField, custom: ?[]const u8, sample: notification.Notification) !void {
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

fn sound(window: *Window, context: *ui.Frame, ref: TypeRef, sound_target: pickers.Target, sound_index: usize) !void {
    const group = try window.widgets.openFieldGroup(context, .str("knots.events.sound"), "Sound");
    try window.bind.toggle(context, ref, "sound_enabled", "Play Custom Sound");
    try window.widgets.hintText(context, .src(@src()), "Plays a sound file of your choice with the alert.");
    const options = try window.widgets.openGroup(context, .src(@src()), ref.get("sound_enabled"));
    const row = try window.widgets.openBinding(context, .src(@src()), "Sound File");
    const path = ref.get("sound_path") orelse "";
    // The file's name only; the full path is what's saved.
    try widgets.boxedText(context, .src(@src()), if (path.len == 0) "None" else std.fs.path.basename(path), &style.path_box, if (path.len == 0) &style.path_text_empty else &style.path_text);
    if (path.len > 0 and (try context.interact(Button{ .key = .src(@src()), .label = "\u{00D7}", .style = &style.icon_button_danger_text })).clicked) ref.set("sound_path", null);
    if ((try context.interact(Button{ .key = .src(@src()), .label = lang.text("Browse"), .style = &style.plain_button })).clicked) window.host.browseSoundFile(sound_target, sound_index);
    try row.close(context);
    try window.widgets.hintText(context, .src(@src()), "A WAV or MP3 file.");
    try window.bind.slider(context, ref, "sound_volume", "Volume", .{ .display = .percent });
    try window.widgets.hintText(context, .src(@src()), "Only affects this alert's sound.");
    try options.close(context);
    try group.close(context);
}
