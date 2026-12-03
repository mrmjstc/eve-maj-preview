//! Scanning, snapping, click handling, auto-minimize, auto-move, exclusion and check mark settings.
const types = @import("types.zig");
const ranges_mod = @import("ranges.zig");

pub const TimerConfig = struct {
    scanIntervalMs: u32 = 50,

    pub const ranges = .{
        .scanIntervalMs = .{ 50, 1000 },
    };

    pub fn validate(self: *TimerConfig) void {
        ranges_mod.clamp(TimerConfig, self);
    }
};

pub const SnappingConfig = struct {
    enabled: bool = true,
    threshold: i32 = 10,
    screenEdges: bool = true,
    thumbnailEdges: bool = true,
    panelEdges: bool = true,
    ghostPositions: bool = true,
    showGhostPositionBorders: bool = true,

    pub const ranges = .{
        .threshold = .{ 0, 20 },
    };

    pub fn validate(self: *SnappingConfig) void {
        ranges_mod.clamp(SnappingConfig, self);
    }
};

/// How the client list and the History, Map and Intel panels snap while dragged.
pub const PanelSnappingConfig = struct {
    enabled: bool = true,
    threshold: i32 = 10,
    screenEdges: bool = true,
    panelEdges: bool = true,
    thumbnailEdges: bool = true,

    pub const ranges = .{
        .threshold = .{ 0, 20 },
    };

    pub fn validate(self: *PanelSnappingConfig) void {
        ranges_mod.clamp(PanelSnappingConfig, self);
    }
};

pub const InteractionConfig = struct {
    enableDragging: bool = true,
    animationStyle: types.AnimationStyle = .NoAnimation,
    /// Behind the active client only, even one smaller than its monitor.
    hideTaskbarOverClients: bool = true,
    /// Locks the foreground on a client the app switches to, so no other program takes it until a click, an Alt press or focus leaving EVE.
    blockFocusStealing: bool = true,
    clickTrigger: types.ClickTrigger = .MouseDown,
    clickThrough: bool = false,
    hoverCursor: types.HoverCursor = .Default,
    hoverZoomEnabled: bool = false,
    hoverZoomPercent: u16 = 200,
    hoverZoomAnchor: types.TextPosition = .Center,

    pub const ranges = .{
        .hoverZoomPercent = .{ 110, 1000 },
    };

    pub fn validate(self: *InteractionConfig) void {
        ranges_mod.clamp(InteractionConfig, self);
    }
};

pub const AutoMinimizeConfig = struct {
    enabled: bool = false,
    delayMs: u32 = 5000,
    /// Keep the last-focused EVE client exempt from auto-minimize while EVE itself has no window focused.
    exemptLastActiveOnFocusLoss: bool = true,
    /// Minimize each client the moment it launches; independent of enabled.
    startMinimized: bool = false,

    pub const ranges = .{
        .delayMs = .{ 0, 10000 },
    };

    pub fn validate(self: *AutoMinimizeConfig) void {
        ranges_mod.clamp(AutoMinimizeConfig, self);
    }
};

pub const AutoMovePositionConfig = struct {
    enabled: bool = false,
    moveOnStartup: bool = false,
    verifyIntervalMs: u32 = 2000,
    verifyCount: u8 = 6,

    pub const ranges = .{
        .verifyIntervalMs = .{ 250, 10000 },
        .verifyCount = .{ 0, 30 },
    };

    pub fn validate(self: *AutoMovePositionConfig) void {
        ranges_mod.clamp(AutoMovePositionConfig, self);
    }
};

pub const ExclusionConfig = struct {
    enableShiftClickExclude: bool = true,
    autoMinimizeExcluded: bool = false,
    logoutClearsExclusion: bool = true,
};

pub const CheckMarkConfig = struct {
    /// Off by default, since players often hold Ctrl in game while clicking a thumbnail.
    enableCtrlClickCheck: bool = false,
    logoutClearsCheckMark: bool = true,
};

pub const CloseAllConfig = struct {
    excludeCycleExcludedClients: bool = false,
    excludeLoginScreenClients: bool = false,
};
