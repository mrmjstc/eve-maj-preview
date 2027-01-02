//! What App lends the configuration window and what the window asks of it, since App starts the window and so can't be imported by it.
const std = @import("std");
const mailbox_mod = @import("../platform/mailbox.zig");
const config = @import("../config.zig");
const scout_mod = @import("../clients/scout.zig");
const character_ids_mod = @import("../chatlog/character_ids.zig");
const set = @import("../thumbnail/set.zig");
const notifier_mod = @import("../notifications/notifier.zig");
const panel_host = @import("../panels/panel_host.zig");
const geometry = @import("../util/geometry.zig");
const ore_prices_mod = @import("../activity/ore_prices.zig");
const update = @import("../update.zig");
const install = @import("../update/install.zig");
const command_mod = @import("command.zig");

const Command = command_mod.Command;
const ThumbnailSet = set.ThumbnailSet;

/// How far a live profile edit moves thumbnails; `spaces` reflows only active spaces.
pub const LiveLayout = enum { none, spaces, all };

/// A panel with a window of its own, which the Placement tab draws on its picture of the screen.
pub const Panel = enum { client_list, map, intel, history };

/// Switched off by the user until they undo it or restart the app; no setting shows it.
pub const Paused = struct {
    are_hotkeys_suspended: bool = false,
    /// Alerts neither play their sounds nor speak.
    is_alert_audio_muted: bool = false,
};

/// What the window is built from, lent by App, which outlives every window.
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
    /// Borrowed from App, which hands its results back through DialogHooks.use_fetched_ore_prices.
    ore_prices: *ore_prices_mod.Fetcher,
    /// Borrowed from App, which takes each check's result and then runs the window's update_checked command.
    update_checker: *update.Checker,
    /// Borrowed from App: Update Now's install.
    update_install: *install.Install,
};

/// What the window asks App to do.
pub const Request = union(enum) {
    live_profile_edited: LiveLayout,
    /// While the window records a hotkey.
    suspend_hotkeys_for_recording,
    resume_hotkeys_for_recording,
    /// Ends the user's own suspension; does nothing without one.
    resume_hotkeys,
    /// Does nothing while alert audio isn't muted.
    unmute_alert_audio,
    /// The user closed the window, and the app goes on without it.
    window_closed,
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
    /// Where the panel's window is on the desktop, hidden or not; null while it has none.
    panel_rect: *const fn (panel: Panel) ?geometry.Rect,
    paused: *const fn () Paused,
    /// Commits the profile, restarts what reads settings only at setup, then writes and applies the global settings.
    save: *const fn (save: Save) anyerror!void,
    /// Done before returning, unlike a hotkey's switch; `profile_name` is borrowed for the call.
    switch_profile: *const fn (profile_name: []const u8) anyerror!void,
    run: *const fn (request: Request) void,
};

/// What App asks of the window, which knots/host.zig's init hands back.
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
    /// After an ore price fetch, or for a `stale` one once App has saved its prices; `fetched` is borrowed for the call.
    use_fetched_ore_prices: *const fn (fetched: *const ore_prices_mod.Fetched) void,
    /// For the hotkey field that's recording: a combo Windows acts on before the window sees it, as virtual_keys.combineKey makes it.
    use_captured_key: *const fn (combo: u32) void,
    run_command: *const fn (command: Command) void,
};
