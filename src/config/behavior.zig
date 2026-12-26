//! Scanning, snapping, click handling, auto-minimize, auto-move, exclusion, check mark and Close All settings.
const std = @import("std");
const types = @import("types.zig");
const wire = @import("wire.zig");
const ranges_mod = @import("ranges.zig");

pub const Timer = struct {
    scan_interval_ms: u32 = 50,

    pub const ranges = .{
        .scan_interval_ms = .{ 50, 1000 },
    };

    pub fn validate(self: *Timer) void {
        ranges_mod.clamp(Timer, self);
    }

    pub const Wire = wire.Wire(Timer);
};

pub const Snapping = struct {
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

    pub fn validate(self: *Snapping) void {
        ranges_mod.clamp(Snapping, self);
    }

    pub const Wire = wire.Wire(Snapping);
};

/// How the client list and the History, Map and Intel panels snap while dragged.
pub const PanelSnapping = struct {
    enabled: bool = true,
    threshold: i32 = 10,
    screen_edges: bool = true,
    panel_edges: bool = true,
    thumbnail_edges: bool = true,

    pub const ranges = .{
        .threshold = .{ 0, 20 },
    };

    pub fn validate(self: *PanelSnapping) void {
        ranges_mod.clamp(PanelSnapping, self);
    }

    pub const Wire = wire.Wire(PanelSnapping);
};

pub const Interaction = struct {
    enable_dragging: bool = true,
    animation_style: types.AnimationStyle = .no_animation,
    /// Keeps the taskbar behind whichever client is active, even one that doesn't fill its monitor.
    hide_taskbar_over_clients: bool = true,
    /// Windows shows a peeked client over every window, the topmost thumbnails included.
    block_taskbar_peek: bool = true,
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

    pub fn validate(self: *Interaction) void {
        ranges_mod.clamp(Interaction, self);
    }

    pub const Wire = wire.Wire(Interaction);
};

pub const AutoMinimize = struct {
    enabled: bool = false,
    delay_ms: u32 = 5000,
    /// Keep the last-focused EVE client exempt from auto-minimize while EVE itself has no window focused.
    exempt_last_active_on_focus_loss: bool = true,
    /// Minimize each client the moment it launches; independent of enabled.
    start_minimized: bool = false,

    pub const ranges = .{
        .delay_ms = .{ 0, 10000 },
    };

    pub fn validate(self: *AutoMinimize) void {
        ranges_mod.clamp(AutoMinimize, self);
    }

    pub const Wire = wire.Wire(AutoMinimize);
};

pub const AutoMovePosition = struct {
    enabled: bool = false,
    move_on_startup: bool = false,
    /// Every move to a saved position also gives the window its saved size, where one was saved.
    restores_size: bool = false,
    verify_interval_ms: u32 = 2000,
    verify_count: u8 = 6,

    pub const ranges = .{
        .verify_interval_ms = .{ 250, 10000 },
        .verify_count = .{ 0, 30 },
    };

    pub fn validate(self: *AutoMovePosition) void {
        ranges_mod.clamp(AutoMovePosition, self);
    }

    pub const Wire = wire.Wire(AutoMovePosition);
};

pub const Exclusion = struct {
    enable_shift_click_exclude: bool = true,
    auto_minimize_excluded: bool = false,
    logout_clears_exclusion: bool = true,

    pub const Wire = wire.Wire(Exclusion);
};

pub const CheckMark = struct {
    /// Off by default, since players often hold Ctrl in game while clicking a thumbnail.
    enable_ctrl_click_check: bool = false,
    logout_clears_check_mark: bool = true,

    pub const Wire = wire.Wire(CheckMark);
};

pub const CloseAll = struct {
    exclude_cycle_excluded_clients: bool = false,
    exclude_login_screen_clients: bool = false,

    pub const Wire = wire.Wire(CloseAll);
};

const testing = std.testing;

test "every behavior section's defaults sit inside its ranges" {
    inline for (.{ Timer, Snapping, PanelSnapping, Interaction, AutoMinimize, AutoMovePosition }) |Section| {
        var section: Section = .{};
        section.validate();
        try testing.expectEqualDeep(Section{}, section);
    }
}
