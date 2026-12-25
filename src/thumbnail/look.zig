//! What a thumbnail's overlay shows (RenderSettings, compared to skip redundant redraws), decided from the thumbnail and the profile; no drawing.
const std = @import("std");
const clock = @import("../platform/clock.zig");
const geometry = @import("../util/geometry.zig");
const config_mod = @import("../config.zig");
const types = @import("../config/types.zig");
const color_mod = @import("../util/color.zig");
const strings = @import("../util/strings.zig");
const stack = @import("../notifications/stack.zig");
const stats_mod = @import("../activity/stats.zig");

const ActivityStats = stats_mod.ActivityStats;
const TextPosition = types.TextPosition;
const BorderStyle = types.BorderStyle;
const scalePixels = geometry.scalePixels;

const OVERLAY_ALPHA = 255;
/// Custom text can split a notification over lines (see notifications/template.zig).
pub const MAX_LINES_PER_NOTIFICATION = 3;
pub const MAX_NOTIFICATION_LINES = stack.CAPACITY * MAX_LINES_PER_NOTIFICATION;

/// One resolved line of the notification block.
pub const NotificationLine = struct {
    text: []const u8 = "",
    color: u32 = 0xFFFFFF,
    /// Bytes of `text` drawn in lead_color; 0 for none.
    lead_length: usize = 0,
    lead_color: u32 = 0,
};

/// One overlay text's font, place and colours.
pub const TextStyle = struct {
    /// Borrows from config.
    font_name: []const u8 = types.DEFAULT_FONT,
    font_size: i32 = types.DEFAULT_FONT_SIZE,
    font_weight: types.FontWeight = .regular,
    position: TextPosition,
    offset_x: i32 = 0,
    offset_y: i32 = 0,
    color: u32 = 0xFFFFFF,
    bg_color: u32 = 0x80000000,
    bg_corner_radius: i32 = 0,
};

/// All an overlay depends on except the stat config, which every config edit's cache clear covers.
pub const RenderSettings = struct {
    /// Every overlay text; the per-element flags below are already false without it.
    shows_text: bool = true,
    shows_character_name: bool = true,
    /// Borrows from the thumbnail's cached_display_name.
    display_name: []const u8 = "",
    shows_system_name: bool = false,
    /// Borrows from the thumbnail.
    system_name: []const u8 = "",
    character_name_style: TextStyle = .{ .position = .top_left },
    system_name_style: TextStyle = .{ .position = .bottom_left },
    shows_notifications: bool = false,
    /// Borrows the notification stack's text, freed as entries expire, so compare by notification_revision.
    notification_lines: [MAX_NOTIFICATION_LINES]NotificationLine = @splat(.{}),
    notification_line_count: usize = 0,
    notification_revision: u32 = 0,
    notifications_position: TextPosition = .center,
    notifications_offset_x: i32 = 0,
    notifications_offset_y: i32 = 0,
    /// Borrows from config.
    notifications_font_name: []const u8 = types.DEFAULT_FONT,
    notifications_font_size: i32 = types.DEFAULT_FONT_SIZE,
    notifications_font_weight: types.FontWeight = .regular,
    notifications_bg_color: u32 = 0x80000000,
    notifications_bg_corner_radius: i32 = 0,

    shows_border: bool = true,
    border_width: u8 = 2,
    border_color: u32 = 0xFF606060,
    border_style: BorderStyle = .solid,

    shows_exclusion_overlay: bool = false,
    exclusion_overlay_style: types.ExclusionOverlayStyle = .x,
    exclusion_overlay_color: u32 = 0x33A62222,

    shows_check_mark_overlay: bool = false,
    check_mark_overlay_style: types.CheckMarkOverlayStyle = .check,
    check_mark_overlay_color: u32 = 0x332EB84D,

    shows_group_badge: bool = false,
    /// Borrows from the thumbnail.
    group_badge_text: []const u8 = "",
    group_badge_style: TextStyle = .{ .position = .right_center, .color = 0xFF44FF44 },

    shows_session_timer: bool = false,
    /// 0 while not shown.
    session_minutes: u64 = 0,
    session_timer_style: TextStyle = .{ .position = .right_center, .offset_y = -24 },

    combat_incoming_bg_color: u32 = 0x80000000,
    combat_outgoing_bg_color: u32 = 0x80000000,
    mining_bg_color: u32 = 0x80000000,
    bounty_bg_color: u32 = 0x80000000,
    resources_bg_color: u32 = 0x80000000,
    ping_bg_color: u32 = 0x80000000,

    shows_thumbnail: bool = true,
    overlay_alpha: u8 = OVERLAY_ALPHA,

    overlay_width: c_int,
    overlay_height: c_int,

    /// Only the readings the texts show, so a change to any other isn't a redraw.
    stats: ActivityStats = .{},
};

/// The by-name marks a character carries for the session.
pub const Marks = struct {
    is_excluded_from_cycle: bool = false,
    is_checked: bool = false,
};

