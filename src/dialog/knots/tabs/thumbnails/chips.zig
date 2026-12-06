//! The texts a thumbnail can show, as placed on the Text Overlays preview: which settings each one reads, and its switch and settings under the preview; main thread only.
const std = @import("std");
const ui = @import("ui");
const config = @import("../../../../config.zig");
const types = @import("../../../../config/types.zig");
const session = @import("../../session.zig");
const bind = @import("../../bind.zig");
const style = @import("../../style.zig");
const widgets = @import("../../widgets.zig");
const overlay_text = @import("../overlay_text.zig");
const lang = @import("../../../../lang/lang.zig");
const window_mod = @import("../../window.zig");

const Fields = overlay_text.Fields;
const Window = window_mod.Window;

const STYLE_ROWS = [_]Row{ .sync, .font, .background };
const WINDOW_HINT = "The rate is averaged over this time.";
const UPDATE_INTERVAL: Row = .{ .number = .{ .field = "update_interval_ms", .label = "Update Interval", .unit = "s", .shows_seconds = true, .hint = "How often the number changes.", .tracks = true } };
const RATE_WINDOW: Row = .{ .number = .{ .field = "window_seconds", .label = "Averaging Window", .unit = "s", .hint = WINDOW_HINT, .tracks = true } };
const NEEDS_LOGS = "Requires Log Monitoring to be enabled.";
const ALERTS_NEED_LOGS = "Without Log Monitoring, only alerts for your own actions, like Profile Switch, are shown.";

