//! The texts a thumbnail can show, as placed on the Text Overlays preview: which settings each one reads, and its switch and settings beside the parts list; main thread only.
const std = @import("std");
const ui = @import("ui");
const config = @import("../../../../config.zig");
const types = @import("../../../../config/types.zig");
const session = @import("../../session.zig");
const bind = @import("../../bind.zig");
const style = @import("../../style.zig");
const widgets = @import("../../widgets.zig");
const panel_preview = @import("../panel_preview.zig");
const lang = @import("../../../../lang/lang.zig");
const window_mod = @import("../../window.zig");

const Window = window_mod.Window;

/// Every text ends with these, so they sit in one place whichever text is selected.
const STYLE_ROWS = [_]Row{ .sync, .font, .background };
/// What Same for All Texts copies from the style being edited.
const SYNCED_FIELDS = [_][]const u8{ "font_name", "font_size", "font_weight", "bg_color", "bg_corner_radius" };
const WINDOW_HINT = "The rate is averaged over this time.";
const UPDATE_INTERVAL: Row = .{ .number = .{ .field = "update_interval_ms", .label = "Update Interval", .unit = "s", .shows_seconds = true, .hint = "How often the number changes.", .tracks = true } };
const RATE_WINDOW: Row = .{ .number = .{ .field = "window_seconds", .label = "Averaging Window", .unit = "s", .hint = WINDOW_HINT, .tracks = true } };
const NEEDS_LOGS = "Requires Log Monitoring to be enabled.";
const ALERTS_NEED_LOGS = "Without Log Monitoring, only alerts for your own actions, like Profile Switch, are shown.";

