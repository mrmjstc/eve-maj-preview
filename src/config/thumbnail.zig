//! Thumbnail appearance, per-state visuals included.
const types = @import("types.zig");
const wire = @import("wire.zig");
const ranges_mod = @import("ranges.zig");
const activity = @import("activity.zig");
const connections = @import("../map/connections.zig");
const color_mod = @import("../util/color.zig");

const BORDER_WIDTH = .{ 1, 50 };
/// How much of the border colour a blankDimsBorder fill keeps over black.
const BLANK_BORDER_PERCENT = 25;
const TEXT_BG_COLOR = 0xE6000000;

/// Where a text sits until it's moved, which differs from text to text.
pub const TextPlacement = struct {
    position: types.TextPosition,
    offset_x: i32 = 0,
    offset_y: i32 = 0,
};

/// Where and how a thumbnail draws its alerts; what they say and their colour are notifications'.
pub const AlertText = struct {
    style: TextStyle(.{ .position = .Center }) = .{},

    pub fn validate(self: *AlertText) void {
        ranges_mod.clamp(AlertText, self);
    }

    pub const Wire = wire.Wire(AlertText);
};

/// The incoming and outgoing DPS texts; combat holds what the tracker measures.
pub const CombatText = struct {
    shown: bool = false,
    incoming: DpsText(activity.INCOMING_COLOR, .{ .position = .TopCenter }) = .{},
    outgoing: DpsText(activity.OUTGOING_COLOR, .{ .position = .TopCenter, .offset_y = 24 }) = .{},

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
    style: TextStyle(.{ .position = .BottomRight }) = .{},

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
    style: TextStyle(.{ .position = .TopRight }) = .{},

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
    style: TextStyle(.{ .position = .LeftCenter }) = .{},

    pub fn validate(self: *ResourcesText) void {
        ranges_mod.clamp(ResourcesText, self);
    }

    pub const Wire = wire.Wire(ResourcesText);
};

/// The ping text; ping holds how often clients are pinged.
pub const PingText = struct {
    shown: bool = false,
    color: u32 = 0xFFFFFFFF,
    style: TextStyle(.{ .position = .RightCenter, .offset_y = 24 }) = .{},

    pub fn validate(self: *PingText) void {
        ranges_mod.clamp(PingText, self);
    }

    pub const Wire = wire.Wire(PingText);
};

/// Decided live by ThumbnailWindow.effectiveRenderState, never saved.
pub const ThumbnailState = enum {
    inactive,
    active,
    alert,
    minimized,
    dragging,
};

pub const StateVisualConfig = struct {
    borderWidth: ?u8 = null,
    borderColor: ?u32 = null,
    borderStyle: ?types.BorderStyle = null,
    textColor: ?u32 = null,
    textBgColor: ?u32 = null,
    showBorder: ?bool = null,
    showThumbnail: ?bool = null,

    pub const ranges = .{
        .borderWidth = BORDER_WIDTH,
    };

    pub fn validate(self: *StateVisualConfig) void {
        ranges_mod.clamp(StateVisualConfig, self);
    }

    pub const Wire = wire.Wire(StateVisualConfig);
};

