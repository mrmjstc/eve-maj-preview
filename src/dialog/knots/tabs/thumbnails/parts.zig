//! The parts of the Thumbnails tab's preview, and which of them each mode offers; main thread only.
const config = @import("../../../../config.zig");
const widgets = @import("../../widgets.zig");
const preview_bench = @import("../preview_bench.zig");
const chips = @import("chips.zig");

const INITIAL_PICKER: Picker = .{ .part_key = .str("knots.thumbnails.part"), .selected = .character_name };
pub const SYSTEM_COLORS_PLACE: widgets.Place = .{ .page = .thumbnails, .section = INITIAL_PICKER.sectionOf(.system_colors) };
const GROUPS = [_]Picker.Group{
    .{ .heading = "THUMBNAIL", .parts = &.{ .size, .picture, .borders, .visibility, .system_colors } },
    .{ .heading = "TEXTS", .parts = &.{ .all_texts, .character_name, .system_name, .group_badge, .session_timer, .alert } },
    .{ .heading = "RATES AND PC", .parts = &.{ .incoming_dps, .outgoing_dps, .mining_rate, .bounty_rate, .resource_usage, .ping } },
};
/// Simple Mode's, which has no Placement tab to lock thumbnails on.
const SIMPLE_GROUPS = [_]Picker.Group{
    .{ .heading = "THUMBNAIL", .parts = &.{ .size, .picture, .borders, .visibility, .placement } },
    .{ .heading = "TEXTS", .parts = &.{.character_name} },
};

pub const Picker = preview_bench.Picker(Part);

pub const Part = enum {
    size,
    picture,
    borders,
    visibility,
    placement,
    system_colors,
    all_texts,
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

    pub fn ofText(text_part: chips.Part) Part {
        return switch (text_part) {
            inline else => |known| @field(Part, @tagName(known)),
        };
    }

    /// Null for what's drawn without a text of its own.
    pub fn text(self: Part) ?chips.Part {
        return switch (self) {
            .size, .picture, .borders, .visibility, .placement, .system_colors, .all_texts => null,
            inline else => |known| @field(chips.Part, @tagName(known)),
        };
    }

    /// English.
    pub fn label(self: Part) []const u8 {
        return switch (self) {
            .size => "Size",
            .picture => "Picture",
            .borders => "Borders",
            .visibility => "Visibility",
            .placement => "Placement",
            .system_colors => "System Colors",
            .all_texts => "All Texts",
            inline else => |known| chips.CHIPS.get(comptime known.text().?).label,
        };
    }

    /// English.
    pub fn description(self: Part) []const u8 {
        return switch (self) {
            .size => "How big each thumbnail is.",
            .picture => "A live picture of the client, or a plain fill.",
            .borders => "Shows which client you're in.",
            .visibility => "How see-through thumbnails are, and when they hide.",
            .placement => "Whether thumbnails can be dragged.",
            .system_colors => "Give chosen systems' names their own color.",
            .all_texts => "One font and background for every text.",
            inline else => |known| chips.CHIPS.get(comptime known.text().?).description,
        };
    }
};

/// Kept from one opening of the window to the next.
pub const Kept = struct {
    picker: Picker = INITIAL_PICKER,
};

pub fn offered(global: *const config.Global) []const Picker.Group {
    return if (global.simple_mode) &SIMPLE_GROUPS else &GROUPS;
}

/// Simple Mode draws the texts it has no settings for, but they can't be picked.
pub fn isOffered(global: *const config.Global, part: Part) bool {
    for (offered(global)) |group| {
        for (group.parts) |known| if (known == part) return true;
    }
    return false;
}
