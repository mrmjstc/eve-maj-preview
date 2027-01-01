//! The texts a thumbnail can show: which settings each one reads, what the preview writes for it, and its switch and settings on the Thumbnails tab; main thread only.
const std = @import("std");
const ui = @import("ui");
const config = @import("../../../../config.zig");
const types = @import("../../../../config/types.zig");
const thumbnail_config = @import("../../../../config/thumbnail.zig");
const activity = @import("../../../../config/activity.zig");
const stat_text = @import("../../../../activity/stat_text.zig");
const color_mod = @import("../../../../util/color.zig");
const session = @import("../../session.zig");
const bind = @import("../../bind.zig");
const position_pad = @import("../../position_pad.zig");
const style = @import("../../style.zig");
const widgets = @import("../../widgets.zig");
const chatlog = @import("../chatlog.zig");
const mining = @import("../mining.zig");
const panel_preview = @import("../panel_preview.zig");
const lang = @import("../../../../lang/lang.zig");
const window_mod = @import("../../window.zig");

pub const TextPlacement = thumbnail_config.TextPlacement;
const Button = ui.component.Button;
const Window = window_mod.Window;

/// What All Texts sets on every text.
const SHARED_FIELDS = [_][]const u8{ "font_name", "font_size", "font_weight", "bg_color", "bg_corner_radius" };
/// The text whose font and background All Texts shows.
const SHARED_SOURCE: Part = .character_name;
const UPDATE_INTERVAL: Row = .{ .number = .{ .field = "update_interval_ms", .label = "Update Interval", .unit = "s", .shows_seconds = true, .hint = "How often the number changes.", .tracks = true } };
const RATE_WINDOW: Row = .{ .number = .{ .field = "window_seconds", .label = "Averaging Window", .unit = "s", .hint = "The rate is averaged over this time.", .tracks = true } };
const PERIODS = [_][]const u8{ "Minute", "Hour" };
const NEEDS_LOGS = "Requires Log Monitoring to be enabled.";
const ALERTS_NEED_LOGS = "Without Log Monitoring, only alerts for your own actions, like Profile Switch, are shown.";