/// What renderSettings reads off a thumbnail; overlay.zig gathers it, along with what only the OS can tell.
pub const Subject = struct {
    state: config_mod.ThumbnailState,
    is_shown: bool,
    is_focused: bool,
    is_hovered: bool,
    marks: Marks,
    /// The character's own hide_thumbnail.
    is_hidden_for_character: bool,
    /// Borrows from the thumbnail.
    display_name: []const u8,
    /// Borrows from the thumbnail.
    system_name: []const u8,
    /// Borrows from the thumbnail.
    group_badge_label: []const u8,
    /// Null when unique character colours are off or no character is logged in.
    character_color: ?u32,
    system_color: u32,
    border_colors: ?config_mod.CharacterBorderColors,
    opacity: u8,
    /// Null while no character is logged in.
    session_minutes: ?u64,
    /// Borrows from the roster's client.
    stats: *const ActivityStats,
    /// Borrows from the roster's client.
    notifications: *const stack.NotificationStack,
    /// Already at the window's DPI.
    overlay_width: c_int,
    /// Already at the window's DPI.
    overlay_height: c_int,
    dpi_scale: f32,
    now: clock.Ticks,
};

const Border = struct { is_shown: bool, width: u8, color: u32, style: BorderStyle };

/// The single point where a thumbnail's state and the profile decide everything its overlay shows.
pub fn renderSettings(config: *const config_mod.Config, subject: *const Subject) RenderSettings {
    const thumbnail_config = &config.thumbnail;
    const state_config = thumbnail_config.stateVisual(subject.state);
    const is_shown = subject.is_shown;
    const is_active_hidden = subject.state == .active and thumbnail_config.active_thumbnail_hidden;
    // A hidden thumbnail shows no border or text either.
    const hides_all = !is_shown or subject.is_hidden_for_character or is_active_hidden;
    const shows_text = !hides_all and thumbnail_config.show_text;
    const forces_opaque_backgrounds = forcesOpaqueBackgrounds(thumbnail_config, subject.opacity);
    const border = resolveBorder(config, subject, state_config, hides_all);
    const dpi_scale = subject.dpi_scale;
    const session_minutes = if (shows_text and thumbnail_config.session_timer_text.shown) subject.session_minutes else null;

    var settings: RenderSettings = .{
        .shows_text = shows_text,
        .shows_character_name = shows_text and thumbnail_config.character_name_text.shown,
        .display_name = subject.display_name,
        .shows_system_name = shows_text and thumbnail_config.system_name_text.shown and subject.system_name.len > 0,
        .system_name = subject.system_name,
        .character_name_style = characterNameStyle(thumbnail_config, subject.state, subject.character_color, subject.opacity, dpi_scale),
        .system_name_style = resolveStyle(&thumbnail_config.system_name_text.style, subject.system_color, state_config, forces_opaque_backgrounds, dpi_scale),
        .notifications_bg_color = resolveTextBgColor(state_config, thumbnail_config.alert_text.style.bg_color, forces_opaque_backgrounds),
        .combat_incoming_bg_color = resolveTextBgColor(state_config, config.thumbnail.combat_text.incoming.style.bg_color, forces_opaque_backgrounds),
        .combat_outgoing_bg_color = resolveTextBgColor(state_config, config.thumbnail.combat_text.outgoing.style.bg_color, forces_opaque_backgrounds),
        .mining_bg_color = resolveTextBgColor(state_config, config.thumbnail.mining_text.style.bg_color, forces_opaque_backgrounds),
        .bounty_bg_color = resolveTextBgColor(state_config, config.thumbnail.bounty_text.style.bg_color, forces_opaque_backgrounds),
        .resources_bg_color = resolveTextBgColor(state_config, config.thumbnail.resources_text.style.bg_color, forces_opaque_backgrounds),
        .ping_bg_color = resolveTextBgColor(state_config, config.thumbnail.ping_text.style.bg_color, forces_opaque_backgrounds),
        .shows_notifications = shows_text and config.notifications.enabled,
        .notifications_position = thumbnail_config.alert_text.style.position,
        .notifications_offset_x = thumbnail_config.alert_text.style.offset_x,
        .notifications_offset_y = thumbnail_config.alert_text.style.offset_y,
        .notifications_font_name = thumbnail_config.alert_text.style.font_name,
        .notifications_font_size = scalePixels(thumbnail_config.alert_text.style.font_size, dpi_scale),
        .notifications_font_weight = thumbnail_config.alert_text.style.font_weight,
        .notifications_bg_corner_radius = scalePixels(thumbnail_config.alert_text.style.bg_corner_radius, dpi_scale),
        .shows_border = border.is_shown,
        .border_width = border.width,
        .border_color = border.color,
        .border_style = border.style,
        .shows_exclusion_overlay = subject.marks.is_excluded_from_cycle and is_shown,
        .exclusion_overlay_style = thumbnail_config.exclusion_overlay_style,
        .exclusion_overlay_color = thumbnail_config.exclusion_overlay_color,
        .shows_check_mark_overlay = subject.marks.is_checked and is_shown,
        .check_mark_overlay_style = thumbnail_config.check_mark_overlay_style,
        .check_mark_overlay_color = thumbnail_config.check_mark_overlay_color,
        .shows_group_badge = shows_text and thumbnail_config.quick_group_badge_text.shown and subject.group_badge_label.len > 0,
        .group_badge_text = subject.group_badge_label,
        .group_badge_style = resolveStyle(&thumbnail_config.quick_group_badge_text.style, thumbnail_config.quick_group_badge_text.color, state_config, forces_opaque_backgrounds, dpi_scale),
        .shows_session_timer = session_minutes != null,
        .session_minutes = session_minutes orelse 0,
        .session_timer_style = resolveStyle(&thumbnail_config.session_timer_text.style, thumbnail_config.session_timer_text.color, state_config, forces_opaque_backgrounds, dpi_scale),
        // Visibility and the character's own hide_thumbnail win over the state's show_thumbnail.
        .shows_thumbnail = if (!is_shown or subject.is_hidden_for_character) false else state_config.show_thumbnail orelse !is_active_hidden,
        .overlay_alpha = if (forces_opaque_backgrounds) subject.opacity else OVERLAY_ALPHA,
        .overlay_width = subject.overlay_width,
        .overlay_height = subject.overlay_height,
        .stats = if (shows_text) shownStats(thumbnail_config, subject.stats) else .{},
    };
    if (settings.shows_notifications) {
        settings.notification_line_count = notificationLines(&settings.notification_lines, subject.notifications, subject.is_focused, config.notifications.color);
        settings.notification_revision = subject.notifications.revision;
    }
    return settings;
}

