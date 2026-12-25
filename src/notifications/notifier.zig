//! Shows notifications on the roster's clients, whether or not a thumbnail set is built.
const std = @import("std");
const window_id = @import("../platform/window_id.zig");
const config_mod = @import("../config.zig");
const auto_colors_mod = @import("../clients/auto_colors.zig");
const roster_mod = @import("../clients/roster.zig");
const intel_mod = @import("../map/intel.zig");
const dispatch = @import("dispatch.zig");
const alert_effects_mod = @import("alert_effects.zig");
const notification_mod = @import("notification.zig");
const universe = @import("../map/universe.zig");
const log = @import("../log.zig");

const AutoColorStore = auto_colors_mod.AutoColorStore;
const Roster = roster_mod.Roster;
const WindowId = window_id.WindowId;
const slog = log.Scoped("notification");

/// Made by App.notifier and safe to copy, as it only points into App, which outlives it; main thread only.
pub const Notifier = struct {
    allocator: std.mem.Allocator,
    /// Borrowed from App's ProfileStore: the live profile.
    config: *const config_mod.Config,
    /// Borrowed from App.
    auto_colors: *AutoColorStore,
    records: dispatch.Records,
    /// Borrowed from App's NotificationCenter.
    alert_effects: *alert_effects_mod.AlertEffects,
    /// Borrowed from App.
    roster: *Roster,
    /// Borrowed from App; listIntel lists reports in its history.
    intel: *intel_mod.Intel,

    /// Subject to that type's notification settings.
    pub fn notify(self: *const Notifier, window: WindowId, notification: notification_mod.Notification) void {
        const client = self.roster.mutableByWindow(window) orelse {
            slog.debug("No client for window 0x{x} to notify", .{window.toInt()});
            return;
        };
        dispatch.notify(self.context(), client, notification);
    }

    /// For a global user action: kept out of history, and its sound and speech play once.
    pub fn notifyAll(self: *const Notifier, notification: notification_mod.Notification) void {
        dispatch.notifyAll(self.context(), self.roster.clients.items, notification);
    }

    /// For the Intel Panel, which lists every report; `message` is copied.
    pub fn listIntel(self: *const Notifier, system: universe.SystemIndex, message: []const u8, is_clear: bool) void {
        dispatch.listIntel(self.context(), &self.intel.history, self.roster.clients.items, system, message, is_clear);
    }

    /// Empties the History Panel's list and the Intel Panel's.
    pub fn clearHistories(self: *const Notifier) void {
        self.records.history.clear();
        self.intel.history.clear();
    }

    pub fn showTest(self: *const Notifier, notification_type: notification_mod.Kind, type_config: config_mod.Alert) !void {
        try dispatch.showTest(self.context(), self.roster.clients.items, notification_type, type_config);
    }

    /// The dialog's Test Voice: a sample alert spoken with `settings`' voice, which may not be saved yet; ignores the mute.
    pub fn testVoice(self: *const Notifier, settings: *const config_mod.Notifications) void {
        var text_buffer: [notification_mod.TEXT_MAX]u8 = undefined;
        const text = notification_mod.text(notification_mod.sample(.fleet_invite), .{}, notification_mod.SAMPLE_CHARACTER, &text_buffer);
        const spoken_name: ?[]const u8 = if (settings.tts_speak_character_name) notification_mod.SAMPLE_CHARACTER else null;
        self.alert_effects.playUnmuted(settings, .{ .tts_enabled = true }, text, spoken_name, false);
    }

    fn context(self: *const Notifier) dispatch.Context {
        return .{
            .allocator = self.allocator,
            .config = self.config,
            .auto_colors = self.auto_colors,
            .records = self.records,
            .alert_effects = self.alert_effects,
            .active_source = self.roster.active,
        };
    }
};