pub const CHIPS: std.EnumArray(Part, Chip) = .init(.{
    .character_name = .{
        .label = "Character Name",
        .description = "The character's name, or its display name.",
        .sample = .{ .text = SAMPLE_NAME },
        .section = .character_name_text,
        .show_field = "shown",
        .unique_field = "uses_unique_colors",
        .rows = &.{.{ .toggle = .{ .field = "uses_unique_colors", .label = "Unique Colors", .hint = "Each character's name gets its own color." } }},
    },
    .system_name = .{
        .label = "System Name",
        .description = "The system it's in. Needs Log Monitoring.",
        .sample = .{ .text = SAMPLE_SYSTEM },
        .section = .system_name_text,
        .show_field = "shown",
        .unique_field = "uses_unique_colors",
        .chatlog_notice = NEEDS_LOGS,
        .rows = &.{.{ .toggle = .{ .field = "uses_unique_colors", .label = "Unique Colors", .hint = "Each system gets its own; System Colors wins." } }},
    },
    .group_badge = .{
        .label = "Group Badge",
        .description = "The hotkey group it belongs to.",
        .sample = .{ .text = "Miners" },
        .section = .quick_group_badge_text,
        .show_field = "shown",
    },
    .session_timer = .{
        .label = "Session Timer",
        .description = "How long the client has been logged in.",
        .sample = .{ .text = "1:42:07" },
        .section = .session_timer_text,
        .show_field = "shown",
    },
    .alert = .{
        .label = "Alert",
        .description = "The newest alert. Each alert can set its own text and colors.",
        .sample = .{ .text = "Fleet Invite" },
        .section = .alert_text,
        .switch_section = .notifications,
        .show_field = "enabled",
        .chatlog_notice = ALERTS_NEED_LOGS,
    },
    .incoming_dps = .{
        .label = "Incoming DPS",
        .description = "Damage taken. Needs Log Monitoring.",
        .sample = .{ .rate = .{ .kind = .incoming_dps } },
        .section = .combat_incoming,
        .tracking_section = .combat,
        .show_field = "shown",
        .chatlog_notice = NEEDS_LOGS,
        .rows = &.{
            .{ .toggle = .{ .field = "show_prefix", .label = "Show IN: Prefix" } },
            RATE_WINDOW,
            UPDATE_INTERVAL,
        },
    },
    .outgoing_dps = .{
        .label = "Outgoing DPS",
        .description = "Damage dealt. Needs Log Monitoring.",
        .sample = .{ .rate = .{ .kind = .outgoing_dps } },
        .section = .combat_outgoing,
        .tracking_section = .combat,
        .show_field = "shown",
        .chatlog_notice = NEEDS_LOGS,
        .rows = &.{
            .{ .toggle = .{ .field = "show_prefix", .label = "Show OUT: Prefix" } },
            RATE_WINDOW,
            UPDATE_INTERVAL,
        },
    },
    .mining_rate = .{
        .label = "Mining Rate",
        .description = "What's being mined. Needs Log Monitoring.",
        .sample = .mining,
        .section = .mining_text,
        .tracking_section = .mining,
        .show_field = "shown",
        .trend_field = "show_trend",
        .chatlog_notice = NEEDS_LOGS,
        .rows = &.{
            .{ .toggle = .{ .field = "show_prefix", .label = "Show M: Prefix" } },
            .{ .toggle = .{ .field = "show_trend", .label = "Show Trend", .hint = "Climbing, steady or a laser idle." } },
            .{ .segmented = .{ .field = "m3_rate_unit", .label = "m3 Per", .options = &PERIODS, .tracks = true } },
            .{ .toggle = .{ .field = "show_isk_rate", .label = "Show ISK Rate", .link = .{ .label = "Ore Prices \u{203A}", .target = mining.PLACE } } },
            .{ .segmented = .{ .field = "isk_rate_unit", .label = "ISK Per", .options = &PERIODS, .tracks = true, .needs_field = "show_isk_rate" } },
            RATE_WINDOW,
            UPDATE_INTERVAL,
        },
    },
    .bounty_rate = .{
        .label = "Bounty Rate",
        .description = "Bounties earned. Needs Log Monitoring.",
        .sample = .{ .rate = .{ .kind = .bounty_isk, .unit_field = "isk_rate_unit" } },
        .section = .bounty_text,
        .tracking_section = .bounty,
        .show_field = "shown",
        .chatlog_notice = NEEDS_LOGS,
        .rows = &.{
            .{ .toggle = .{ .field = "show_prefix", .label = "Show ISK: Prefix" } },
            .{ .segmented = .{ .field = "isk_rate_unit", .label = "ISK Per", .options = &PERIODS, .tracks = true } },
            RATE_WINDOW,
            UPDATE_INTERVAL,
        },
    },
    .resource_usage = .{
        .label = "Resource Usage",
        .description = "What this client uses of the PC.",
        .sample = .resources,
        .section = .resources_text,
        .tracking_section = .resources,
        .show_field = "shown",
        .rows = &.{
            .{ .toggle = .{ .field = "show_cpu", .label = "Show CPU %" } },
            .{ .toggle = .{ .field = "show_ram", .label = "Show RAM" } },
            .{ .toggle = .{ .field = "show_vram", .label = "Show VRAM" } },
            UPDATE_INTERVAL,
        },
    },
    .ping = .{
        .label = "Ping",
        .description = "The client's delay to EVE's server.",
        .sample = .{ .text = "38 ms" },
        .section = .ping_text,
        .tracking_section = .ping,
        .show_field = "shown",
        .rows = &.{UPDATE_INTERVAL},
    },
});
/// The main picture's character, and the system it's in.
pub const SAMPLE_NAME = "Pilot Alpha";
pub const SAMPLE_SYSTEM = "Jita";

/// In the parts grid's order.
pub const Part = enum {
    character_name,
    system_name,
    group_badge,
    session_timer,
    alert,
    incoming_dps,
    outgoing_dps,
    mining_rate,
    bounty_rate,
    resource_usage,
    ping,
};