/// Also for labels drawn outside a thumbnail, such as the drag's ghost outlines.
pub fn characterNameStyle(thumbnail_config: *const config_mod.Thumbnail, state: config_mod.ThumbnailState, character_color: ?u32, opacity: u8, dpi_scale: f32) TextStyle {
    const state_config = thumbnail_config.stateVisual(state);
    // Unique character colours win over the state's text colour.
    const text_color = character_color orelse state_config.text_color orelse thumbnail_config.character_name_text.color;
    return resolveStyle(&thumbnail_config.character_name_text.style, text_color, state_config, forcesOpaqueBackgrounds(thumbnail_config, opacity), dpi_scale);
}

pub fn renderSettingsEqual(first: RenderSettings, second: RenderSettings) bool {
    return first.shows_thumbnail == second.shows_thumbnail and visualEqual(first, second);
}

pub fn renderSettingsOnlyVisibilityChanged(first: RenderSettings, second: RenderSettings) bool {
    return first.shows_thumbnail != second.shows_thumbnail and visualEqual(first, second);
}

/// Unchanged config and notification slices keep their pointer and length, so those are checked first.
pub fn stringsEqualFast(first: []const u8, second: []const u8) bool {
    return (first.ptr == second.ptr and first.len == second.len) or std.mem.eql(u8, first, second);
}

/// The character's badge-enabled groups by name or 1-based number ("1, Miners"), or "" for none; caller owns it.
pub fn groupBadgeLabel(allocator: std.mem.Allocator, config: *const config_mod.Config, character_name: []const u8) ![]const u8 {
    var label: std.Io.Writer.Allocating = .init(allocator);
    errdefer label.deinit();
    for (config.hotkey_groups.items, 1..) |*group, number| {
        if (!group.show_badge or strings.indexOfString(group.characters.items, character_name) == null) continue;
        if (label.written().len > 0) try label.writer.writeAll(", ");
        if (group.name.len > 0) try label.writer.writeAll(group.name) else try label.writer.print("{}", .{number});
    }
    return label.toOwnedSlice();
}

/// All fields but shows_thumbnail, walked at comptime so new fields are always compared.
fn visualEqual(first: RenderSettings, second: RenderSettings) bool {
    const info = @typeInfo(RenderSettings).@"struct";
    inline for (info.field_names, info.field_types) |name, F| {
        if (comptime std.mem.eql(u8, name, "shows_thumbnail")) continue;
        if (!valuesEqual(F, @field(first, name), @field(second, name))) return false;
    }
    return true;
}

fn valuesEqual(comptime T: type, first: T, second: T) bool {
    if (T == []const u8) return stringsEqualFast(first, second);
    // The cached line's text may have been freed; notification_revision catches a change its address and length miss.
    if (T == NotificationLine) return first.text.ptr == second.text.ptr and first.text.len == second.text.len and first.color == second.color and first.lead_length == second.lead_length and first.lead_color == second.lead_color;
    switch (@typeInfo(T)) {
        .@"struct" => |info| {
            inline for (info.field_names, info.field_types) |name, F| {
                if (!valuesEqual(F, @field(first, name), @field(second, name))) return false;
            }
            return true;
        },
        .array => |info| {
            for (first, second) |first_item, second_item| {
                if (!valuesEqual(info.child, first_item, second_item)) return false;
            }
            return true;
        },
        else => return first == second,
    }
}

/// The readings the texts are set to show, the rest left as if never reported.
fn shownStats(thumbnail_config: *const config_mod.Thumbnail, stats: *const ActivityStats) ActivityStats {
    const combat = &thumbnail_config.combat_text;
    const mining = &thumbnail_config.mining_text;
    const resources = &thumbnail_config.resources_text;
    var shown: ActivityStats = .{};
    if (combat.shown) {
        if (combat.incoming.shown) shown.incoming_dps = stats.shownIncoming();
        if (combat.outgoing.shown) shown.outgoing_dps = stats.shownOutgoing();
    }
    if (mining.shown) {
        shown.mining_rate = stats.shownMining();
        if (mining.show_isk_rate) shown.mining_isk_rate = stats.shownMiningIsk();
        if (mining.show_lasers) {
            shown.active_laser_count = stats.active_laser_count;
            shown.fitted_laser_count = stats.fitted_laser_count;
        }
    }
    if (thumbnail_config.bounty_text.shown) shown.bounty_isk_rate = stats.shownBounty();
    if (resources.shown) {
        shown.has_resources = stats.has_resources;
        if (resources.show_cpu) shown.cpu_percent = stats.cpu_percent;
        if (resources.show_ram) shown.ram_mb = stats.ram_mb;
        if (resources.show_vram) {
            shown.has_vram = stats.has_vram;
            shown.vram_mb = stats.vram_mb;
        }
    }
    if (thumbnail_config.ping_text.shown) {
        shown.has_ping = stats.has_ping;
        shown.ping_ms = stats.ping_ms;
    }
    return shown;
}

