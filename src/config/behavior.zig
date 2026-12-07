//! Scanning, snapping, click handling, auto-minimize, auto-move, exclusion and check mark settings.
const types = @import("types.zig");
const wire = @import("wire.zig");
const ranges_mod = @import("ranges.zig");

pub const TimerConfig = struct {
    scan_interval_ms: u32 = 50,

    pub const ranges = .{
        .scan_interval_ms = .{ 50, 1000 },
    };

    pub fn validate(self: *TimerConfig) void {
        ranges_mod.clamp(TimerConfig, self);
    }

    pub const Wire = wire.Wire(TimerConfig);
};

pub const SnappingConfig = struct {
    enabled: bool = true,
    threshold: i32 = 10,
    screen_edges: bool = true,
    thumbnail_edges: bool = true,
    panel_edges: bool = true,
    ghost_positions: bool = true,
    show_ghost_position_borders: bool = true,

    pub const ranges = .{
        .threshold = .{ 0, 20 },
    };

    pub fn validate(self: *SnappingConfig) void {
        ranges_mod.clamp(SnappingConfig, self);
    }

    pub const Wire = wire.Wire(SnappingConfig);
};

/// How the client list and the History, Map and Intel panels snap while dragged.
pub const PanelSnappingConfig = struct {
    enabled: bool = true,
    threshold: i32 = 10,
    screen_edges: bool = true,
    panel_edges: bool = true,
    thumbnail_edges: bool = true,

    pub const ranges = .{
        .threshold = .{ 0, 20 },
    };

    pub fn validate(self: *PanelSnappingConfig) void {
        ranges_mod.clamp(PanelSnappingConfig, self);
    }

    pub const Wire = wire.Wire(PanelSnappingConfig);
};

pub const InteractionConfig = struct {
    enable_dragging: bool = true,
    animation_style: types.AnimationStyle = .no_animation,
    /// Behind the active client only, even one smaller than its monitor.
    hide_taskbar_over_clients: bool = true,
    /// Locks the foreground on a client the app switches to, so no other program takes it until a click, an Alt press or focus leaving EVE.
    block_focus_stealing: bool = true,
    click_trigger: types.ClickTrigger = .mouse_down,
    click_through: bool = false,
    hover_cursor: types.HoverCursor = .default,
    hover_zoom_enabled: bool = false,
    hover_zoom_percent: u16 = 200,
    hover_zoom_anchor: types.TextPosition = .center,

    pub const ranges = .{
        .hover_zoom_percent = .{ 110, 1000 },
    };

    pub fn validate(self: *InteractionConfig) void {
        ranges_mod.clamp(InteractionConfig, self);
    }

    pub const Wire = wire.Wire(InteractionConfig);
};

pub const AutoMinimizeConfig = struct {
    enabled: bool = false,
    delay_ms: u32 = 5000,
    /// Keep the last-focused EVE client exempt from auto-minimize while EVE itself has no window focused.
    exempt_last_active_on_focus_loss: bool = true,
    /// Minimize each client the moment it launches; independent of enabled.
    start_minimized: bool = false,

    pub const ranges = .{
        .delay_ms = .{ 0, 10000 },
    };

    pub fn validate(self: *AutoMinimizeConfig) void {
        ranges_mod.clamp(AutoMinimizeConfig, self);
    }

    pub const Wire = wire.Wire(AutoMinimizeConfig);
};

pub const AutoMovePositionConfig = struct {
    enabled: bool = false,
    move_on_startup: bool = false,
    verify_interval_ms: u32 = 2000,
    verify_count: u8 = 6,

    pub const ranges = .{
        .verify_interval_ms = .{ 250, 10000 },
        .verify_count = .{ 0, 30 },
    };

    pub fn validate(self: *AutoMovePositionConfig) void {
        ranges_mod.clamp(AutoMovePositionConfig, self);
    }

    pub const Wire = wire.Wire(AutoMovePositionConfig);
};

pub const ExclusionConfig = struct {
    enable_shift_click_exclude: bool = true,
    auto_minimize_excluded: bool = false,
    logout_clears_exclusion: bool = true,

    pub const Wire = wire.Wire(ExclusionConfig);
};

pub const CheckMarkConfig = struct {
    /// Off by default, since players often hold Ctrl in game while clicking a thumbnail.
    enable_ctrl_click_check: bool = false,
    logout_clears_check_mark: bool = true,

    pub const Wire = wire.Wire(CheckMarkConfig);
};

pub const CloseAllConfig = struct {
    exclude_cycle_excluded_clients: bool = false,
    exclude_login_screen_clients: bool = false,

    pub const Wire = wire.Wire(CloseAllConfig);
};