/// The settings struct a chip's fields live in.
pub const Section = enum { character_name_text, system_name_text, quick_group_badge_text, session_timer_text, notifications, alert_text, combat, combat_incoming, combat_outgoing, mining, mining_text, bounty, bounty_text, resources, resources_text, ping, ping_text };

/// Beside a toggle's switch, to settings it needs that are kept elsewhere.
const RowLink = struct { label: []const u8, target: widgets.Place };

/// One row of a text's settings, with its `hint` under the label; a row that `tracks` binds the chip's tracking_section.
pub const Row = union(enum) {
    toggle: struct { field: []const u8, label: []const u8, link: ?RowLink = null, hint: []const u8 = "" },
    number: struct { field: []const u8, label: []const u8, unit: []const u8, shows_seconds: bool = false, hint: []const u8 = "", tracks: bool = false },
    /// `options` names each tag in declaration order, and the row is greyed out while the chip's `needs_field` is off.
    segmented: struct { field: []const u8, label: []const u8, options: []const []const u8, tracks: bool = false, needs_field: ?[]const u8 = null },
};

/// What the stage writes for a chip.
const Sample = union(enum) {
    text: []const u8,
    /// `unit_field`, kept with rows marked `tracks`, picks its period; null for DPS.
    rate: struct { kind: stat_text.Kind, unit_field: ?[]const u8 = null },
    /// The volume, then its worth in ISK while that's shown.
    mining,
    /// A line for each of the readings shown.
    resources,
};

pub const Chip = struct {
    /// English.
    label: []const u8,
    /// English.
    description: []const u8,
    sample: Sample,
    section: Section,
    /// Where show_field and the text colour are kept, when not in `section`.
    switch_section: ?Section = null,
    /// Where rows marked `tracks` are kept, when not in `section`.
    tracking_section: ?Section = null,
    /// Its switch in the parts grid.
    show_field: []const u8,
    /// A toggle that replaces the text colour.
    unique_field: ?[]const u8 = null,
    /// A toggle that adds the trend's mark after the sample's first line.
    trend_field: ?[]const u8 = null,
    /// What its settings say while Log Monitoring is off; null for a text the logs don't drive.
    chatlog_notice: ?[]const u8 = null,
    /// Its own settings, before the place, font and background every text has.
    rows: []const Row = &.{},
};

/// What the stage needs to draw a chip, read from the edited settings.
pub const Look = struct {
    position: types.TextPosition,
    offset_x: i32,
    offset_y: i32,
    font_size: i32,
    font_weight: types.FontWeight,
    /// 0xAARRGGBB; its alpha is the thumbnail's own where texts fade with it.
    color: u32,
    /// 0xAARRGGBB; its alpha is the thumbnail's own where texts fade with it.
    background_color: u32,
    background_corner_radius: i32,
    is_shown: bool,
    shows_trend: bool,
};

/// `opacity`: the thumbnail's, which texts fade with if the settings say so.
pub fn look(window: *Window, comptime part: Part, opacity: u8) Look {
    const chip = comptime CHIPS.get(part);
    const ref = refFor(window, chip.section);
    const style_ref = styleRef(window, chip.section);
    const switch_ref = switchRef(window, chip);
    const thumbnail = &window.session.profile().target.thumbnail;
    const is_unique = if (chip.unique_field) |field| ref.get(field) else false;
    // Unique colours vary per character, so a sample stands in.
    const color: u32 = if (is_unique) style.UNIQUE_SAMPLE else switch_ref.get("color");
    const fades = thumbnail.apply_opacity_to_overlay_texts and opacity < 255;
    return .{
        .position = style_ref.get("position"),
        .offset_x = style_ref.get("offset_x"),
        .offset_y = style_ref.get("offset_y"),
        .font_size = style_ref.get("font_size"),
        .font_weight = style_ref.get("font_weight"),
        .color = color_mod.withAlpha(color, if (fades) opacity else 255),
        // A fading thumbnail's backgrounds are drawn opaque, then fade with the rest.
        .background_color = if (fades) color_mod.withAlpha(style_ref.get("bg_color"), opacity) else style_ref.get("bg_color"),
        .background_corner_radius = style_ref.get("bg_corner_radius"),
        .is_shown = thumbnail.show_text and switch_ref.get(chip.show_field),
        .shows_trend = if (chip.trend_field) |field| ref.get(field) else false,
    };
}