/// `style` points at a config TextStyle.
fn resolveStyle(style: anytype, color: u32, state_config: config_mod.StateVisual, is_forced_opaque: bool, dpi_scale: f32) TextStyle {
    return .{
        .font_name = style.font_name,
        .font_size = scalePixels(style.font_size, dpi_scale),
        .font_weight = style.font_weight,
        .position = style.position,
        .offset_x = style.offset_x,
        .offset_y = style.offset_y,
        .color = color,
        .bg_color = resolveTextBgColor(state_config, style.bg_color, is_forced_opaque),
        .bg_corner_radius = scalePixels(style.bg_corner_radius, dpi_scale),
    };
}

/// Only below full opacity, so at 100% the backgrounds keep their own alpha.
fn forcesOpaqueBackgrounds(thumbnail_config: *const config_mod.Thumbnail, opacity: u8) bool {
    return thumbnail_config.apply_opacity_to_overlay_texts and opacity < 255;
}

/// Forced opaque when the window's Opacity applies, so the two alphas don't compound.
fn resolveTextBgColor(state_config: config_mod.StateVisual, base_color: u32, is_forced_opaque: bool) u32 {
    const resolved = state_config.text_bg_color orelse base_color;
    return if (is_forced_opaque) color_mod.withAlpha(resolved, 255) else resolved;
}

/// The hover border unless outranked; else, lowest first: Active/Inactive base, state override, the character's colours, the alert type's own colour.
fn resolveBorder(config: *const config_mod.Config, subject: *const Subject, state_config: config_mod.StateVisual, hides_all: bool) Border {
    const thumbnail_config = &config.thumbnail;
    const state = subject.state;
    const is_focused = subject.is_focused;
    // Alert builds on Active, being an attention event.
    const uses_focused_look = state == .active or state == .alert;
    // Only the newest notification drives border effects; older entries only add text lines.
    const newest = if (state == .alert) subject.notifications.newest() else null;

    // With suppress_when_focused, a focused character's alert borders as Active.
    const is_suppressed = if (newest) |notification| notification.suppresses_when_focused and is_focused else false;

    // Click-through thumbnails can't be clicked, so they show no hover.
    const shows_hover = subject.is_hovered and thumbnail_config.show_border_when_hovered and !config.interaction.click_through;
    const shows_focused_border = is_focused and (state_config.show_border orelse thumbnail_config.show_border_when_focused);
    const is_hover_outranked = switch (state) {
        .active => shows_focused_border,
        .inactive, .minimized => false,
        .alert => shows_focused_border or (if (newest) |notification| !is_suppressed and hasOwnBorder(notification, subject.now) else false),
        .dragging => true,
    };
    if (shows_hover and !is_hover_outranked) return .{
        .is_shown = !hides_all,
        .width = thumbnail_config.hover_border_width,
        .color = (if (subject.border_colors) |character_colors| character_colors.hover_border_color else null) orelse thumbnail_config.hover_border_color,
        .style = thumbnail_config.hover_border_style,
    };
    // A focused character keeps its active border through an alert without one, but flashes with one.
    const notification_hides = if (newest) |notification| (!is_focused and !notification.shows_border) or (!is_suppressed and notification.isFlashOff(subject.now)) else false;
    const is_shown = !hides_all and !notification_hides and (state_config.show_border orelse (if (uses_focused_look) thumbnail_config.show_border_when_focused else thumbnail_config.show_border_when_inactive));

    var color = state_config.border_color orelse (if (uses_focused_look) config.focusedBorderColor() else thumbnail_config.inactive_border_color);
    var has_alert_color = false;
    if (newest) |notification| {
        if (!is_suppressed) {
            if (notification.border_color_override) |override| {
                color = override;
                has_alert_color = true;
            }
        }
    }
    if (subject.border_colors) |character_colors| {
        const override = switch (state) {
            .active => character_colors.active_border_color,
            .alert => if (has_alert_color) null else character_colors.active_border_color,
            .inactive, .minimized => character_colors.inactive_border_color,
            .dragging => null,
        };
        if (override) |c| color = c;
    }

    return .{
        .is_shown = is_shown,
        .width = state_config.border_width orelse (if (uses_focused_look) thumbnail_config.border_width else thumbnail_config.inactive_border_width),
        .color = color,
        .style = state_config.border_style orelse (if (uses_focused_look) thumbnail_config.border_style else thumbnail_config.inactive_border_style),
    };
}

/// Its own colour, or a flash still running; without either, its border is the focused one.
fn hasOwnBorder(notification: stack.ActiveNotification, now: clock.Ticks) bool {
    return notification.shows_border and (notification.border_color_override != null or notification.isFlashing(now));
}

/// Newest first; each entry filters and colours itself.
fn notificationLines(out: *[MAX_NOTIFICATION_LINES]NotificationLine, notifications: *const stack.NotificationStack, is_focused: bool, base_color: u32) usize {
    var count: usize = 0;
    for (notifications.items()) |entry| {
        if (!entry.shows_text or (entry.suppresses_when_focused and is_focused)) continue;
        const color = entry.text_color_override orelse base_color;
        var lines = std.mem.splitScalar(u8, entry.text, '\n');
        var line_index: usize = 0;
        while (lines.next()) |line| : (line_index += 1) {
            if (line_index == MAX_LINES_PER_NOTIFICATION) break;
            out[count] = .{ .text = line, .color = color };
            if (entry.lead) |lead| {
                if (line_index == 0 and lead.length <= line.len) {
                    out[count].lead_length = lead.length;
                    out[count].lead_color = lead.color;
                }
            }
            count += 1;
        }
    }
    return count;
}

