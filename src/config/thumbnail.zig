//! Thumbnail appearance, per-state visuals included.
const std = @import("std");
const types = @import("types.zig");
const wire = @import("wire.zig");
const ranges_mod = @import("ranges.zig");
const activity = @import("activity.zig");
const connections = @import("../map/connections.zig");
const color_mod = @import("../util/color.zig");

const BORDER_WIDTH = .{ 1, 50 };
/// How much of the border colour a blank_dims_border fill keeps over black.
const BLANK_BORDER_PERCENT = 25;
const TEXT_BG_COLOR = 0xCC000000;
const TEXT_INSET = 5;

/// Where a text sits until it's moved, which differs from text to text; TextStyle adds the edge inset.
pub const TextPlacement = struct {
    position: types.TextPosition,
    offset_x: i32 = 0,
    offset_y: i32 = 0,
};

/// The character's name; a character's own name_color wins over every colour here.
pub const CharacterNameText = struct {
    shown: bool = true,
    color: u32 = 0xFFFFFF,
    uses_unique_colors: bool = false,
    style: TextStyle(.{ .position = .top_left }) = .{},

    pub fn validate(self: *CharacterNameText) void {
        ranges_mod.clamp(CharacterNameText, self);
    }

    pub const Wire = wire.Wire(CharacterNameText);
};

/// The system the character is in, or a map of the systems around it.
pub const SystemNameText = struct {
    shown: bool = false,
    color: u32 = 0xFFFFFF,
    uses_unique_colors: bool = false,
    style: TextStyle(.{ .position = .bottom_left }) = .{},
    /// Replaces the name with a map of the systems a few gates out.
    show_connections: bool = false,
    connection_jumps: u8 = 1,
    connection_map_width: i32 = 180,
    connection_map_height: i32 = 140,
    show_connection_intel: bool = true,

    pub const ranges = .{
        .connection_jumps = .{ 1, connections.MAX_JUMPS },
        .connection_map_width = .{ 80, ranges_mod.MAX_WINDOW_WIDTH },
        .connection_map_height = .{ 60, ranges_mod.MAX_WINDOW_HEIGHT },
    };

    pub fn validate(self: *SystemNameText) void {
        ranges_mod.clamp(SystemNameText, self);
    }

    pub const Wire = wire.Wire(SystemNameText);
};

/// The names of the badge-enabled hotkey groups the character is in.
pub const QuickGroupBadgeText = struct {
    shown: bool = false,
    color: u32 = 0xFF44FF44,
    style: TextStyle(.{ .position = .right_center }) = .{},

    pub fn validate(self: *QuickGroupBadgeText) void {
        ranges_mod.clamp(QuickGroupBadgeText, self);
    }

    pub const Wire = wire.Wire(QuickGroupBadgeText);
};

/// How long the character has been logged in.
pub const SessionTimerText = struct {
    shown: bool = false,
    color: u32 = 0xFFFFFF,
    style: TextStyle(.{ .position = .right_center, .offset_y = -24 }) = .{},

    pub fn validate(self: *SessionTimerText) void {
        ranges_mod.clamp(SessionTimerText, self);
    }

    pub const Wire = wire.Wire(SessionTimerText);
};

/// Where and how a thumbnail draws its alerts; what they say and their colour are notifications'.
pub const AlertText = struct {
    style: TextStyle(.{ .position = .center }) = .{},

    pub fn validate(self: *AlertText) void {
        ranges_mod.clamp(AlertText, self);
    }

    pub const Wire = wire.Wire(AlertText);
};

/// The incoming and outgoing DPS texts; combat holds what the tracker measures.
pub const CombatText = struct {
    shown: bool = false,
    incoming: DpsText(activity.INCOMING_COLOR, .{ .position = .top_center }) = .{},
    outgoing: DpsText(activity.OUTGOING_COLOR, .{ .position = .top_center, .offset_y = 24 }) = .{},

    pub fn validate(self: *CombatText) void {
        ranges_mod.clamp(CombatText, self);
    }

    pub const Wire = wire.Wire(CombatText);
};

/// The mining rate text; mining holds what the tracker measures and the rates' units.
pub const MiningText = struct {
    shown: bool = false,
    /// A second line, priced from the ore table.
    show_isk_rate: bool = true,
    /// A last line with a circle per fitted laser, filled while it cycles.
    show_lasers: bool = true,
    show_prefix: bool = true,
    color: u32 = activity.MINING_COLOR,
    style: TextStyle(.{ .position = .bottom_right }) = .{},

    pub fn validate(self: *MiningText) void {
        ranges_mod.clamp(MiningText, self);
    }

    pub const Wire = wire.Wire(MiningText);
};

/// The bounty rate text; bounty holds what the tracker measures and the rate's unit.
pub const BountyText = struct {
    shown: bool = false,
    show_prefix: bool = true,
    color: u32 = activity.BOUNTY_COLOR,
    style: TextStyle(.{ .position = .top_right }) = .{},

    pub fn validate(self: *BountyText) void {
        ranges_mod.clamp(BountyText, self);
    }

    pub const Wire = wire.Wire(BountyText);
};