pub const CHIPS: std.EnumArray(Part, Chip) = .init(.{
    .character_name = .{
        .label = "Character Name",
        .sample = "Pilot Alpha",
        .section = .character_name_text,
        .show_field = "shown",
        .unique_field = "uses_unique_colors",
        .rows = &([_]Row{
            .{
                .toggle = .{
                    .field = "uses_unique_colors",
                    .label = "Unique Colors",
                    .disables_color = true,
                    .hint = "Each character's name gets its own color.",
                },
            },
        } ++ STYLE_ROWS),
    },
    .system_name = .{
        .label = "System Name",
        .sample = "Jita",
        .section = .system_name_text,
        .show_field = "shown",
        .unique_field = "uses_unique_colors",
        .chatlog_notice = NEEDS_LOGS,
        .rows = &([_]Row{
            .{
                .toggle = .{
                    .field = "uses_unique_colors",
                    .label = "Unique Colors",
                    .disables_color = true,
                    .hint = "Each system gets its own color; System Colors overrides it.",
                },
            },
        } ++ STYLE_ROWS),
    },
    .group_badge = .{
        .label = "Group Badge",
        .sample = "Miners",
        .section = .quick_group_badge_text,
        .show_field = "shown",
        .rows = &STYLE_ROWS,
    },
    .session_timer = .{
        .label = "Session Timer",
        .sample = "1:42:07",
        .section = .session_timer_text,
        .show_field = "shown",
        .rows = &STYLE_ROWS,
    },
    .alert = .{
        .label = "Alert",
        .sample = "Fleet Invite",
        .section = .alert_text,
        .switch_section = .notifications,
        .show_field = "enabled",
        .chatlog_notice = ALERTS_NEED_LOGS,
        .rows = &STYLE_ROWS,
    },
    .incoming_dps = .{
        .label = "Incoming DPS",
        .sample = "412",
        .prefix = "IN: ",
        .section = .combat_incoming,
        .tracking_section = .combat,
        .show_field = "shown",
        .enabled_section = .combat_text,
        .enabled_field = "shown",
        .chatlog_notice = NEEDS_LOGS,
        .rows = &([_]Row{
            .{ .toggle = .{ .field = "shown", .label = "Enable Combat Overlays", .section = .combat_text, .hint = "Turns on both incoming and outgoing damage." } },
            .{ .toggle = .{ .field = "show_prefix", .label = "Show IN: Prefix", .hint = "Puts IN: before the number so it's easy to tell apart." } },
            RATE_WINDOW,
            UPDATE_INTERVAL,
            .{ .text = .{
                .field = "damage_alert_excluded_weapons",
                .label = "Exclude Weapons",
                .placeholder = "e.g. Smartbomb, Warp Scrambler",
                .hint = "Weapon names to ignore, separated by commas. Stops only the Taking Damage and Attacked by Player alerts; the damage still counts.",
                .tracks = true,
            } },
        } ++ STYLE_ROWS),
    },
    .outgoing_dps = .{
        .label = "Outgoing DPS",
        .sample = "980",
        .prefix = "OUT: ",
        .section = .combat_outgoing,
        .tracking_section = .combat,
        .show_field = "shown",
        .enabled_section = .combat_text,
        .enabled_field = "shown",
        .chatlog_notice = NEEDS_LOGS,
        .rows = &([_]Row{
            .{ .toggle = .{ .field = "shown", .label = "Enable Combat Overlays", .section = .combat_text, .hint = "Turns on both incoming and outgoing damage." } },
            .{ .toggle = .{ .field = "show_prefix", .label = "Show OUT: Prefix", .hint = "Puts OUT: before the number so it's easy to tell apart." } },
            RATE_WINDOW,
            UPDATE_INTERVAL,
        } ++ STYLE_ROWS),
    },
    .mining_rate = .{
        .label = "Mining Rate",
        .sample = "1,284 m3/hr",
        .prefix = "M: ",
        .section = .mining_text,
        .tracking_section = .mining,
        .show_field = "shown",
        .sub_gate_field = "show_isk_rate",
        .trend_field = "show_trend",
        .chatlog_notice = NEEDS_LOGS,
        .rows = &([_]Row{
            .{ .toggle = .{ .field = "show_prefix", .label = "Show M: Prefix", .hint = "Puts M: before the rate so it's easy to tell apart." } },
            .{ .toggle = .{ .field = "show_trend", .label = "Show Trend", .hint = "A green up arrow while the rate climbs, a green = while it's steady, and a red down arrow while a laser is idle." } },
            RATE_WINDOW,
            UPDATE_INTERVAL,
            .{ .segmented = .{ .field = "m3_rate_unit", .label = "m3 Per", .options = &.{ "Minute", "Hour" }, .hint = "Shows m3 mined per minute or per hour.", .tracks = true } },
            .{ .toggle = .{ .field = "show_isk_rate", .label = "Show ISK Rate", .hint = "Uses the Mining tab's ore prices; fetch or enter them first." } },
            .{ .segmented = .{ .field = "isk_rate_unit", .label = "ISK Per", .options = &.{ "Minute", "Hour" }, .hint = "Shows ISK earned per minute or per hour.", .tracks = true } },
        } ++ STYLE_ROWS),
    },
    .bounty_rate = .{
        .label = "Bounty Rate",
        .sample = "38.2m ISK/hr",
        .prefix = "ISK: ",
        .section = .bounty_text,
        .tracking_section = .bounty,
        .show_field = "shown",
        .chatlog_notice = NEEDS_LOGS,
        .rows = &([_]Row{
            .{ .toggle = .{ .field = "show_prefix", .label = "Show ISK: Prefix", .hint = "Puts ISK: before the rate so it's easy to tell apart." } },
            RATE_WINDOW,
            UPDATE_INTERVAL,
            .{
                .segmented = .{
                    .field = "isk_rate_unit",
                    .label = "ISK Per",
                    .options = &.{ "Minute", "Hour" },
                    .hint = "Shows ISK earned per minute or per hour.",
                    .tracks = true,
                },
            },
        } ++ STYLE_ROWS),
    },
    .resource_usage = .{
        .label = "Resource Usage",
        .sample = "CPU 12% 1.8G",
        .section = .resources_text,
        .tracking_section = .resources,
        .show_field = "shown",
        .rows = &([_]Row{
            .{ .toggle = .{ .field = "show_cpu", .label = "Show CPU %", .hint = "Just that client's share, not the whole PC's." } },
            .{ .toggle = .{ .field = "show_ram", .label = "Show RAM", .hint = "Just that client's memory, not the whole PC's." } },
            .{ .toggle = .{ .field = "show_vram", .label = "Show VRAM", .hint = "Just that client's video memory, not the whole graphics card's." } },
            UPDATE_INTERVAL,
        } ++ STYLE_ROWS),
    },
    .ping = .{
        .label = "Ping",
        .sample = "38 ms",
        .section = .ping_text,
        .tracking_section = .ping,
        .show_field = "shown",
        .rows = &([_]Row{
            UPDATE_INTERVAL,
        } ++ STYLE_ROWS),
    },
});

/// The preview's parts, in the parts list's order.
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

    /// Where the parts list starts a new group: Alerts, Rates, then the client's own.
    pub fn startsGroup(self: Part) bool {
        return switch (self) {
            .alert, .incoming_dps, .resource_usage => true,
            .character_name, .system_name, .group_badge, .session_timer, .outgoing_dps, .mining_rate, .bounty_rate, .ping => false,
        };
    }
};