const testing = std.testing;
const NO_STATS: ActivityStats = .{};
const NO_NOTIFICATIONS: stack.NotificationStack = .{};
const TEST_START: clock.Ticks = .{ .ms = 1000 };

fn testConfig() !config_mod.Config {
    return .defaultsWithProfile(testing.allocator, "Test");
}

// Shown, at 96 DPI, focused only when Active, with nothing to report.
fn testSubject(state: config_mod.ThumbnailState) Subject {
    return .{
        .state = state,
        .is_shown = true,
        .is_focused = state == .active,
        .is_hovered = false,
        .marks = .{},
        .is_hidden_for_character = false,
        .display_name = "Pilot",
        .system_name = "",
        .group_badge_label = "",
        .character_color = null,
        .system_color = 0xFFFFFF,
        .border_colors = null,
        .opacity = 255,
        .session_minutes = null,
        .stats = &NO_STATS,
        .notifications = &NO_NOTIFICATIONS,
        .overlay_width = 282,
        .overlay_height = 158,
        .dpi_scale = 1.0,
        .now = TEST_START,
    };
}

fn testEntry(text: []const u8) stack.ActiveNotification {
    return .{
        .text = text,
        .notification_type = .fleet_invite,
        .start_time = TEST_START,
        .duration_ms = 5000,
        .suppresses_when_focused = false,
        .suppresses_when_clicked = false,
    };
}

// Borrows `entry.text`, so the stack is never deinited.
fn testStack(entry: stack.ActiveNotification) stack.NotificationStack {
    var notifications: stack.NotificationStack = .{};
    notifications.entries[0] = entry;
    notifications.entry_count = 1;
    return notifications;
}

test "an unfocused thumbnail hides its border by default" {
    var config = try testConfig();
    defer config.deinit();
    const subject = testSubject(.inactive);
    const settings = renderSettings(&config, &subject);
    try testing.expect(!settings.shows_border);
    try testing.expectEqual(config.thumbnail.inactive_border_color, settings.border_color);
}

test "the focused thumbnail shows the focused border" {
    var config = try testConfig();
    defer config.deinit();
    const subject = testSubject(.active);
    const settings = renderSettings(&config, &subject);
    try testing.expect(settings.shows_border);
    try testing.expectEqual(config.focusedBorderColor(), settings.border_color);
    try testing.expectEqual(config.thumbnail.border_width, settings.border_width);
}

test "a state's own border colour wins over the base colour" {
    var config = try testConfig();
    defer config.deinit();
    config.thumbnail.active.border_color = 0xFF112233;
    const subject = testSubject(.active);
    try testing.expectEqual(0xFF112233, renderSettings(&config, &subject).border_color);
}

test "an unfocused character's alert takes its type's border colour" {
    var config = try testConfig();
    defer config.deinit();
    var entry = testEntry("Fleet invite");
    entry.border_color_override = 0xFFFF0000;
    const notifications = testStack(entry);
    var subject = testSubject(.alert);
    subject.notifications = &notifications;
    const settings = renderSettings(&config, &subject);
    try testing.expect(settings.shows_border);
    try testing.expectEqual(0xFFFF0000, settings.border_color);
}

test "a focused character's suppressed alert keeps its active border colour" {
    var config = try testConfig();
    defer config.deinit();
    var entry = testEntry("Fleet invite");
    entry.border_color_override = 0xFFFF0000;
    entry.suppresses_when_focused = true;
    const notifications = testStack(entry);
    var subject = testSubject(.alert);
    subject.is_focused = true;
    subject.notifications = &notifications;
    try testing.expectEqual(config.focusedBorderColor(), renderSettings(&config, &subject).border_color);
    subject.border_colors = .{ .active_border_color = 0xFF00FF00 };
    try testing.expectEqual(0xFF00FF00, renderSettings(&config, &subject).border_color);
}

test "an alert without a border colour keeps the character's focused colour" {
    var config = try testConfig();
    defer config.deinit();
    const notifications = testStack(testEntry("Fleet invite"));
    var subject = testSubject(.alert);
    subject.is_focused = true;
    subject.notifications = &notifications;
    subject.border_colors = .{ .active_border_color = 0xFF00FF00 };
    try testing.expectEqual(0xFF00FF00, renderSettings(&config, &subject).border_color);
}

test "an alert's own border colour wins over the character's" {
    var config = try testConfig();
    defer config.deinit();
    var entry = testEntry("Fleet invite");
    entry.border_color_override = 0xFFFF0000;
    const notifications = testStack(entry);
    var subject = testSubject(.alert);
    subject.is_focused = true;
    subject.notifications = &notifications;
    subject.border_colors = .{ .active_border_color = 0xFF00FF00 };
    try testing.expectEqual(0xFFFF0000, renderSettings(&config, &subject).border_color);
}

test "the character's inactive border colour applies to a minimized thumbnail" {
    var config = try testConfig();
    defer config.deinit();
    config.thumbnail.show_border_when_inactive = true;
    var subject = testSubject(.minimized);
    subject.border_colors = .{ .inactive_border_color = 0xFF0000FF };
    const settings = renderSettings(&config, &subject);
    try testing.expect(settings.shows_border);
    try testing.expectEqual(0xFF0000FF, settings.border_color);
}

