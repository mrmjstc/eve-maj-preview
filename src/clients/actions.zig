//! Actions on EVE clients: minimizing, closing, and moving them to saved positions.
const std = @import("std");
const monitor_id = @import("../platform/monitor_id.zig");
const window_id = @import("../platform/window_id.zig");
const geometry = @import("../util/geometry.zig");
const config_mod = @import("../config.zig");
const scout = @import("scout.zig");
const roster = @import("roster.zig");
const animation = @import("animation.zig");
const exclusions_mod = @import("exclusions.zig");
const notifier_mod = @import("../notifications/notifier.zig");
const strings = @import("../util/strings.zig");
const log = @import("../log.zig");

const WindowId = window_id.WindowId;
const slog = log.Scoped("actions");

/// Kept clear of the screen edges so a restored window's title bar stays grabbable.
const SCREEN_EDGE_MARGIN: i32 = 30;

pub const GroupAction = enum { minimize, close };

pub fn minimizeAllClients(eve_windows: []const scout.EveWindow, config: *const config_mod.Config) void {
    slog.info("Minimizing all EVE clients (hotkey action)", .{});

    var minimized_count: usize = 0;
    for (eve_windows) |eve_window| {
        if (!eve_window.is_eve_client or !eve_window.window.exists()) continue;

        animation.minimizeClient(config, eve_window.window);
        minimized_count += 1;
        slog.debug("Minimized: {s}", .{eve_window.character_name});
    }

    if (minimized_count > 0) {
        slog.info("Minimized {} EVE client(s)", .{minimized_count});
    } else {
        slog.debug("No EVE clients to minimize", .{});
    }
}

/// Onto the title bar's monitor when that title bar would be off every screen, or its corner sits on a monitor of another scale.
pub fn clampOntoScreen(position: config_mod.Position) config_mod.Position {
    // Inside the title bar, since saved corners include the invisible resize border and can sit just off a screen edge.
    const probe: geometry.Point = .{ .x = position.x +| SCREEN_EDGE_MARGIN, .y = position.y +| SCREEN_EDGE_MARGIN };
    const monitor = monitor_id.MonitorId.nearestTo(probe) orelse return position;
    const monitor_rect = monitor.rect() orelse return position;
    // The nearest monitor holds the probe unless it's off every screen.
    if (!monitor_rect.containsPoint(probe)) return clampToRect(position, monitor_rect);

    // Windows rescales a DPI-unaware window's position when its corner lands on a monitor of another scale.
    const corner_monitor = monitor_id.MonitorId.nearestTo(.{ .x = position.x, .y = position.y }) orelse return position;
    if (corner_monitor == monitor or corner_monitor.dpi() == monitor.dpi()) return position;
    return clampToRect(position, monitor_rect);
}

/// After the roster's sync, if the profile starts clients minimized; ignores exclude_from_minimize, as a new client has no character yet.
pub fn minimizeJoined(config: *const config_mod.Config, clients: []const roster.Client) void {
    if (!config.auto_minimize.start_minimized or !config.allowsAutoMinimize()) return;
    for (clients) |client| {
        if (!client.is_eve_client or client.last_sync != .joined) continue;
        animation.minimizeClient(config, client.window);
        slog.info("Started a new client minimized", .{});
    }
}

/// Restores a minimized or maximized window first.
pub fn moveClientToPosition(config: *const config_mod.Config, window: WindowId, position: config_mod.Position) void {
    if (!window.exists()) return;
    window.restore(animation.transitionOf(config)) catch |err| slog.warn("Failed to restore window {x}, moving it as is: {}", .{ window.toInt(), err });
    const clamped = clampOntoScreen(position);
    window.moveTo(.{ .x = clamped.x, .y = clamped.y }) catch |err| slog.warn("Failed to move window {x}: {}", .{ window.toInt(), err });
}