/// The settings struct a chip's fields live in.
pub const Section = enum { character_name_text, system_name_text, quick_group_badge_text, session_timer_text, notifications, alert_text, combat, combat_text, combat_incoming, combat_outgoing, mining, mining_text, bounty, bounty_text, resources, resources_text, ping, ping_text };

/// One row of a text's settings; a `hint` is a tooltip on the label, and a row that `tracks` binds the chip's tracking_section.
pub const Row = union(enum) {
    /// A setting of the chip's section, or of `section` when given; `disables_color` greys out the colour row while it's on.
    toggle: struct { field: []const u8, label: []const u8, section: ?Section = null, disables_color: bool = false, hint: ?[]const u8 = null },
    number: struct { field: []const u8, label: []const u8, unit: []const u8, shows_seconds: bool = false, hint: ?[]const u8 = null, tracks: bool = false },
    /// `options` names each tag in declaration order.
    segmented: struct { field: []const u8, label: []const u8, options: []const []const u8, hint: ?[]const u8 = null, tracks: bool = false },
    text: struct { field: []const u8, label: []const u8, placeholder: []const u8, hint: ?[]const u8 = null, tracks: bool = false },
    /// Same for All Texts, which copies font and background changes to every text.
    sync,
    /// Name, size and weight on a row, then text colour.
    font,
    /// Opacity and colour on one row, then corner radius.
    background,
};

pub const Chip = struct {
    label: []const u8,
    /// What the stage draws for it.
    sample: []const u8,
    /// Put before `sample` while the section's show_prefix is on.
    prefix: ?[]const u8 = null,
    section: Section,
    /// Where show_field and the text colour are kept, when not in `section`.
    switch_section: ?Section = null,
    /// Where rows marked `tracks` are kept, when not in `section`.
    tracking_section: ?Section = null,
    /// Its switch in the parts list.
    show_field: []const u8,
    /// Where enabled_field is kept, when not in `section`.
    enabled_section: ?Section = null,
    /// A master switch, e.g. combat_text's `shown`, which has to be on too.
    enabled_field: ?[]const u8 = null,
    unique_field: ?[]const u8 = null,
    /// A toggle that dims the rows after it, up to STYLE_ROWS, while it's off.
    sub_gate_field: ?[]const u8 = null,
    /// A toggle that adds the trend's mark after the sample.
    trend_field: ?[]const u8 = null,
    /// What its settings say while Log Monitoring is off; null for a text the logs don't drive.
    chatlog_notice: ?[]const u8 = null,
    rows: []const Row,
};

/// What the stage needs to draw a chip, read from the edited settings.
pub const Look = struct {
    position: types.TextPosition,
    offset_x: i32,
    offset_y: i32,
    font_size: i32,
    font_weight: types.FontWeight,
    color: u32,
    background_color: u32,
    background_corner_radius: i32,
    /// The switch that has to be turned on for it to show, in English; null while it's shown.
    off_switch: ?[]const u8,
    shows_prefix: bool,
    shows_trend: bool,
};

/// Kept from one opening of the window to the next.
pub const Kept = struct {
    /// Same for All Texts; not saved.
    should_sync_styling: bool = true,
};

comptime {
    for (CHIPS.values) |chip| {
        const tail = chip.rows[chip.rows.len - STYLE_ROWS.len ..];
        for (tail, STYLE_ROWS) |row, style_row| {
            const Tag = @typeInfo(Row).@"union".tag_type.?;
            if (@as(Tag, row) != @as(Tag, style_row)) @compileError(chip.label ++ " doesn't end with STYLE_ROWS");
        }
    }
}

pub fn look(window: *Window, comptime part: Part) Look {
    const chip = comptime CHIPS.get(part);
    const ref = refFor(window, chip.section);
    const style_ref = styleRef(window, chip.section);
    const switch_ref = switchRef(window, chip);
    const thumbnail = &window.session.profile().target.thumbnail;
    const is_unique = if (chip.unique_field) |field| ref.get(field) else false;
    const is_enabled = if (chip.enabled_field) |field| refFor(window, chip.enabled_section orelse chip.section).get(field) else true;
    const enabled_label: ?[]const u8 = comptime if (chip.enabled_field) |field| toggleLabel(chip, field) else null;
    const off_switch: ?[]const u8 = if (!thumbnail.show_text)
        "Enable Text Overlays"
    else if (!is_enabled)
        enabled_label
    else if (!switch_ref.get(chip.show_field))
        chip.label
    else
        null;
    return .{
        .position = style_ref.get("position"),
        .offset_x = style_ref.get("offset_x"),
        .offset_y = style_ref.get("offset_y"),
        .font_size = style_ref.get("font_size"),
        .font_weight = style_ref.get("font_weight"),
        // Unique colours vary per character, so a sample stands in.
        .color = if (is_unique) style.UNIQUE_SAMPLE else switch_ref.get("color"),
        .background_color = style_ref.get("bg_color"),
        .background_corner_radius = style_ref.get("bg_corner_radius"),
        .off_switch = off_switch,
        .shows_prefix = if (chip.prefix != null) ref.get("show_prefix") else false,
        .shows_trend = if (chip.trend_field) |field| ref.get(field) else false,
    };
}

