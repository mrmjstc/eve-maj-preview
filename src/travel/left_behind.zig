//! The travel check that alerts characters left behind in another system when the group moves on.
const clock = @import("../platform/clock.zig");
const exclusions_mod = @import("../clients/exclusions.zig");
const notifier_mod = @import("../notifications/notifier.zig");
const schedule = @import("../util/schedule.zig");
const stragglers = @import("stragglers.zig");
const log = @import("../log.zig");

const Exclusions = exclusions_mod.Exclusions;
const Notifier = notifier_mod.Notifier;
const slog = log.Scoped("left_behind");

const CHECK_INTERVAL_MS = 2000;

/// Paces the check to once every CHECK_INTERVAL_MS.
pub const Checker = struct {
    last_check: clock.Ticks = .{},

    /// Main thread, each tick.
    pub fn checkIfDue(self: *Checker, notifier: *const Notifier, exclusions: *const Exclusions, tick_start: clock.Ticks, tick_interval_ms: u32) void {
        if (!schedule.isDue(tick_start.elapsedSince(self.last_check), CHECK_INTERVAL_MS, tick_interval_ms)) return;
        self.last_check = tick_start;
        check(notifier, exclusions, tick_start);
    }
};

/// Flags the notifier's clients behind the group's current system by more than config.travel.window_seconds.
fn check(notifier: *const Notifier, exclusions: *const Exclusions, now: clock.Ticks) void {
    const travel = &notifier.config.travel;
    if (!travel.enabled or !notifier.config.allowsTravelMode()) return;

    const allocator = notifier.allocator;
    const clients = notifier.roster.clients.items;
    const travelers = allocator.alloc(stragglers.Traveler, clients.len) catch |err| {
        slog.warn("Failed to check for characters left behind: {}", .{err});
        return;
    };
    defer allocator.free(travelers);
    for (clients, travelers) |*client, *traveler| {
        traveler.* = .{
            .system_name = client.system_name,
            .last_jump_ms = client.travel.last_jump_ms,
            .is_excluded = exclusions.contains(client.character_name),
        };
    }

    const group_system = stragglers.groupSystem(travel, travelers, now.ms) orelse return;
    for (clients, travelers) |*client, traveler| {
        if (!stragglers.isLeftBehind(traveler, group_system) or client.travel.alert_fired) continue;
        client.travel.alert_fired = true;
        notifier.notify(client.window, .{ .notification_type = .travel_left_behind, .source = client.system_name, .target = group_system });
    }
}
