//! What outlives a notification on its client: the history, the cycle-to-notified queue, and the alert mute.
const std = @import("std");
const history_mod = @import("history.zig");
const notified_queue_mod = @import("notified_queue.zig");
const dispatch = @import("dispatch.zig");
const alert_effects_mod = @import("alert_effects.zig");

/// App owns it, so a thumbnail set rebuild keeps it all; main thread only.
pub const NotificationCenter = struct {
    /// What the History Panel lists.
    history: history_mod.NotificationHistory = .{},
    /// Who the cycle-to-notified hotkey visits.
    notified_queue: notified_queue_mod.NotifiedQueue = .{},
    /// The latest alert group to show, so its other copies stay silent.
    shown_alert_group: ?u64 = null,
    /// The latest alert group History listed, so its other copies aren't listed again.
    recorded_alert_group: ?u64 = null,
    /// The sound and speech alerts play, and whether they're muted.
    alert_effects: alert_effects_mod.AlertEffects = .{},

    pub fn deinit(self: *NotificationCenter, allocator: std.mem.Allocator) void {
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
};