/// What the stage writes for `part`, made in `arena`, as its settings have a thumbnail write it.
pub fn sampleLines(window: *Window, arena: std.mem.Allocator, comptime part: Part) ![]const []const u8 {
    const chip = comptime CHIPS.get(part);
    var lines: std.ArrayList([]const u8) = .empty;
    switch (chip.sample) {
        .text => |text| try lines.append(arena, text),
        .rate => |rate| {
            const unit: ?activity.RateUnit = if (rate.unit_field) |field| refFor(window, chip.tracking_section orelse chip.section).get(field) else null;
            try lines.append(arena, try rateText(arena, rate.kind, refFor(window, chip.section).get("show_prefix"), unit));
        },
        .mining => {
            const text = refFor(window, .mining_text);
            const units = refFor(window, .mining);
            try lines.append(arena, try rateText(arena, .mining_volume, text.get("show_prefix"), units.get("m3_rate_unit")));
            if (text.get("show_isk_rate")) try lines.append(arena, try rateText(arena, .mining_isk, false, units.get("isk_rate_unit")));
        },
        .resources => {
            const text = refFor(window, .resources_text);
            if (text.get("show_cpu")) try lines.append(arena, "CPU: 12%");
            if (text.get("show_ram")) try lines.append(arena, "RAM: 1843MB");
            if (text.get("show_vram")) try lines.append(arena, "VRAM: 612MB");
        },
    }
    return lines.items;
}

/// Saves a place picked on the pad or by dragging; the offsets are already clamped to the field's range.
pub fn place(window: *Window, comptime part: Part, placement: TextPlacement) void {
    styleRef(window, CHIPS.get(part).section).setFields(.{ .position = placement.position, .offset_x = placement.offset_x, .offset_y = placement.offset_y });
}

/// [min, max] of a chip's offset settings, in real pixels.
pub fn offsetRange(comptime part: Part) [2]f32 {
    return (comptime bind.rangeOf(StyleType(CHIPS.get(part).section), "offset_x")).?;
}

/// A chip's on switch; `ref_index` keys it apart from the same switch drawn elsewhere.
pub fn showSwitch(window: *Window, context: *ui.Frame, comptime part: Part, ref_index: usize) !void {
    const chip = comptime CHIPS.get(part);
    var switch_ref = switchRef(window, chip);
    switch_ref.index = ref_index;
    try window.bind.switchBox(context, switch_ref, chip.show_field);
}

/// The one setting of a text that Simple Mode offers.
pub fn showSimpleSettings(window: *Window, context: *ui.Frame, comptime part: Part, ref_index: usize) !void {
    const chip = comptime CHIPS.get(part);
    if (chip.unique_field == null) return;
    var ref = refFor(window, chip.section);
    ref.index = ref_index;
    const toggle = chip.rows[0].toggle;
    window.widgets.describeRow(toggle.hint);
    try window.bind.toggle(context, ref, toggle.field, toggle.label);
}

