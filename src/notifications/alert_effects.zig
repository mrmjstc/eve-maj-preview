//! The speech and sound a notification plays alongside its popup.
const std = @import("std");
const config = @import("../config.zig");
const rules = @import("rules.zig");
const tts = @import("tts.zig");
const sound = @import("sound.zig");
const log = @import("../log.zig");

const slog = log.Scoped("alert_effects");

/// App's Center owns it; main thread only.
pub const AlertEffects = struct {
    /// Session-only, never saved to the profile.
    is_muted: bool = false,

    pub fn toggleMuted(self: *AlertEffects) void {
        self.is_muted = !self.is_muted;
        slog.info("Audio alerts {s}", .{if (self.is_muted) "muted" else "unmuted"});
    }

    /// Speaks the popup's phrase and plays its sound unless muted; `is_minor` ones are dropped first when they back up.
    pub fn play(self: *const AlertEffects, notification_config: *const config.Notifications, alert: config.Alert, text: []const u8, spoken_name: ?[]const u8, is_minor: bool) void {
        if (self.is_muted) return;
        self.playUnmuted(notification_config, alert, text, spoken_name, is_minor);
    }

    /// play, ignoring the mute, for the config dialog's Test Notification.
    pub fn playUnmuted(_: *const AlertEffects, notification_config: *const config.Notifications, alert: config.Alert, text: []const u8, spoken_name: ?[]const u8, is_minor: bool) void {
        if (alert.tts_enabled) {
            tts.setVoiceSettings(notification_config.tts_volume, notification_config.tts_rate);
            if (spoken_name) |name| {
                var speak_buffer: [256]u8 = undefined;
                const spoken = std.mem.print(&speak_buffer, "{s}, {s}", .{ name, text }) catch |err| blk: {
                    slog.warn("Failed to fit '{s}' into the spoken alert, speaking it without: {}", .{ name, err });
                    break :blk text;
                };
                tts.speakAlert(spoken, notification_config.tts_max_waiting, is_minor);
            } else {
                tts.speakAlert(text, notification_config.tts_max_waiting, is_minor);
            }
        }

        if (alert.sound_enabled) {
            if (alert.sound_path) |path| {
                sound.playAlert(path, alert.sound_volume, is_minor);
            }
        }
    }
};

/// Stops the speech or sound thread once no alert in `profile` uses it, whether or not alerts are muted.
pub fn releaseUnused(profile: *const config.Config) void {
    const settings = &profile.notifications;
    const chat_rules = profile.chat_alerts.items;
    const is_intel_muted = profile.intel_panel.mute_sounds;
    if (tts.isRunning() and !rules.hasAudibleAlert(settings, chat_rules, is_intel_muted, .speech)) tts.stopIfIdle();
    if (sound.isRunning() and !rules.hasAudibleAlert(settings, chat_rules, is_intel_muted, .sound)) sound.stopIfIdle();
}