/// What hovering a chip on the stage says, made in `arena`.
pub fn tipText(arena: std.mem.Allocator, off_switch: ?[]const u8) ![]const u8 {
    const how = lang.text("Drag to move, or click to edit.");
    const name = off_switch orelse return how;
    const off = try lang.format(arena, "Off: turn on {name}.", .{ .name = lang.text(name) });
    return std.mem.join(arena, " ", &.{ off, how });
}

/// Saves a drag's result; `offset_x`/`offset_y` are already clamped to the field's range.
pub fn place(window: *Window, comptime part: Part, position: types.TextPosition, offset_x: i32, offset_y: i32) void {
    const style_ref = styleRef(window, CHIPS.get(part).section);
    style_ref.set("position", position);
    style_ref.set("offset_x", offset_x);
    style_ref.set("offset_y", offset_y);
}

/// [min, max] of a chip's offset settings, in real pixels.
pub fn offsetRange(comptime part: Part) [2]f32 {
    return (comptime bind.rangeOf(StyleType(CHIPS.get(part).section), "offset_x")).?;
}

/// A chip's on switch, for its row in the parts list.
pub fn showSwitch(window: *Window, context: *ui.Frame, comptime part: Part) !void {
    const chip = comptime CHIPS.get(part);
    var switch_ref = switchRef(window, chip);
    switch_ref.index = panel_preview.INSPECTOR_INDEX;
    try window.bind.toggle(context, switch_ref, chip.show_field, "");
}

/// Adds every text's own settings to the settings search, since only the selected one's are drawn.
pub fn captureSettings(window: *Window) void {
    for (std.enums.values(Part)) |part| {
        for (CHIPS.get(part).rows) |row| switch (row) {
            .sync, .font, .background => {},
            inline else => |setting| {
                window.search.captureText(lang.text(setting.label));
                if (setting.hint) |hint| window.search.captureText(lang.text(hint));
            },
        };
    }
}