/// A chip's own settings, then the place, font and background every text has; `ref_index` keys them apart from the same settings elsewhere.
pub fn showSettings(window: *Window, context: *ui.Frame, comptime part: Part, ref_index: usize) !void {
    const chip = comptime CHIPS.get(part);
    var ref = refFor(window, chip.section);
    ref.index = ref_index;
    var tracking_ref = refFor(window, chip.tracking_section orelse chip.section);
    tracking_ref.index = ref_index;
    if (chip.chatlog_notice) |notice| {
        if (!window.session.global().target.chatlog.enabled) try window.widgets.noticeWithButton(context, .str("knots.chip.chatlog:" ++ chip.label), notice, "Go to Log Monitoring", chatlog.PLACE);
    }
    inline for (chip.rows) |row| {
        switch (row) {
            .toggle => |toggle| {
                if (toggle.hint.len > 0) window.widgets.describeRow(toggle.hint);
                if (toggle.link) |link| {
                    if (try window.bind.toggleWithLink(context, ref, toggle.field, toggle.label, link.label)) window.widgets.requestPlace(context, link.target);
                } else {
                    try window.bind.toggle(context, ref, toggle.field, toggle.label);
                }
            },
            .number => |number| {
                if (number.hint.len > 0) window.widgets.describeRow(number.hint);
                try window.bind.number(context, if (comptime number.tracks) tracking_ref else ref, number.field, number.label, .{ .unit = number.unit, .shows_seconds = number.shows_seconds });
            },
            .segmented => |segmented| {
                const group: ?widgets.Group = if (segmented.needs_field) |field| try widgets.openGroup(context, .str("knots.chip.group:" ++ chip.label ++ ":" ++ segmented.field), ref.get(field)) else null;
                try window.bind.segmented(context, if (comptime segmented.tracks) tracking_ref else ref, segmented.field, segmented.label, segmented.options);
                if (group) |opened| try opened.close(context);
            },
        }
    }
    try styleRows(window, context, part, ref_index);
}

/// The font and background of every text at once; a change reaches them all, one setting at a time.
pub fn showSharedSettings(window: *Window, context: *ui.Frame, ref_index: usize) !void {
    var style_ref = styleRef(window, CHIPS.get(SHARED_SOURCE).section);
    style_ref.index = ref_index;
    if (hasOwnStyles(window)) {
        window.widgets.describeRow("Shown here are Character Name's.");
        const row = try window.widgets.openBinding(context, .str("knots.chips.differ"), "Some Texts Differ");
        if ((try context.interact(Button{ .key = .str("knots.chips.differ.button"), .label = lang.text("Make All Match"), .style = &style.plain_button })).clicked) {
            inline for (SHARED_FIELDS) |field| copyToOthers(window, field);
        }
        try row.close(context);
    }
    const style_before = style_ref.target.*;
    try fontRows(window, context, style_ref);
    inline for (SHARED_FIELDS) |field| {
        // An edited string is a new copy, so comparing slices without their text is enough.
        if (!std.meta.eql(@field(style_before, field), style_ref.get(field))) copyToOthers(window, field);
    }
}

/// The place, colour, font and background, in the same order whichever text is picked.
fn styleRows(window: *Window, context: *ui.Frame, comptime part: Part, ref_index: usize) !void {
    const chip = comptime CHIPS.get(part);
    var style_ref = styleRef(window, chip.section);
    style_ref.index = ref_index;
    var switch_ref = switchRef(window, chip);
    switch_ref.index = ref_index;

    window.widgets.describeRow("Or drag it on the preview.");
    const position_row = try window.widgets.openBinding(context, .str("knots.chip.position:" ++ chip.label), "Position");
    if (try position_pad.show(&window.widgets, context, .str("knots.chip.pad:" ++ chip.label), style_ref.get("position"))) |picked| place(window, part, thumbnail_config.inset(.{ .position = picked }));
    try position_row.close(context);

    if (chip.unique_field != null) window.widgets.describeRow("Used while unique colors are off.");
    const is_color_used = if (chip.unique_field) |field| !refFor(window, chip.section).get(field) else true;
    const color_group = try widgets.openGroup(context, .str("knots.chip.color_group:" ++ chip.label), is_color_used);
    try window.bind.rgb(context, switch_ref, "color", "Text Color");
    try color_group.close(context);
    try fontRows(window, context, style_ref);
}

/// `style_ref`: a Ref to any text's style.
fn fontRows(window: *Window, context: *ui.Frame, style_ref: anytype) !void {
    try window.bind.fontRow(context, style_ref, "font_name", "font_size", "font_weight", true);
    window.widgets.describeRow("0% hides it.");
    try window.bind.rgbAlpha(context, style_ref, "bg_color", "Background");
    window.widgets.describeRow("Corners on the thumbnail's edge stay square.");
    try window.bind.number(context, style_ref, "bg_corner_radius", "Corner Radius", .{ .unit = "px" });
}