test "a hovered thumbnail takes the hover border over the inactive and character colours" {
    var config = try testConfig();
    defer config.deinit();
    config.thumbnail.show_border_when_hovered = true;
    config.thumbnail.hover_border_color = 0xFF123456;
    config.thumbnail.hover_border_width = 5;
    var subject = testSubject(.inactive);
    subject.border_colors = .{ .inactive_border_color = 0xFF00FF00 };
    subject.is_hovered = true;
    const settings = renderSettings(&config, &subject);
    try testing.expect(settings.shows_border);
    try testing.expectEqual(0xFF123456, settings.border_color);
    try testing.expectEqual(5, settings.border_width);
    config.thumbnail.show_border_when_hovered = false;
    try testing.expectEqual(0xFF00FF00, renderSettings(&config, &subject).border_color);
}

test "a hovered thumbnail takes the character's own hover border colour" {
    var config = try testConfig();
    defer config.deinit();
    config.thumbnail.show_border_when_hovered = true;
    config.thumbnail.hover_border_color = 0xFF123456;
    var subject = testSubject(.inactive);
    subject.border_colors = .{ .hover_border_color = 0xFF00FF00 };
    subject.is_hovered = true;
    try testing.expectEqual(0xFF00FF00, renderSettings(&config, &subject).border_color);
    subject.is_hovered = false;
    try testing.expectEqual(config.thumbnail.inactive_border_color, renderSettings(&config, &subject).border_color);
}

test "a hovered focused thumbnail keeps the focused border unless that's off" {
    var config = try testConfig();
    defer config.deinit();
    config.thumbnail.show_border_when_hovered = true;
    config.thumbnail.hover_border_color = 0xFF123456;
    var subject = testSubject(.active);
    subject.is_hovered = true;
    try testing.expectEqual(config.focusedBorderColor(), renderSettings(&config, &subject).border_color);
    config.thumbnail.show_border_when_focused = false;
    const settings = renderSettings(&config, &subject);
    try testing.expect(settings.shows_border);
    try testing.expectEqual(0xFF123456, settings.border_color);
}

test "a hovered thumbnail shows the hover border even with inactive borders off" {
    var config = try testConfig();
    defer config.deinit();
    config.thumbnail.show_border_when_hovered = true;
    var subject = testSubject(.inactive);
    subject.is_hovered = true;
    const settings = renderSettings(&config, &subject);
    try testing.expect(settings.shows_border);
    try testing.expectEqual(config.thumbnail.hover_border_color, settings.border_color);
}

test "a click-through thumbnail shows no hover border" {
    var config = try testConfig();
    defer config.deinit();
    config.thumbnail.show_border_when_hovered = true;
    config.interaction.click_through = true;
    var subject = testSubject(.inactive);
    subject.is_hovered = true;
    try testing.expect(!renderSettings(&config, &subject).shows_border);
}

test "a dragged thumbnail keeps the dragging border while hovered" {
    var config = try testConfig();
    defer config.deinit();
    config.thumbnail.show_border_when_hovered = true;
    config.thumbnail.hover_border_color = 0xFF123456;
    var subject = testSubject(.dragging);
    subject.is_hovered = true;
    try testing.expect(renderSettings(&config, &subject).border_color != 0xFF123456);
}

test "a hovered thumbnail's alert without a border of its own shows the hover border" {
    var config = try testConfig();
    defer config.deinit();
    config.thumbnail.show_border_when_hovered = true;
    config.thumbnail.hover_border_color = 0xFF123456;
    const notifications = testStack(testEntry("Fleet invite"));
    var subject = testSubject(.alert);
    subject.is_focused = false;
    subject.notifications = &notifications;
    subject.is_hovered = true;
    try testing.expectEqual(0xFF123456, renderSettings(&config, &subject).border_color);
    subject.is_focused = true;
    try testing.expectEqual(config.focusedBorderColor(), renderSettings(&config, &subject).border_color);
}

test "a hovered thumbnail's flashing alert keeps flashing" {
    var config = try testConfig();
    defer config.deinit();
    config.thumbnail.show_border_when_hovered = true;
    config.thumbnail.hover_border_color = 0xFF123456;
    var entry = testEntry("Fleet invite");
    entry.flashes_border = true;
    const notifications = testStack(entry);
    var subject = testSubject(.alert);
    subject.is_focused = false;
    subject.notifications = &notifications;
    subject.is_hovered = true;
    try testing.expect(renderSettings(&config, &subject).border_color != 0xFF123456);
}

test "a hovered thumbnail's alert keeps its alert border" {
    var config = try testConfig();
    defer config.deinit();
    config.thumbnail.show_border_when_hovered = true;
    var entry = testEntry("Fleet invite");
    entry.border_color_override = 0xFFFF0000;
    const notifications = testStack(entry);
    var subject = testSubject(.alert);
    subject.notifications = &notifications;
    subject.is_hovered = true;
    try testing.expectEqual(0xFFFF0000, renderSettings(&config, &subject).border_color);
}

test "a flashing alert hides the border in its off phase, on the focused character too" {
    var config = try testConfig();
    defer config.deinit();
    var entry = testEntry("Fleet invite");
    entry.flashes_border = true;
    const notifications = testStack(entry);
    var subject = testSubject(.alert);
    subject.notifications = &notifications;
    subject.now = .{ .ms = TEST_START.ms + 150 };
    try testing.expect(entry.isFlashOff(subject.now));
    try testing.expect(!renderSettings(&config, &subject).shows_border);
    subject.is_focused = true;
    try testing.expect(!renderSettings(&config, &subject).shows_border);
}

