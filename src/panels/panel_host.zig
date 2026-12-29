//! What App lends the panels and what their windows ask of it, since App owns them and so can't be imported by them.
const std = @import("std");
const panel_window = @import("../platform/panel_window.zig");
const window_id = @import("../platform/window_id.zig");
const config = @import("../config.zig");
const universe = @import("../map/universe.zig");
const roster_mod = @import("../clients/roster.zig");
const exclusions_mod = @import("../clients/exclusions.zig");
const auto_colors_mod = @import("../clients/auto_colors.zig");
const set = @import("../thumbnail/set.zig");

const Roster = roster_mod.Roster;
const Exclusions = exclusions_mod.Exclusions;
const ThumbnailSet = set.ThumbnailSet;

/// What a panel builds its window from, lent by App.
pub const Context = struct {
    allocator: std.mem.Allocator,
    /// Borrowed from App, which outlives every panel.
    store: *config.ProfileStore,
    /// Borrowed from App, which outlives every panel.
    auto_colors: *auto_colors_mod.Store,
    instance: panel_window.Instance,
};

/// Where in the config dialog a panel menu's settings row opens it.
pub const SettingsPage = enum { client_list, history_panel, intel_panel };

/// What a panel's input asks App to do.
pub const Request = union(enum) {
    /// As a thumbnail click does.
    activate: window_id.WindowId,
    /// On the Map Panel, for an Intel Panel row.
    show_system: universe.SystemIndex,
    /// On the Map Panel, for the Intel Panel row the pointer rests on; null once it leaves.
    peek_at: ?universe.SystemIndex,
    /// While the Map Panel's search has the keyboard.
    suspend_hotkeys,
    resume_hotkeys,
    open_settings: SettingsPage,
};

/// App fills it in; main thread only.
pub const Host = struct {
    /// Null outside the run and while a rebuild failed; read each time, as it's rebuilt.
    thumbnail_set: *const fn () ?*ThumbnailSet,
    /// Null outside the run.
    roster: *const fn () ?*const Roster,
    /// Null outside the run; cycle exclusions go by name.
    exclusions: *const fn () ?*const Exclusions,
    run: *const fn (request: Request) void,
};