/// A chip's settings beside the parts list: its notice, then its rows.
pub fn showSettings(window: *Window, context: *ui.Frame, comptime part: Part) !void {
    const chip = comptime CHIPS.get(part);
    var ref = refFor(window, chip.section);
    ref.index = panel_preview.INSPECTOR_INDEX;
    var style_ref = styleRef(window, chip.section);
    style_ref.index = panel_preview.INSPECTOR_INDEX;
    var switch_ref = switchRef(window, chip);
    switch_ref.index = panel_preview.INSPECTOR_INDEX;
    var tracking_ref = refFor(window, chip.tracking_section orelse chip.section);
    tracking_ref.index = panel_preview.INSPECTOR_INDEX;
    window.widgets.restartRows();
    if (chip.chatlog_notice) |notice| {
        if (!window.session.global().target.chatlog.enabled) try window.widgets.notice(context, .str("knots.chip.chatlog:" ++ chip.label), notice);
    }

    const style_before = style_ref.target.*;

    var is_color_disabled = false;
    // The rows after the chip's sub-gate wait on it, up to the style rows.
    var gate: ?widgets.Group = null;
    inline for (chip.rows) |row| {
        switch (row) {
            .toggle => |toggle| {
                var toggle_ref = refFor(window, toggle.section orelse chip.section);
                toggle_ref.index = panel_preview.INSPECTOR_INDEX;
                try window.bind.toggle(context, toggle_ref, toggle.field, toggle.label);
                if (toggle.hint) |hint| try window.widgets.hintText(context, .str("knots.chip.hint:" ++ chip.label ++ ":" ++ toggle.field), hint);
                if (toggle.disables_color and toggle_ref.get(toggle.field)) is_color_disabled = true;
                if (comptime isSubGate(chip, toggle.field)) gate = try window.widgets.openGroup(context, .str("knots.chip.gate:" ++ chip.label), toggle_ref.get(toggle.field));
            },
            .number => |number| {
                try window.bind.number(context, if (comptime number.tracks) tracking_ref else ref, number.field, number.label, .{
                    .unit = number.unit,
                    .shows_seconds = number.shows_seconds,
                });
                if (number.hint) |hint| try window.widgets.hintText(context, .str("knots.chip.hint:" ++ chip.label ++ ":" ++ number.field), hint);
            },
            .segmented => |segmented| {
                try window.bind.segmented(context, if (comptime segmented.tracks) tracking_ref else ref, segmented.field, segmented.label, segmented.options);
                if (segmented.hint) |hint| try window.widgets.hintText(context, .str("knots.chip.hint:" ++ chip.label ++ ":" ++ segmented.field), hint);
            },
            .text => |text| {
                try window.bind.text(context, if (comptime text.tracks) tracking_ref else ref, text.field, text.label, text.placeholder);
                if (text.hint) |hint| try window.widgets.hintText(context, .str("knots.chip.hint:" ++ chip.label ++ ":" ++ text.field), hint);
            },
            .sync => {
                // The style rows apply whether or not the sub-gate is on.
                if (gate) |group| try group.close(context);
                gate = null;
                if (try window.widgets.checkbox(context, .str("knots.chip.sync:" ++ chip.label), "Same for All Texts", &window.kept.chips.should_sync_styling)) {
                    if (window.kept.chips.should_sync_styling) copyStyleToOthers(window, part);
                }
                try window.widgets.hintText(context, .str("knots.chip.sync.hint:" ++ chip.label), "Changing one text's font or background changes them all.");
            },
            .font => {
                const font = try window.widgets.openWrappingBinding(context, .str("knots.chip.font:" ++ chip.label), "Font");
                try window.bind.fontBoxes(context, style_ref, "font_name", "font_size", "font_weight");
                try font.close(context);
                const color_row = try window.widgets.openBinding(context, .str("knots.chip.color:" ++ chip.label), "Text Color");
                const color_group = try widgets.openInlineGroup(context, .str("knots.chip.color_group:" ++ chip.label), !is_color_disabled);
                try window.bind.rgbBox(context, switch_ref, "color");
                try color_group.close(context);
                try color_row.close(context);
                if (chip.unique_field != null) try window.widgets.hintText(context, .str("knots.chip.hint:" ++ chip.label ++ ":color"), "Used while unique colors are off.");
            },
            .background => {
                try window.bind.rgbAlpha(context, style_ref, "bg_color", "Background");
                try window.widgets.hintText(context, .str("knots.chip.hint:" ++ chip.label ++ ":background"), "A box behind the text, so it reads on busy scenes; 0% hides it.");
                try window.bind.number(context, style_ref, "bg_corner_radius", "Corner Radius", .{ .unit = "px" });
                try window.widgets.hintText(context, .str("knots.chip.hint:" ++ chip.label ++ ":bg_corner_radius"), "Corners touching the thumbnail's edges stay square.");
            },
        }
    }
    if (gate) |group| try group.close(context);

    // An edited string is a new copy, so comparing slices without their text is enough.
    const is_restyled = inline for (SYNCED_FIELDS) |field| {
        if (!std.meta.eql(@field(style_before, field), style_ref.get(field))) break true;
    } else false;
    if (window.kept.chips.should_sync_styling and is_restyled) copyStyleToOthers(window, part);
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
        .combat_text => config.CombatText,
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
        .combat_text => profile.child("thumbnail").child("combat_text"),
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

fn copyStyleToOthers(window: *Window, comptime source: Part) void {
    const from = styleRef(window, CHIPS.get(source).section);
    inline for (comptime std.enums.values(Part)) |part| {
        if (part != source) {
            const to = styleRef(window, CHIPS.get(part).section);
            inline for (SYNCED_FIELDS) |field| to.set(field, from.get(field));
        }
    }
}

/// The label of the chip's toggle for `field`.
fn toggleLabel(comptime chip: Chip, comptime field: []const u8) []const u8 {
    for (chip.rows) |row| switch (row) {
        .toggle => |toggle| if (std.mem.eql(u8, toggle.field, field)) return toggle.label,
        .number, .segmented, .text, .sync, .font, .background => {},
    };
    @compileError(chip.label ++ " has no toggle for " ++ field);
}

fn isSubGate(comptime chip: Chip, comptime field: []const u8) bool {
    const sub_gate_field = chip.sub_gate_field orelse return false;
    return std.mem.eql(u8, field, sub_gate_field);
}