/// Tells `notifier` about each client moved.
pub fn moveAllClientsToSavedPositions(eve_windows: []const scout.EveWindow, config: *const config_mod.Config, notifier: *const notifier_mod.Notifier) void {
    slog.info("Moving all EVE clients to saved positions", .{});

    var moved_count: usize = 0;
    for (eve_windows) |eve_window| {
        if (!eve_window.is_eve_client or config.isExcludedFromAutoMove(eve_window.character_name)) continue;
        const position = config.characterWindowPosition(eve_window.character_name) orelse continue;
        moveClientToPosition(config, eve_window.window, position);
        notifier.notify(eve_window.window, .{ .notification_type = .saved_position_move });
        moved_count += 1;
        slog.debug("Moved {s} to saved position ({}, {})", .{ eve_window.character_name, position.x, position.y });
    }

    if (moved_count > 0) {
        slog.info("Moved {} EVE client(s) to saved positions", .{moved_count});
    } else {
        slog.debug("No EVE clients have a saved position", .{});
    }
}

pub fn closeAllClients(eve_windows: []const scout.EveWindow, config: *const config_mod.Config, exclusions: *const exclusions_mod.Exclusions) void {
    slog.info("Closing all EVE clients (hotkey action)", .{});

    var closed_count: usize = 0;
    var excluded_count: usize = 0;

    for (eve_windows) |eve_window| {
        if (!eve_window.is_eve_client or !eve_window.window.exists()) continue;

        if (config.isExcludedFromCloseAll(eve_window.character_name)) {
            slog.debug("Skipping excluded character: {s}", .{eve_window.character_name});
            excluded_count += 1;
            continue;
        }

        if (config.close_all.exclude_cycle_excluded_clients and exclusions.contains(eve_window.character_name)) {
            slog.debug("Skipping cycle-excluded character: {s}", .{eve_window.character_name});
            excluded_count += 1;
            continue;
        }

        if (config.close_all.exclude_login_screen_clients and scout.isGenericCharacterName(eve_window.character_name)) {
            slog.debug("Skipping login-screen client (window {x})", .{eve_window.window.toInt()});
            excluded_count += 1;
            continue;
        }

        if (closeClient(eve_window)) closed_count += 1;
    }

    if (closed_count > 0) {
        slog.info("Sent close message to {} EVE client(s) ({} excluded)", .{ closed_count, excluded_count });
    } else if (excluded_count > 0) {
        slog.info("No clients closed - all {} client(s) are excluded", .{excluded_count});
    } else {
        slog.debug("No EVE clients to close", .{});
    }
}

/// Minimizes or closes the group's running members; ignores the Close All exclusions, since the group's members were picked for it.
pub fn applyToGroup(eve_windows: []const scout.EveWindow, config: *const config_mod.Config, groups: []const config_mod.HotkeyGroup, group_index: usize, action: GroupAction) void {
    if (group_index >= groups.len) {
        slog.err("Failed to {s} group: index {} is out of range", .{ @tagName(action), group_index });
        return;
    }
    const group = &groups[group_index];
    var name_buffer: [config_mod.HotkeyGroup.DISPLAY_NAME_SIZE]u8 = undefined;
    const group_name = group.displayName(&name_buffer, group_index);

    var applied_count: usize = 0;
    for (eve_windows) |eve_window| {
        if (!eve_window.is_eve_client or !eve_window.window.exists()) continue;
        if (strings.indexOfString(group.characters.items, eve_window.character_name) == null) continue;
        switch (action) {
            .minimize => animation.minimizeClient(config, eve_window.window),
            .close => if (!closeClient(eve_window)) continue,
        }
        applied_count += 1;
    }

    if (applied_count > 0) {
        const done = switch (action) {
            .minimize => "Minimized",
            .close => "Sent close message to",
        };
        slog.info("{s} {} EVE client(s) in group '{s}'", .{ done, applied_count, group_name });
    } else {
        slog.info("No running clients in group '{s}' to {s}", .{ group_name, @tagName(action) });
    }
}

/// Logs its own failure; returns whether the close was sent.
pub fn closeClient(eve_window: scout.EveWindow) bool {
    eve_window.window.requestClose() catch |err| {
        slog.warn("Failed to send close to '{s}': {}", .{ eve_window.character_name, err });
        return false;
    };
    slog.debug("Closing: {s}", .{eve_window.character_name});
    return true;
}

fn clampToRect(position: config_mod.Position, rect: geometry.Rect) config_mod.Position {
    const max_x = @max(rect.left, rect.right - SCREEN_EDGE_MARGIN);
    const max_y = @max(rect.top, rect.bottom - SCREEN_EDGE_MARGIN);
    return .{
        .x = std.math.clamp(position.x, rect.left, max_x),
        .y = std.math.clamp(position.y, rect.top, max_y),
    };
}