fn rateText(arena: std.mem.Allocator, kind: stat_text.Kind, has_prefix: bool, unit: ?activity.RateUnit) ![]const u8 {
    var text: std.Io.Writer.Allocating = .init(arena);
    stat_text.write(&text.writer, .{ .kind = kind, .value = panel_preview.sampleRate(kind, unit), .has_prefix = has_prefix, .unit = unit });
    return text.written();
}

fn SectionType(comptime section: Section) type {
    return switch (section) {
        .character_name_text => config.CharacterNameText,
        .system_name_text => config.SystemNameText,
        .quick_group_badge_text => config.QuickGroupBadgeText,
        .session_timer_text => config.SessionTimerText,
        .notifications => config.Notifications,
        .alert_text => config.AlertText,
        .combat => config.Combat,
        .combat_incoming => @FieldType(config.CombatText, "incoming"),
        .combat_outgoing => @FieldType(config.CombatText, "outgoing"),
        .mining => config.Mining,
        .mining_text => config.MiningText,
        .bounty => config.Bounty,
        .bounty_text => config.BountyText,
        .resources => config.Resources,
        .resources_text => config.ResourcesText,
        .ping => config.Ping,
        .ping_text => config.PingText,
    };
}

fn refFor(window: *Window, comptime section: Section) session.Ref(SectionType(section)) {
    const profile = window.session.profile();
    return switch (section) {
        .character_name_text => profile.child("thumbnail").child("character_name_text"),
        .system_name_text => profile.child("thumbnail").child("system_name_text"),
        .quick_group_badge_text => profile.child("thumbnail").child("quick_group_badge_text"),
        .session_timer_text => profile.child("thumbnail").child("session_timer_text"),
        .notifications => profile.child("notifications"),
        .alert_text => profile.child("thumbnail").child("alert_text"),
        .combat => profile.child("combat"),
        .combat_incoming => profile.child("thumbnail").child("combat_text").child("incoming"),
        .combat_outgoing => profile.child("thumbnail").child("combat_text").child("outgoing"),
        .mining => profile.child("mining"),
        .mining_text => profile.child("thumbnail").child("mining_text"),
        .bounty => profile.child("bounty"),
        .bounty_text => profile.child("thumbnail").child("bounty_text"),
        .resources => profile.child("resources"),
        .resources_text => profile.child("thumbnail").child("resources_text"),
        .ping => profile.child("ping"),
        .ping_text => profile.child("thumbnail").child("ping_text"),
    };
}

fn StyleType(comptime section: Section) type {
    return @FieldType(SectionType(section), "style");
}

fn styleRef(window: *Window, comptime section: Section) session.Ref(StyleType(section)) {
    return refFor(window, section).child("style");
}

fn switchRef(window: *Window, comptime chip: Chip) session.Ref(SectionType(chip.switch_section orelse chip.section)) {
    return refFor(window, chip.switch_section orelse chip.section);
}

/// Whether any text's font or background isn't the one All Texts shows.
fn hasOwnStyles(window: *Window) bool {
    const source = styleRef(window, CHIPS.get(SHARED_SOURCE).section);
    inline for (comptime std.enums.values(Part)) |part| {
        const other = styleRef(window, CHIPS.get(part).section);
        if (!std.mem.eql(u8, source.get("font_name"), other.get("font_name"))) return true;
        inline for (SHARED_FIELDS) |field| {
            if (comptime std.mem.eql(u8, field, "font_name")) continue;
            if (source.get(field) != other.get(field)) return true;
        }
    }
    return false;
}

fn copyToOthers(window: *Window, comptime field: []const u8) void {
    const source = styleRef(window, CHIPS.get(SHARED_SOURCE).section);
    inline for (comptime std.enums.values(Part)) |part| {
        if (part != SHARED_SOURCE) styleRef(window, CHIPS.get(part).section).set(field, source.get(field));
    }
}
