//! What App lends the configuration window and what the window asks of it, since App starts the window and so can't be imported by it.
const std = @import("std");
const mailbox_mod = @import("../platform/mailbox.zig");
const config = @import("../config.zig");
const scout_mod = @import("../clients/scout.zig");
const character_ids_mod = @import("../chatlog/character_ids.zig");
const character_accounts_mod = @import("../eve_settings/character_accounts.zig");
const layout_copier_mod = @import("../eve_settings/layout_copier.zig");
const set = @import("../thumbnail/set.zig");
const notifier_mod = @import("../notifications/notifier.zig");
const panel_host = @import("../panels/panel_host.zig");
const ore_prices_mod = @import("../activity/ore_prices.zig");
const install = @import("../update/install.zig");

const ThumbnailSet = set.ThumbnailSet;

/// How far a live profile edit moves thumbnails; `spaces` reflows only active spaces.
pub const LiveLayout = enum { none, spaces, all };

/// What the window builds from; App's, which outlives every window.
pub const Context = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    /// Borrowed from App; `live` is what the window edits.
    store: *config.ProfileStore,
    /// Borrowed from App: the running settings, which the window edits through a draft.
    global_settings: *config.Global,
    /// Borrowed from App.
    scout: *const scout_mod.Scout,
    /// Borrowed from App; locks its own map.
    character_ids: *character_ids_mod.CharacterIds,
    /// Borrowed from App, which adds to it as characters log in.
    character_accounts: *const character_accounts_mod.CharacterAccounts,
    /// Borrowed from App, which runs what the window asks of it on its next tick.
    layout_copier: *layout_copier_mod.LayoutCopier,
    /// Borrowed from App, which hands its results back through DialogHooks.use_fetched_ore_prices.
    ore_prices: *ore_prices_mod.Fetcher,
    /// Borrowed from App: Update Now's install.
    update_install: *install.Install,
};

/// What the window asks App to do.
pub const Request = union(enum) {
    live_profile_edited: LiveLayout,
    /// While the window records a hotkey.
    suspend_hotkeys_for_recording,
    resume_hotkeys_for_recording,
    /// The app's exit, once the window has closed for it.
    quit,
};

/// What a Save hands App.
pub const Save = struct {
    is_profile_dirty: bool,
    /// Borrowed; App adopts a copy, so it's left as it was whether or not the save fails.
    global_draft: ?*const config.Global,
};

/// App fills it in; main thread only.
pub const Host = struct {
    /// Null outside the run and while a rebuild failed; read each time, as it's rebuilt.
    thumbnail_set: *const fn () ?*ThumbnailSet,
    /// Null outside the run.
    notifier: *const fn () ?notifier_mod.Notifier,
    /// Where commands are posted; null until App.start.
    mailbox: *const fn () ?mailbox_mod.Mailbox,
    /// Commits the profile, restarts what reads settings only at setup, then writes and applies the global settings.
    save: *const fn (save: Save) anyerror!void,
    /// Done before returning, unlike a hotkey's switch; `profile_name` is borrowed for the call.
    switch_profile: *const fn (profile_name: []const u8) anyerror!void,
    run: *const fn (request: Request) void,
};

/// What App asks of the window, which knots_host.init hands back.
pub const DialogHooks = struct {
    /// After each tick's thumbnail update, for what the window shows that nothing announces; `scout_result` is borrowed for the call.
    follow_tick: *const fn (scout_result: *const scout_mod.UpdateResult) void,
    is_open: *const fn () bool,
    /// Returns whether the exit waits for the window to close, which then posts the quit itself.
    close_for_exit: *const fn () bool,
    /// The global settings as the window is editing them, else the saved ones.
    live_global: *const fn () *const config.Global,
    /// Opens the window, or brings it forward, on `page`'s tab.
    open_at: *const fn (page: panel_host.SettingsPage) void,
    /// Every finished ore price fetch, a `stale` one only once App has saved it; `fetched` is borrowed for the call.
    use_fetched_ore_prices: *const fn (fetched: *const ore_prices_mod.Fetched) void,
    /// The setup of the monitors in use, for the window's own global settings, whose Save would otherwise drop a new one; `setup` is borrowed for the call.
    add_setup: *const fn (setup: *const config.MonitorSetup) void,
    /// The profile's places are another monitor setup's now, so what was being entered for the last one is dropped.
    follow_setup_switch: *const fn () void,
    /// A knots_command event's payload, unchecked.
    run_command: *const fn (command: usize) void,
};