pub const ThumbnailConfig = struct {
    width: i32 = 282,
    height: i32 = 158,

    /// Off skips the DWM preview, leaving a blankFill under the overlay.
    showLivePreview: bool = true,
    blankThumbnailColor: u32 = 0xFF000000,
    /// Fills blank thumbnails with a dark shade of each one's focused border colour, in place of blankThumbnailColor.
    blankDimsBorder: bool = false,

    showBorderWhenFocused: bool = true,
    borderWidth: u8 = 2,
    /// Null follows accentColor, see Config.focusedBorderColor.
    borderColor: ?u32 = null,
    borderStyle: types.BorderStyle = .Solid,
    showBorderWhenInactive: bool = false,
    inactiveBorderWidth: u8 = 2,
    inactiveBorderColor: u32 = 0xFF606060,
    inactiveBorderStyle: types.BorderStyle = .Solid,
    showText: bool = true,
    showCharacterName: bool = true,
    showSystemName: bool = false,
    /// Replaces the system name with a map of the systems a few gates out.
    showSystemConnections: bool = false,
    systemConnectionJumps: u8 = 1,
    systemConnectionMapWidth: i32 = 180,
    systemConnectionMapHeight: i32 = 140,
    showSystemConnectionIntel: bool = true,
    characterNameColor: u32 = 0xFFFFFF,
    characterNameBgColor: u32 = 0xE6000000,
    useUniqueCharacterNameColors: bool = false,
    useUniqueCharacterBorderColors: bool = false,
    characterNameFontName: []const u8 = types.DEFAULT_FONT,
    characterNameFontSize: i32 = types.DEFAULT_FONT_SIZE,
    characterNameFontWeight: types.FontWeight = .Regular,
    useUniqueSystemColors: bool = false,
    systemNameColor: u32 = 0xFFFFFF,
    systemNameBgColor: u32 = 0xE6000000,
    characterNamePosition: types.TextPosition = .TopLeft,
    characterNameOffsetX: i32 = 0,
    characterNameOffsetY: i32 = 0,
    systemNamePosition: types.TextPosition = .BottomLeft,
    systemNameOffsetX: i32 = 0,
    systemNameOffsetY: i32 = 0,
    systemNameFontName: []const u8 = types.DEFAULT_FONT,
    systemNameFontSize: i32 = types.DEFAULT_FONT_SIZE,
    systemNameFontWeight: types.FontWeight = .Regular,
    showQuickGroupBadge: bool = true,
    quickGroupBadgeColor: u32 = 0xFF44FF44,
    quickGroupBadgeBgColor: u32 = 0xE6000000,
    quickGroupBadgePosition: types.TextPosition = .RightCenter,
    quickGroupBadgeOffsetX: i32 = 0,
    quickGroupBadgeOffsetY: i32 = 0,
    quickGroupBadgeFontName: []const u8 = types.DEFAULT_FONT,
    quickGroupBadgeFontSize: i32 = types.DEFAULT_FONT_SIZE,
    quickGroupBadgeFontWeight: types.FontWeight = .Regular,
    showSessionTimer: bool = false,
    sessionTimerColor: u32 = 0xFFFFFF,
    sessionTimerBgColor: u32 = 0xE6000000,
    sessionTimerPosition: types.TextPosition = .RightCenter,
    sessionTimerOffsetX: i32 = 0,
    sessionTimerOffsetY: i32 = -24,
    sessionTimerFontName: []const u8 = types.DEFAULT_FONT,
    sessionTimerFontSize: i32 = types.DEFAULT_FONT_SIZE,
    sessionTimerFontWeight: types.FontWeight = .Regular,
    exclusionOverlayStyle: types.ExclusionOverlayStyle = .X,
    exclusionOverlayColor: u32 = 0x33A62222,
    checkMarkOverlayStyle: types.CheckMarkOverlayStyle = .Check,
    checkMarkOverlayColor: u32 = 0x332EB84D,
    alertText: AlertText = .{},
    combatText: CombatText = .{},
    miningText: MiningText = .{},
    bountyText: BountyText = .{},
    resourcesText: ResourcesText = .{},
    pingText: PingText = .{},
    thumbnailOpacity: u8 = 255,
    applyOpacityToOverlayTexts: bool = true,
    activeThumbnailHidden: bool = false,
    hideWhenNoEveFocus: bool = false,
    hideDebounceMs: u32 = 500,

    /// Only `active` leaves showThumbnail null, meaning "use activeThumbnailHidden".
    active: StateVisualConfig = .{ .showThumbnail = null },
    inactive: StateVisualConfig = .{ .showThumbnail = true },
    alert: StateVisualConfig = .{ .showThumbnail = true },
    minimized: StateVisualConfig = .{ .showThumbnail = true },
    dragging: StateVisualConfig = .{ .showThumbnail = true },

    /// A blank thumbnail's fill when its character has no colour of its own.
    pub fn blankFill(self: *const ThumbnailConfig, active_border_color: u32) u32 {
        if (!self.blankDimsBorder) return self.blankThumbnailColor;
        return color_mod.mix(active_border_color, 0xFF000000, BLANK_BORDER_PERCENT);
    }

    pub fn getStateConfig(self: *const ThumbnailConfig, state: ThumbnailState) StateVisualConfig {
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
        .borderWidth = BORDER_WIDTH,
        .inactiveBorderWidth = BORDER_WIDTH,
        .characterNameFontSize = ranges_mod.FONT_SIZE,
        .systemNameFontSize = ranges_mod.FONT_SIZE,
        .quickGroupBadgeFontSize = ranges_mod.FONT_SIZE,
        .sessionTimerFontSize = ranges_mod.FONT_SIZE,
        .thumbnailOpacity = ranges_mod.OPACITY,
        .characterNameOffsetX = ranges_mod.TEXT_OFFSET,
        .characterNameOffsetY = ranges_mod.TEXT_OFFSET,
        .systemNameOffsetX = ranges_mod.TEXT_OFFSET,
        .systemNameOffsetY = ranges_mod.TEXT_OFFSET,
        .systemConnectionJumps = .{ 1, connections.MAX_JUMPS },
        .systemConnectionMapWidth = .{ 80, ranges_mod.MAX_WINDOW_WIDTH },
        .systemConnectionMapHeight = .{ 60, ranges_mod.MAX_WINDOW_HEIGHT },
        .quickGroupBadgeOffsetX = ranges_mod.TEXT_OFFSET,
        .quickGroupBadgeOffsetY = ranges_mod.TEXT_OFFSET,
        .sessionTimerOffsetX = ranges_mod.TEXT_OFFSET,
        .sessionTimerOffsetY = ranges_mod.TEXT_OFFSET,
        .hideDebounceMs = .{ 0, 5000 },
    };

    pub fn validate(self: *ThumbnailConfig) void {
        ranges_mod.clamp(ThumbnailConfig, self);
    }

    pub const Wire = wire.Wire(ThumbnailConfig);
};

/// What Same for All Texts copies and dragging moves; generated per placement, as a section saved in part takes its type's defaults, not its container's.
pub fn TextStyle(comptime placement: TextPlacement) type {
    return struct {
        position: types.TextPosition = placement.position,
        offset_x: i32 = placement.offset_x,
        offset_y: i32 = placement.offset_y,
        font_name: []const u8 = types.DEFAULT_FONT,
        font_size: i32 = types.DEFAULT_FONT_SIZE,
        font_weight: types.FontWeight = .Regular,
        bg_color: u32 = TEXT_BG_COLOR,

        const Self = @This();

        pub const ranges = .{
            .offset_x = ranges_mod.TEXT_OFFSET,
            .offset_y = ranges_mod.TEXT_OFFSET,
            .font_size = ranges_mod.FONT_SIZE,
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