test "a focused character's suppressed alert doesn't flash its border" {
    var config = try testConfig();
    defer config.deinit();
    var entry = testEntry("Fleet invite");
    entry.flashes_border = true;
    entry.suppresses_when_focused = true;
    const notifications = testStack(entry);
    var subject = testSubject(.alert);
    subject.is_focused = true;
    subject.notifications = &notifications;
    subject.now = .{ .ms = TEST_START.ms + 150 };
    try testing.expect(renderSettings(&config, &subject).shows_border);
}

test "a hidden thumbnail shows no border, text, picture, exclusion or check mark" {
    var config = try testConfig();
    defer config.deinit();
    var subject = testSubject(.active);
    subject.is_shown = false;
    subject.marks = .{ .is_excluded_from_cycle = true, .is_checked = true };
    const settings = renderSettings(&config, &subject);
    try testing.expect(!settings.shows_border);
    try testing.expect(!settings.shows_text);
    try testing.expect(!settings.shows_character_name);
    try testing.expect(!settings.shows_thumbnail);
    try testing.expect(!settings.shows_exclusion_overlay);
    try testing.expect(!settings.shows_check_mark_overlay);
}

test "a character's own hideThumbnail hides its picture and text" {
    var config = try testConfig();
    defer config.deinit();
    var subject = testSubject(.inactive);
    subject.is_hidden_for_character = true;
    const settings = renderSettings(&config, &subject);
    try testing.expect(!settings.shows_thumbnail);
    try testing.expect(!settings.shows_text);
}

test "activeThumbnailHidden hides the focused picture unless the Active state overrides it" {
    var config = try testConfig();
    defer config.deinit();
    config.thumbnail.active_thumbnail_hidden = true;
    const subject = testSubject(.active);
    try testing.expect(!renderSettings(&config, &subject).shows_thumbnail);
    config.thumbnail.active.show_thumbnail = true;
    try testing.expect(renderSettings(&config, &subject).shows_thumbnail);
}

test "opacity on texts makes their backgrounds opaque and moves the alpha to the window" {
    var config = try testConfig();
    defer config.deinit();
    config.thumbnail.character_name_text.style.bg_color = 0xE6000000;
    var subject = testSubject(.inactive);
    subject.opacity = 128;
    config.thumbnail.apply_opacity_to_overlay_texts = true;
    const applied = renderSettings(&config, &subject);
    try testing.expectEqual(0xFF000000, applied.character_name_style.bg_color);
    try testing.expectEqual(128, applied.overlay_alpha);
    config.thumbnail.apply_opacity_to_overlay_texts = false;
    const unapplied = renderSettings(&config, &subject);
    try testing.expectEqual(0xE6000000, unapplied.character_name_style.bg_color);
    try testing.expectEqual(255, unapplied.overlay_alpha);
}

test "opacity on texts leaves their backgrounds alone at full opacity" {
    var config = try testConfig();
    defer config.deinit();
    config.thumbnail.character_name_text.style.bg_color = 0xE6000000;
    config.thumbnail.apply_opacity_to_overlay_texts = true;
    const subject = testSubject(.inactive);
    try testing.expectEqual(0xE6000000, renderSettings(&config, &subject).character_name_style.bg_color);
}

test "the system name shows only once one is known" {
    var config = try testConfig();
    defer config.deinit();
    config.thumbnail.system_name_text.shown = true;
    var subject = testSubject(.inactive);
    try testing.expect(!renderSettings(&config, &subject).shows_system_name);
    subject.system_name = "Jita";
    try testing.expect(renderSettings(&config, &subject).shows_system_name);
}

test "the session timer shows only for a logged-in character with the timer on" {
    var config = try testConfig();
    defer config.deinit();
    var subject = testSubject(.inactive);
    subject.session_minutes = 42;
    config.thumbnail.session_timer_text.shown = false;
    try testing.expect(!renderSettings(&config, &subject).shows_session_timer);
    config.thumbnail.session_timer_text.shown = true;
    const shown = renderSettings(&config, &subject);
    try testing.expect(shown.shows_session_timer);
    try testing.expectEqual(42, shown.session_minutes);
    subject.session_minutes = null;
    try testing.expect(!renderSettings(&config, &subject).shows_session_timer);
}

test "a change to a reading the thumbnail doesn't show isn't a redraw" {
    var config = try testConfig();
    defer config.deinit();
    const calm: ActivityStats = .{ .incoming_dps = 10, .outgoing_dps = 5, .has_dps = true };
    const hurt: ActivityStats = .{ .incoming_dps = 20, .outgoing_dps = 5, .has_dps = true };
    var first = testSubject(.inactive);
    first.stats = &calm;
    var second = testSubject(.inactive);
    second.stats = &hurt;
    config.thumbnail.combat_text.shown = false;
    try testing.expect(renderSettingsEqual(renderSettings(&config, &first), renderSettings(&config, &second)));
    config.thumbnail.combat_text.shown = true;
    try testing.expect(!renderSettingsEqual(renderSettings(&config, &first), renderSettings(&config, &second)));
    config.thumbnail.combat_text.incoming.shown = false;
    try testing.expect(renderSettingsEqual(renderSettings(&config, &first), renderSettings(&config, &second)));
}