/// In Part's order.
pub const CHIPS = [_]Chip{
    .{
        .label = "Character Name",
        .sample = "Pilot Alpha",
        .section = .thumbnail,
        .fields = .camelCase("characterName"),
        .show_field = "showCharacterName",
        .needs_show_text = true,
        .unique_field = "useUniqueCharacterNameColors",
        .rows = &([_]Row{
            .sync,
            .{
                .toggle = .{
                    .field = "useUniqueCharacterNameColors",
                    .label = "Unique Colors",
                    .disables_color = true,
                    .hint = "Each character's name gets its own color.",
                },
            },
            .font,
            .background,
        }),
    },
    .{
        .label = "System Name",
        .sample = "Jita",
        .section = .thumbnail,
        .fields = .camelCase("systemName"),
        .show_field = "showSystemName",
        .needs_show_text = true,
        .unique_field = "useUniqueSystemColors",
        .sub_gate_field = "showSystemConnections",
        .chatlog_notice = NEEDS_LOGS,
        .rows = &([_]Row{
            .sync,
            .{
                .toggle = .{
                    .field = "useUniqueSystemColors",
                    .label = "Unique Colors",
                    .disables_color = true,
                    .hint = "Each system gets its own color; System Colors overrides it.",
                },
            },
            .font,
            .background,
            .{ .toggle = .{ .field = "showSystemConnections", .label = "Show Connections", .hint = "Replaces the name with a small map of the system and those a few gates out." } },
            .{ .number = .{ .field = "systemConnectionJumps", .label = "Connection Jumps", .unit = "jumps", .singular_unit = "jump", .hint = "How many gates out the map reaches; it stops at the region's edge." } },
            .{ .number = .{ .field = "systemConnectionMapWidth", .label = "Map Width", .unit = "px", .hint = "Names that don't fit are left out, so a bigger map shows more." } },
            .{ .number = .{ .field = "systemConnectionMapHeight", .label = "Map Height", .unit = "px" } },
            .{ .toggle = .{ .field = "showSystemConnectionIntel", .label = "Mark Systems With Intel", .hint = "Circles systems named in intel channels, like the map. Needs an intel rule." } },
        }),
    },
    .{
        .label = "Group Badge",
        .sample = "Miners",
        .section = .thumbnail,
        .fields = .camelCase("quickGroupBadge"),
        .show_field = "showQuickGroupBadge",
        .needs_show_text = true,
        .rows = &STYLE_ROWS,
    },
    .{
        .label = "Session Timer",
        .sample = "1:42:07",
        .section = .thumbnail,
        .fields = .camelCase("sessionTimer"),
        .show_field = "showSessionTimer",
        .needs_show_text = true,
        .rows = &STYLE_ROWS,
    },
    .{
        .label = "Alert",
        .sample = "Fleet Invite",
        .section = .alert_text,
        .switch_section = .notifications,
        .fields = .nested,
        .show_field = "enabled",
        .needs_show_text = true,
        .chatlog_notice = ALERTS_NEED_LOGS,
        .rows = &STYLE_ROWS,
    },
    .{
        .label = "Incoming DPS",
        .sample = "IN: 412",
        .section = .combat_incoming,
        .tracking_section = .combat,
        .fields = .nested,
        .show_field = "shown",
        .needs_show_text = true,
        .enabled_section = .combat_text,
        .enabled_field = "shown",
        .chatlog_notice = NEEDS_LOGS,
        .rows = &([_]Row{
            .{ .toggle = .{ .field = "shown", .label = "Enable Combat Overlays", .section = .combat_text, .hint = "Turns on both incoming and outgoing damage." } },
            .{ .toggle = .{ .field = "show_prefix", .label = "Show IN: Prefix", .hint = "Puts IN: before the number so it's easy to tell apart." } },
        } ++ STYLE_ROWS ++ [_]Row{
            RATE_WINDOW,
            UPDATE_INTERVAL,
            .{ .text = .{
                .field = "damage_alert_excluded_weapons",
                .label = "Exclude Weapons",
                .placeholder = "e.g. Smartbomb, Warp Scrambler",
                .hint = "Weapon names to ignore, separated by commas. Stops only the Taking Damage alert; the damage still counts.",
                .tracks = true,
            } },
        }),
    },
    .{
        .label = "Outgoing DPS",
        .sample = "OUT: 980",
        .section = .combat_outgoing,
        .tracking_section = .combat,
        .fields = .nested,
        .show_field = "shown",
        .needs_show_text = true,
        .enabled_section = .combat_text,
        .enabled_field = "shown",
        .chatlog_notice = NEEDS_LOGS,
        .rows = &([_]Row{
            .{ .toggle = .{ .field = "shown", .label = "Enable Combat Overlays", .section = .combat_text, .hint = "Turns on both incoming and outgoing damage." } },
            .{ .toggle = .{ .field = "show_prefix", .label = "Show OUT: Prefix", .hint = "Puts OUT: before the number so it's easy to tell apart." } },
        } ++ STYLE_ROWS ++ [_]Row{
            RATE_WINDOW,
            UPDATE_INTERVAL,
        }),
    },
    .{
        .label = "Mining Rate",
        .sample = "M: 1,284 m3/hr",
        .section = .mining_text,
        .tracking_section = .mining,
        .fields = .nested,
        .show_field = "shown",
        .needs_show_text = true,
        .sub_gate_field = "show_isk_rate",
        .lasers_field = "show_lasers",
        .chatlog_notice = NEEDS_LOGS,
        .rows = &([_]Row{
            .{ .toggle = .{ .field = "show_prefix", .label = "Show M: Prefix", .hint = "Puts M: before the rate so it's easy to tell apart." } },
            .{ .toggle = .{ .field = "show_lasers", .label = "Show Lasers", .hint = "A circle per fitted laser, filled while it cycles." } },
        } ++ STYLE_ROWS ++ [_]Row{
            RATE_WINDOW,
            UPDATE_INTERVAL,
            .{ .segmented = .{ .field = "m3_rate_unit", .label = "m3 Per", .options = &.{ "Minute", "Hour" }, .hint = "Shows m3 mined per minute or per hour.", .tracks = true } },
            .{ .toggle = .{ .field = "show_isk_rate", .label = "Show ISK Rate", .hint = "Uses the Mining tab's ore prices; fetch or enter them first." } },
            .{ .segmented = .{ .field = "isk_rate_unit", .label = "ISK Per", .options = &.{ "Minute", "Hour" }, .hint = "Shows ISK earned per minute or per hour.", .tracks = true } },
        }),
    },
    .{
        .label = "Bounty Rate",
        .sample = "ISK: 38.2m ISK/hr",
        .section = .bounty_text,
        .tracking_section = .bounty,
        .fields = .nested,
        .show_field = "shown",
        .needs_show_text = true,
        .chatlog_notice = NEEDS_LOGS,
        .rows = &([_]Row{
            .{ .toggle = .{ .field = "show_prefix", .label = "Show ISK: Prefix", .hint = "Puts ISK: before the rate so it's easy to tell apart." } },
        } ++ STYLE_ROWS ++ [_]Row{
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
        }),
    },
    .{
        .label = "Resource Usage",
        .sample = "CPU 12% 1.8G",
        .section = .resources_text,
        .tracking_section = .resources,
        .fields = .nested,
        .show_field = "shown",
        .needs_show_text = true,
        .rows = &([_]Row{
            .{ .toggle = .{ .field = "show_cpu", .label = "Show CPU %", .hint = "Just that client's share, not the whole PC's." } },
            .{ .toggle = .{ .field = "show_ram", .label = "Show RAM", .hint = "Just that client's memory, not the whole PC's." } },
            .{ .toggle = .{ .field = "show_vram", .label = "Show VRAM", .hint = "Just that client's video memory, not the whole graphics card's." } },
        } ++ STYLE_ROWS ++ [_]Row{
            UPDATE_INTERVAL,
        }),
    },
    .{
        .label = "Ping",
        .sample = "38 ms",
        .section = .ping_text,
        .tracking_section = .ping,
        .fields = .nested,
        .show_field = "shown",
        .needs_show_text = true,
        .rows = &(STYLE_ROWS ++ [_]Row{
            UPDATE_INTERVAL,
        }),
    },
};

