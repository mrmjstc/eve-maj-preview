//! Minimizing and restoring EVE clients as the profile's Animation Style asks.
const window_id = @import("../platform/window_id.zig");
const config_mod = @import("../config.zig");
const roster = @import("roster.zig");
const log = @import("../log.zig");

const slog = log.Scoped("animation");

/// Logs its own failure.
pub fn minimizeClient(config: *const config_mod.Config, window: window_id.WindowId) void {
    window.minimize(transitionOf(config)) catch |err| slog.warn("Failed to minimize window {x}: {}", .{ window.toInt(), err });
}

/// At exit, since clients would otherwise stay without their animation after the app has gone.
pub fn restoreAll(clients: []const roster.Client) void {
    for (clients) |client| client.window.restoreAnimation();
}

pub fn transitionOf(config: *const config_mod.Config) window_id.Transition {
    return switch (config.interaction.animation_style) {
        .original_animation => .system,
        .no_animation => .instant,
    };
}