test "the overlay gets only the readings its texts show" {
    var config = try testConfig();
    defer config.deinit();
    const stats: ActivityStats = .{
        .incoming_dps = 10,
        .outgoing_dps = 5,
        .mining_rate = 3,
        .mining_isk_rate = 900,
        .bounty_isk_rate = 70,
        .active_laser_count = 1,
        .fitted_laser_count = 2,
        .cpu_percent = 4,
        .ram_mb = 1024,
        .vram_mb = 256,
        .ping_ms = 30,
        .has_resources = true,
        .has_vram = true,
        .has_ping = true,
    };
    var subject = testSubject(.inactive);
    subject.stats = &stats;
    try testing.expectEqual(ActivityStats{}, renderSettings(&config, &subject).stats);
    const thumbnail = &config.thumbnail;
    thumbnail.combat_text.shown = true;
    thumbnail.mining_text.shown = true;
    thumbnail.bounty_text.shown = true;
    thumbnail.resources_text.shown = true;
    thumbnail.ping_text.shown = true;
    try testing.expectEqual(stats, renderSettings(&config, &subject).stats);
    thumbnail.mining_text.show_isk_rate = false;
    thumbnail.mining_text.show_lasers = false;
    thumbnail.resources_text.show_ram = false;
    thumbnail.resources_text.show_vram = false;
    const some = renderSettings(&config, &subject).stats;
    try testing.expectEqual(3, some.mining_rate);
    try testing.expectEqual(null, some.mining_isk_rate);
    try testing.expectEqual(0, some.fitted_laser_count);
    try testing.expectEqual(4, some.cpu_percent);
    try testing.expectEqual(0, some.ram_mb);
    try testing.expect(!some.has_vram);
    thumbnail.show_text = false;
    try testing.expectEqual(ActivityStats{}, renderSettings(&config, &subject).stats);
}

test "font sizes scale with the window's DPI" {
    var config = try testConfig();
    defer config.deinit();
    config.thumbnail.character_name_text.style.font_size = 12;
    var subject = testSubject(.inactive);
    subject.dpi_scale = 1.5;
    const settings = renderSettings(&config, &subject);
    try testing.expectEqual(18, settings.character_name_style.font_size);
}

test "a notification's text splits into at most three lines, with the lead coloured on the first" {
    var config = try testConfig();
    defer config.deinit();
    var entry = testEntry("one\ntwo\nthree\nfour");
    entry.text_color_override = 0x00FF00;
    entry.lead = .{ .length = 3, .color = 0xFFFF00 };
    const notifications = testStack(entry);
    var subject = testSubject(.alert);
    subject.notifications = &notifications;
    const settings = renderSettings(&config, &subject);
    try testing.expectEqual(3, settings.notification_line_count);
    const lines = settings.notification_lines[0..3];
    try testing.expectEqualStrings("one", lines[0].text);
    try testing.expectEqual(3, lines[0].lead_length);
    try testing.expectEqual(0xFFFF00, lines[0].lead_color);
    try testing.expectEqual(0, lines[1].lead_length);
    try testing.expectEqualStrings("three", lines[2].text);
    for (lines) |line| try testing.expectEqual(0x00FF00, line.color);
    try testing.expectEqual(notifications.revision, settings.notification_revision);
}

test "a focused character's suppressed notification adds no lines" {
    var config = try testConfig();
    defer config.deinit();
    var entry = testEntry("Fleet invite");
    entry.suppresses_when_focused = true;
    const notifications = testStack(entry);
    var subject = testSubject(.alert);
    subject.is_focused = true;
    subject.notifications = &notifications;
    try testing.expectEqual(0, renderSettings(&config, &subject).notification_line_count);
}

test "equal names in different buffers don't force a redraw" {
    var config = try testConfig();
    defer config.deinit();
    var buffer = "Pilot".*;
    const first_subject = testSubject(.inactive);
    var second_subject = testSubject(.inactive);
    second_subject.display_name = &buffer;
    try testing.expect(renderSettingsEqual(renderSettings(&config, &first_subject), renderSettings(&config, &second_subject)));
}

test "a change to shows_thumbnail alone is a visibility change, not a redraw" {
    var config = try testConfig();
    defer config.deinit();
    const subject = testSubject(.inactive);
    const first = renderSettings(&config, &subject);
    var second = first;
    second.shows_thumbnail = !first.shows_thumbnail;
    try testing.expect(!renderSettingsEqual(first, second));
    try testing.expect(renderSettingsOnlyVisibilityChanged(first, second));
    second.border_color +%= 1;
    try testing.expect(!renderSettingsOnlyVisibilityChanged(first, second));
}

test "groupBadgeLabel names badge groups, numbering unnamed ones from 1" {
    const json_text =
        \\{"hotkeyGroups": [
        \\  {"name": "", "characters": ["Alpha"], "showBadge": true},
        \\  {"name": "Miners", "characters": ["Alpha"], "showBadge": true},
        \\  {"name": "Hidden", "characters": ["Alpha"], "showBadge": false},
        \\  {"name": "Scouts", "characters": ["Bravo"], "showBadge": true}
        \\]}
    ;
    var config: config_mod.Config = try .buildConfigFromJson(testing.allocator, json_text, "Test");
    defer config.deinit();

    const label = try groupBadgeLabel(testing.allocator, &config, "Alpha");
    defer testing.allocator.free(label);
    try testing.expectEqualStrings("1, Miners", label);

    const none = try groupBadgeLabel(testing.allocator, &config, "Charlie");
    defer testing.allocator.free(none);
    try testing.expectEqualStrings("", none);
}
