//! What outlives a notification on its client: the history, the cycle-to-notified queue, the History Panel, and the alert mute.
const std = @import("std");
const config_mod = @import("../config.zig");
const history_mod = @import("history.zig");
const notified_queue_mod = @import("notified_queue.zig");
const dispatch = @import("dispatch.zig");
const alert_effects_mod = @import("alert_effects.zig");
const history_panel = @import("../panels/history_panel.zig");
const panel_host = @import("../panels/panel_host.zig");
const panel_look = @import("../panels/panel_look.zig");

/// App owns it, so a thumbnail set rebuild keeps it all; main thread only.
pub const NotificationCenter = struct {
    /// What the History Panel lists.
    history: history_mod.NotificationHistory = .{},
    /// Who the cycle-to-notified hotkey visits.
    notified_queue: notified_queue_mod.NotifiedQueue = .{},
    panel: history_panel.HistoryPanel = .{},
    /// The latest alert group to show, so its other copies stay silent.
    shown_alert_group: ?u64 = null,
    /// The latest alert group History listed, so its other copies aren't listed again.
    recorded_alert_group: ?u64 = null,
    /// The sound and speech alerts play, and whether they're muted.
    alert_effects: alert_effects_mod.AlertEffects = .{},

    /// Creates the History Panel's window if the context's profile shows it; in place, as the panel borrows the history.
    pub fn start(self: *NotificationCenter, context: panel_host.Context, host: panel_host.Host) void {
        self.panel.start(context, .{ .host = host, .history = &self.history });
    }

    pub fn deinit(self: *NotificationCenter, allocator: std.mem.Allocator) void {
        self.panel.deinit();
        self.notified_queue.deinit(allocator);
    }

    /// For the thumbnail set to record what it shows; valid as long as the center.
    pub fn records(self: *NotificationCenter) dispatch.Records {
        return .{
            .history = &self.history,
            .notified_queue = &self.notified_queue,
            .shown_alert_group = &self.shown_alert_group,
            .recorded_alert_group = &self.recorded_alert_group,
        };
    }

    /// Matches the History Panel to the profile, after a change made in the config dialog or by a new profile.
    pub fn sync(self: *NotificationCenter, context: panel_host.Context) void {
        self.panel.sync(context);
    }

    /// Per tick: redraws the History Panel from the history, or hides it.
    pub fn update(self: *NotificationCenter, config: *const config_mod.Config, presence: panel_look.Presence) void {
        self.panel.update(&self.history, config, presence);
    }
};
