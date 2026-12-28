//! Hands the chatlog worker's findings to what shows them: the roster's systems, the intel pins, alerts and Scout's login times.
const std = @import("std");
const clock = @import("../platform/clock.zig");
const config = @import("../config.zig");
const roster_mod = @import("../clients/roster.zig");
const scout_mod = @import("../clients/scout.zig");
const intel_mod = @import("../map/intel.zig");
const notifier_mod = @import("../notifications/notifier.zig");
const chatlog = @import("../chatlog.zig");
const log = @import("../log.zig");

const slog = log.Scoped("chatlog");

/// Where findings go, made by App for each delivery; main thread only.
pub const Targets = struct {
    /// Borrowed from App.
    roster: *roster_mod.Roster,
    /// Borrowed from App.
    intel: *intel_mod.Intel,
    /// Borrowed from App's ProfileStore: the live profile's, for how a pin shows and how long it lasts.
    intel_settings: *const config.Intel,
    notifier: notifier_mod.Notifier,
    /// Borrowed from App.
    scout: *scout_mod.Scout,
};

/// A finding for a character with no window is dropped.
pub fn deliver(findings: *const chatlog.Findings, io: std.Io, targets: Targets) void {
    const now_ms = clock.Ticks.now().ms;
    for (findings.system_updates.items) |system_update| {
        const client = targets.roster.byName(system_update.character_name) orelse {
            slog.debug("Dropped system update for '{s}': no window", .{system_update.character_name});
            continue;
        };
        targets.roster.updateSystem(client.window, system_update.system_name, system_update.event_timestamp, if (system_update.is_jump) now_ms else null) catch |err| {
            slog.err("Failed to update system name for '{s}': {}", .{ system_update.character_name, err });
        };
    }

    for (findings.notifications.items) |event| {
        const client = targets.roster.byName(event.character_name) orelse {
            slog.debug("Dropped {s} notification for '{s}': no window", .{ @tagName(event.notification.notification_type), event.character_name });
            continue;
        };
        targets.notifier.notify(client.window, event.notification);
    }

    for (findings.intel_sightings.items) |sighting| {
        if (sighting.is_pinned) {
            targets.intel.pin(sighting.system, sighting.message, sighting.is_clear, .{
                .shows_clear = targets.intel_settings.show_clear,
                .lifetime_ms = targets.intel_settings.shrinkMs(),
            }, now_ms);
        }
        if (sighting.is_message_first) {
            targets.notifier.listIntel(.{
                .system = sighting.system,
                .message = sighting.message,
                .is_clear = sighting.is_clear,
                .linked_names = sighting.linked_names,
            });
        }
    }

    const now_seconds = std.Io.Timestamp.now(io, .real).toSeconds();
    for (findings.session_starts.items) |session_start| {
        const window = targets.scout.windowByName(session_start.character_name) orelse {
            slog.debug("Dropped session start for '{s}': no window", .{session_start.character_name});
            continue;
        };
        // The roster takes the backdated time from Scout on its next sync.
        targets.scout.backdateLogin(window, session_start.started_at_seconds, now_seconds);
    }
}