/// The CPU, RAM and VRAM text; resources holds how often they're sampled.
pub const ResourcesText = struct {
    shown: bool = false,
    show_cpu: bool = true,
    show_ram: bool = true,
    show_vram: bool = true,
    color: u32 = 0xFFFFFFFF,
    style: TextStyle(.{ .position = .left_center }) = .{},

    pub fn validate(self: *ResourcesText) void {
        ranges_mod.clamp(ResourcesText, self);
    }

    pub const Wire = wire.Wire(ResourcesText);
};

/// The ping text; ping holds how often clients are pinged.
pub const PingText = struct {
    shown: bool = false,
    color: u32 = 0xFFFFFFFF,
    style: TextStyle(.{ .position = .right_center, .offset_y = 24 }) = .{},

    pub fn validate(self: *PingText) void {
        ranges_mod.clamp(PingText, self);
    }

    pub const Wire = wire.Wire(PingText);
};

/// Decided live by ThumbnailWindow.effectiveRenderState, never saved.
pub const State = enum {
    inactive,
    active,
    alert,
    minimized,
    dragging,
};

pub const StateVisual = struct {
    border_width: ?u8 = null,
    border_color: ?u32 = null,
    border_style: ?types.BorderStyle = null,
    text_color: ?u32 = null,
    text_bg_color: ?u32 = null,
    show_border: ?bool = null,
    show_thumbnail: ?bool = null,

    pub const ranges = .{
        .border_width = BORDER_WIDTH,
    };

    pub fn validate(self: *StateVisual) void {
        ranges_mod.clamp(StateVisual, self);
    }

    pub const Wire = wire.Wire(StateVisual);
};

pub const Thumbnail = struct {
    width: i32 = 282,
    height: i32 = 158,

    /// Off skips the DWM preview, leaving a blankFill under the overlay.
    show_live_preview: bool = true,
    blank_thumbnail_color: u32 = 0xFF000000,
    /// Fills blank thumbnails with a dark shade of each one's focused border colour, in place of blank_thumbnail_color.
    blank_dims_border: bool = true,

    show_border_when_focused: bool = true,
    border_width: u8 = 2,
    /// Null follows accent_color, see Config.focusedBorderColor.
    border_color: ?u32 = null,
    border_style: types.BorderStyle = .solid,
    show_border_when_inactive: bool = false,
    inactive_border_width: u8 = 2,
    inactive_border_color: u32 = 0xFF606060,
    inactive_border_style: types.BorderStyle = .solid,
    /// Replaces the inactive border under the cursor, and the focused one while that's off; never a drag's, or an alert's own colour or flash.
    show_border_when_hovered: bool = false,
    hover_border_width: u8 = 2,
    hover_border_color: u32 = 0xFFFFFFFF,
    hover_border_style: types.BorderStyle = .solid,
    /// Every overlay text's master switch.
    show_text: bool = true,
    use_unique_character_border_colors: bool = false,
    exclusion_overlay_style: types.ExclusionOverlayStyle = .x,
    exclusion_overlay_color: u32 = 0x33A62222,
    check_mark_overlay_style: types.CheckMarkOverlayStyle = .check,
    check_mark_overlay_color: u32 = 0x332EB84D,
    character_name_text: CharacterNameText = .{},
    system_name_text: SystemNameText = .{},
    quick_group_badge_text: QuickGroupBadgeText = .{},
    session_timer_text: SessionTimerText = .{},
    alert_text: AlertText = .{},
    combat_text: CombatText = .{},
    mining_text: MiningText = .{},
    bounty_text: BountyText = .{},
    resources_text: ResourcesText = .{},
    ping_text: PingText = .{},
    thumbnail_opacity: u8 = 255,
    apply_opacity_to_overlay_texts: bool = true,
    active_thumbnail_hidden: bool = false,
    hide_when_no_eve_focus: bool = false,
    hide_debounce_ms: u32 = 500,

    /// Only `active` leaves show_thumbnail null, meaning "use active_thumbnail_hidden".
    active: StateVisual = .{ .show_thumbnail = null },
    inactive: StateVisual = .{ .show_thumbnail = true },
    alert: StateVisual = .{ .show_thumbnail = true },
    minimized: StateVisual = .{ .show_thumbnail = true },
    dragging: StateVisual = .{ .show_thumbnail = true },

    /// A blank thumbnail's fill when its character has no colour of its own.
    pub fn blankFill(self: *const Thumbnail, active_border_color: u32) u32 {
        if (!self.blank_dims_border) return self.blank_thumbnail_color;
        return color_mod.mix(active_border_color, 0xFF000000, BLANK_BORDER_PERCENT);
    }

    pub fn stateVisual(self: *const Thumbnail, state: State) StateVisual {
        return switch (state) {
            .active => self.active,
            .inactive => self.inactive,
            .alert => self.alert,
            .minimized => self.minimized,
            .dragging => self.dragging,
        };
    }

    pub const WIDTH = .{ 50, ranges_mod.MAX_WINDOW_WIDTH };
    pub const HEIGHT = .{ 50, ranges_mod.MAX_WINDOW_HEIGHT };

    pub const ranges = .{
        .width = WIDTH,
        .height = HEIGHT,
        .border_width = BORDER_WIDTH,
        .inactive_border_width = BORDER_WIDTH,
        .hover_border_width = BORDER_WIDTH,
        .thumbnail_opacity = ranges_mod.OPACITY,
        .hide_debounce_ms = .{ 0, 5000 },
    };

    pub fn validate(self: *Thumbnail) void {
        ranges_mod.clamp(Thumbnail, self);
    }

    pub const Wire = wire.Wire(Thumbnail);
};