/// The texts in CHIPS' order, as the preview's parts.
pub const Part = enum(u8) {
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
pub const Section = enum { thumbnail, notifications, alert_text, combat, combat_text, combat_incoming, combat_outgoing, mining, mining_text, bounty, bounty_text, resources, resources_text, ping, ping_text };

/// One row of a text's settings; a `hint` is a tooltip on the label, and a row that `tracks` binds the chip's tracking_section.
pub const Row = union(enum) {
    /// A setting of the chip's section, or of `section` when given; `disables_color` greys out the colour row while it's on.
    toggle: struct { field: []const u8, label: []const u8, section: ?Section = null, disables_color: bool = false, hint: ?[]const u8 = null },
    number: struct { field: []const u8, label: []const u8, unit: []const u8, singular_unit: ?[]const u8 = null, shows_seconds: bool = false, hint: ?[]const u8 = null, tracks: bool = false },
    /// `options` names each tag in declaration order.
    segmented: struct { field: []const u8, label: []const u8, options: []const []const u8, hint: ?[]const u8 = null, tracks: bool = false },
    text: struct { field: []const u8, label: []const u8, placeholder: []const u8, hint: ?[]const u8 = null, tracks: bool = false },
    /// Same for All Texts, which copies font and background changes to every text.
    sync,
    /// Name, size and weight on a row, then text colour.
    font,
    /// Opacity and colour on one row.
    background,
};

pub const Chip = struct {
    label: []const u8,
    /// What the stage draws for it.
    sample: []const u8,
    section: Section,
    /// Where show_field and the text colour are kept, when not in `section`.
    switch_section: ?Section = null,
    /// Where rows marked `tracks` are kept, when not in `section`.
    tracking_section: ?Section = null,
    fields: Fields,
    /// Its switch in the parts list.
    show_field: []const u8,
    /// Enable Text Overlays has to be on too.
    needs_show_text: bool,
    /// Where enabled_field is kept, when not in `section`.
    enabled_section: ?Section = null,
    /// A master switch, e.g. combatText's `shown`, which has to be on too.
    enabled_field: ?[]const u8 = null,
    unique_field: ?[]const u8 = null,
    /// A toggle whose later rows wait on it.
    sub_gate_field: ?[]const u8 = null,
    /// A toggle that adds a line of sample lasers under the sample.
    lasers_field: ?[]const u8 = null,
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
    /// The switch that has to be turned on for it to show, in English; null while it's shown.
    off_switch: ?[]const u8,
    shows_lasers: bool,
};

/// Kept from one opening of the window to the next.
pub const Kept = struct {
    /// Same for All Texts; not saved.
    should_sync_styling: bool = true,
};

comptime {
    std.debug.assert(CHIPS.len == std.enums.values(Part).len);
}

pub fn look(window: *Window, comptime chip: Chip) Look {
    const ref = refFor(window, chip.section);
    const style_ref = styleRef(window, chip.section);
    const switch_ref = switchRef(window, chip);
    const thumbnail = &window.session.profile().ptr.thumbnail;
    const fields = chip.fields;
    const is_unique = if (chip.unique_field) |field| ref.get(field) else false;
    const is_enabled = if (chip.enabled_field) |field| refFor(window, chip.enabled_section orelse chip.section).get(field) else true;
    const enabled_label: ?[]const u8 = comptime if (chip.enabled_field) |field| toggleLabel(chip, field) else null;
    const off_switch: ?[]const u8 = if (chip.needs_show_text and !thumbnail.showText)
        "Enable Text Overlays"
    else if (!is_enabled)
        enabled_label
    else if (!switch_ref.get(chip.show_field))
        chip.label
    else
        null;
    return .{
        .position = style_ref.get(fields.position),
        .offset_x = style_ref.get(fields.offset_x),
        .offset_y = style_ref.get(fields.offset_y),
        .font_size = style_ref.get(fields.font_size),
        .font_weight = style_ref.get(fields.font_weight),
        // Unique colours vary per character, so a sample stands in.
        .color = if (is_unique) style.UNIQUE_SAMPLE else switch_ref.get(fields.color),
        .background_color = style_ref.get(fields.bg_color),
        .off_switch = off_switch,
        .shows_lasers = if (chip.lasers_field) |field| ref.get(field) else false,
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
pub fn place(window: *Window, comptime chip: Chip, position: types.TextPosition, offset_x: i32, offset_y: i32) void {
    const style_ref = styleRef(window, chip.section);
    style_ref.set(chip.fields.position, position);
    style_ref.set(chip.fields.offset_x, offset_x);
    style_ref.set(chip.fields.offset_y, offset_y);
}

/// [min, max] of a chip's offset settings, in real pixels.
pub fn offsetRange(comptime chip: Chip) [2]f32 {
    return bind.rangeOf(StyleType(chip.section), chip.fields.offset_x) orelse .{ -1000, 1000 };
}

/// A chip's on switch, for its row in the parts list.
pub fn showSwitch(window: *Window, context: *ui.Frame, comptime chip: Chip) !void {
    // At the settings' index, as the search draws every tab too.
    var switch_ref = switchRef(window, chip);
    switch_ref.index = 1;
    try window.bind.toggle(context, switch_ref, chip.show_field, "");
}

/// A chip's settings beside the parts list: its notice, then its rows.
pub fn showSettings(window: *Window, context: *ui.Frame, comptime chip: Chip, comptime index: usize) !void {
    // The search's index draws every tab with it, and they bind some of the same fields, so its rows need keys of their own.
    var ref = refFor(window, chip.section);
    ref.index = 1;
    var style_ref = styleRef(window, chip.section);
    style_ref.index = 1;
    var switch_ref = switchRef(window, chip);
    switch_ref.index = 1;
    var tracking_ref = refFor(window, chip.tracking_section orelse chip.section);
    tracking_ref.index = 1;
    const fields = chip.fields;
    window.widgets.restartRows();
    if (chip.chatlog_notice) |notice| {
        if (!window.session.global().ptr.chatlog.enabled) try window.widgets.notice(context, .str("knots.chip.chatlog:" ++ chip.label), notice);
    }

    const font_before = style_ref.get(fields.font_name);
    const size_before = style_ref.get(fields.font_size);
    const weight_before = style_ref.get(fields.font_weight);
    const background_before = style_ref.get(fields.bg_color);

    var is_color_disabled = false;
    // Every row after the chip's sub-gate waits on it.
    var gate: ?widgets.Group = null;
    inline for (chip.rows) |row| {
        switch (row) {
            .toggle => |toggle| {
                var toggle_ref = refFor(window, toggle.section orelse chip.section);
                toggle_ref.index = 1;
                try window.bind.toggle(context, toggle_ref, toggle.field, toggle.label);
                if (toggle.hint) |hint| try window.widgets.hintText(context, .str("knots.chip.hint:" ++ chip.label ++ ":" ++ toggle.field), hint);
                if (toggle.disables_color and toggle_ref.get(toggle.field)) is_color_disabled = true;
                if (comptime isSubGate(chip, toggle.field)) gate = try window.widgets.openGroup(context, .str("knots.chip.gate:" ++ chip.label), toggle_ref.get(toggle.field));
            },
            .number => |number| {
                try window.bind.number(context, if (comptime number.tracks) tracking_ref else ref, number.field, number.label, .{
                    .unit = number.unit,
                    .singular_unit = number.singular_unit,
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
                if (try window.widgets.checkbox(context, .str("knots.chip.sync:" ++ chip.label), "Same for All Texts", &window.kept.chips.should_sync_styling)) {
                    if (window.kept.chips.should_sync_styling) copyStyleToOthers(window, index);
                }
                try window.widgets.hintText(context, .str("knots.chip.sync.hint:" ++ chip.label), "Changing one text's font or background changes them all.");
            },
            .font => {
                const font = try window.widgets.openWrappingBinding(context, .str("knots.chip.font:" ++ chip.label), "Font");
                try window.bind.fontBoxes(context, style_ref, fields.font_name, fields.font_size, fields.font_weight);
                try font.close(context);
                const color_row = try window.widgets.openBinding(context, .str("knots.chip.color:" ++ chip.label), "Text Color");
                const color_group = try widgets.openInlineGroup(context, .str("knots.chip.color_group:" ++ chip.label), !is_color_disabled);
                try window.bind.rgbBox(context, switch_ref, fields.color);
                try color_group.close(context);
                try color_row.close(context);
                if (chip.unique_field != null) try window.widgets.hintText(context, .str("knots.chip.hint:" ++ chip.label ++ ":color"), "Used while unique colors are off.");
            },
            .background => {
                try window.bind.rgbAlpha(context, style_ref, fields.bg_color, "Background");
                try window.widgets.hintText(context, .str("knots.chip.hint:" ++ chip.label ++ ":background"), "A box behind the text, so it reads on busy scenes; 0% hides it.");
            },
        }
    }
    if (gate) |group| try group.close(context);

    const is_restyled = !std.mem.eql(u8, font_before, style_ref.get(fields.font_name)) or size_before != style_ref.get(fields.font_size) or
        weight_before != style_ref.get(fields.font_weight) or background_before != style_ref.get(fields.bg_color);
    if (window.kept.chips.should_sync_styling and is_restyled) copyStyleToOthers(window, index);
}

fn SectionType(comptime section: Section) type {
    return switch (section) {
        .thumbnail => config.ThumbnailConfig,
        .notifications => config.NotificationConfig,
        .alert_text => config.AlertText,
        .combat => config.CombatConfig,
        .combat_text => config.CombatText,
        .combat_incoming => @FieldType(config.CombatText, "incoming"),
        .combat_outgoing => @FieldType(config.CombatText, "outgoing"),
        .mining => config.MiningConfig,
        .mining_text => config.MiningText,
        .bounty => config.BountyConfig,
        .bounty_text => config.BountyText,
        .resources => config.ResourcesConfig,
        .resources_text => config.ResourcesText,
        .ping => config.PingConfig,
        .ping_text => config.PingText,
    };
}

fn refFor(window: *Window, comptime section: Section) session.Ref(SectionType(section)) {
    const profile = window.session.profile();
    return switch (section) {
        .thumbnail => profile.child("thumbnail"),
        .notifications => profile.child("notifications"),
        .alert_text => profile.child("thumbnail").child("alertText"),
        .combat => profile.child("combat"),
        .combat_text => profile.child("thumbnail").child("combatText"),
        .combat_incoming => profile.child("thumbnail").child("combatText").child("incoming"),
        .combat_outgoing => profile.child("thumbnail").child("combatText").child("outgoing"),
        .mining => profile.child("mining"),
        .mining_text => profile.child("thumbnail").child("miningText"),
        .bounty => profile.child("bounty"),
        .bounty_text => profile.child("thumbnail").child("bountyText"),
        .resources => profile.child("resources"),
        .resources_text => profile.child("thumbnail").child("resourcesText"),
        .ping => profile.child("ping"),
        .ping_text => profile.child("thumbnail").child("pingText"),
    };
}

/// Where a section's text style is kept: its `style`, or the section itself for the thumbnail's own texts.
fn StyleType(comptime section: Section) type {
    const T = SectionType(section);
    return if (@hasField(T, "style")) @FieldType(T, "style") else T;
}

fn styleRef(window: *Window, comptime section: Section) session.Ref(StyleType(section)) {
    const ref = refFor(window, section);
    return if (comptime @hasField(SectionType(section), "style")) ref.child("style") else ref;
}

fn switchRef(window: *Window, comptime chip: Chip) session.Ref(SectionType(chip.switch_section orelse chip.section)) {
    return refFor(window, chip.switch_section orelse chip.section);
}

fn copyStyleToOthers(window: *Window, comptime source_index: usize) void {
    const source = CHIPS[source_index];
    const from = styleRef(window, source.section);
    inline for (CHIPS, 0..) |chip, index| {
        if (index != source_index) {
            const to = styleRef(window, chip.section);
            to.set(chip.fields.font_name, from.get(source.fields.font_name));
            to.set(chip.fields.font_size, from.get(source.fields.font_size));
            to.set(chip.fields.font_weight, from.get(source.fields.font_weight));
            to.set(chip.fields.bg_color, from.get(source.fields.bg_color));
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