/// What Same for All Texts copies and dragging moves; generated per placement, as a section saved in part takes its type's defaults, not its container's.
pub fn TextStyle(comptime placement: TextPlacement) type {
    const default_placement = inset(placement);
    return struct {
        position: types.TextPosition = default_placement.position,
        offset_x: i32 = default_placement.offset_x,
        offset_y: i32 = default_placement.offset_y,
        font_name: []const u8 = types.DEFAULT_FONT,
        font_size: i32 = types.DEFAULT_FONT_SIZE,
        font_weight: types.FontWeight = .regular,
        bg_color: u32 = TEXT_BG_COLOR,
        /// Rounds the background's corners, but not those touching the thumbnail's sides.
        bg_corner_radius: u8 = 4,

        const Self = @This();

        pub const ranges = .{
            .offset_x = ranges_mod.TEXT_OFFSET,
            .offset_y = ranges_mod.TEXT_OFFSET,
            .font_size = ranges_mod.FONT_SIZE,
            .bg_corner_radius = .{ 0, 50 },
        };

        pub fn validate(self: *Self) void {
            ranges_mod.clamp(Self, self);
        }

        pub const Wire = wire.Wire(Self);
    };
}

/// One of the DPS texts, generated per colour and placement as TextStyle is.
pub fn DpsText(comptime default_color: u32, comptime placement: TextPlacement) type {
    return struct {
        shown: bool = true,
        show_prefix: bool = true,
        color: u32 = default_color,
        style: TextStyle(placement) = .{},

        const Self = @This();

        pub fn validate(self: *Self) void {
            ranges_mod.clamp(Self, self);
        }

        pub const Wire = wire.Wire(Self);
    };
}

/// Moves placement off the edges its position touches, keeping its own offset on top.
fn inset(placement: TextPlacement) TextPlacement {
    const delta_x: i32 = switch (placement.position) {
        .top_left, .left_center, .bottom_left => TEXT_INSET,
        .top_center, .center, .bottom_center => 0,
        .top_right, .right_center, .bottom_right => -TEXT_INSET,
    };
    const delta_y: i32 = switch (placement.position) {
        .top_left, .top_center, .top_right => TEXT_INSET,
        .left_center, .center, .right_center => 0,
        .bottom_left, .bottom_center, .bottom_right => -TEXT_INSET,
    };
    return .{
        .position = placement.position,
        .offset_x = placement.offset_x + delta_x,
        .offset_y = placement.offset_y + delta_y,
    };
}

const testing = std.testing;

test "a text's default placement is moved off the edges its position touches" {
    try testing.expectEqual(TextPlacement{ .position = .top_left, .offset_x = TEXT_INSET, .offset_y = TEXT_INSET }, inset(.{ .position = .top_left }));
    try testing.expectEqual(TextPlacement{ .position = .bottom_right, .offset_x = -TEXT_INSET, .offset_y = -TEXT_INSET }, inset(.{ .position = .bottom_right }));
    try testing.expectEqual(TextPlacement{ .position = .center }, inset(.{ .position = .center }));
}

test "a text's own offset stays on top of the inset" {
    try testing.expectEqual(TextPlacement{ .position = .right_center, .offset_x = -TEXT_INSET, .offset_y = 24 }, inset(.{ .position = .right_center, .offset_y = 24 }));
}

test "a blank thumbnail takes its set colour unless it dims the border colour" {
    var thumbnail: Thumbnail = .{ .blank_thumbnail_color = 0xFF123456, .blank_dims_border = false };
    try testing.expectEqual(0xFF123456, thumbnail.blankFill(0xFFFFFFFF));
    thumbnail.blank_dims_border = true;
    try testing.expectEqual(0xFF3F3F3F, thumbnail.blankFill(0xFFFFFFFF));
}

test "every thumbnail section's defaults sit inside its ranges" {
    inline for (.{ Thumbnail, StateVisual, CharacterNameText, SystemNameText, QuickGroupBadgeText, SessionTimerText, AlertText, CombatText, MiningText, BountyText, ResourcesText, PingText }) |Section| {
        var section: Section = .{};
        section.validate();
        try testing.expectEqualDeep(Section{}, section);
    }
}
