//! Keeps the running profile on the places of the monitors connected: recognizes their setup, adding one never seen before, and moves everything when it changes.
const std = @import("std");
const clock = @import("../platform/clock.zig");
const input_state = @import("../platform/input_state.zig");
const vk = @import("../platform/virtual_keys.zig");
const app_mod = @import("../app.zig");
const config = @import("../config.zig");
const monitor_setups = @import("../config/monitor_setups.zig");
const setup_layouts = @import("../eve_settings/setup_layouts.zig");
const monitor_setup = @import("../layout/monitor_setup.zig");
const placement = @import("../layout/placement.zig");
const setup_watch = @import("setup_watch.zig");
const log = @import("../log.zig");

const App = app_mod.App;
const Description = monitor_setups.Description;
const slog = log.Scoped("monitors");

/// How often monitors that seem unchanged are identified again, since one can be swapped for another of its size.
const IDENTIFY_INTERVAL_MS = 10_000;

pub const Tracker = struct {
    watch: setup_watch.Watch = .{},
    /// The monitors' places when they were last identified.
    identified_screens: placement.Screens = .{},
    identified_at: clock.Ticks = .{},
};

/// At startup, and after the profile or the global settings were replaced, before anything is placed: waits for nothing.
pub fn sync(app: *App) void {
    if (!app.global_settings.remember_places_per_setup) {
        app.setups = .{};
        app.global_settings.setup_in_use = null;
        app.store.leaveSetup() catch |err| {
            slog.err("Failed to stop keeping places per monitor setup: {}", .{err});
        };
        return;
    }
    var arena: std.heap.ArenaAllocator = .init(app.allocator);
    defer arena.deinit();
    const connected = identify(arena.allocator());
    // One already in use stays, even as monitors change, since follow is about to deal with those.
    const setup = app.global_settings.setup_in_use orelse (connected orelse return).setup;
    _ = app.store.useSetup(setup) catch |err| {
        slog.err("Failed to switch the profile to the monitor setup in use: {}", .{err});
        return;
    };
    app.global_settings.setup_in_use = setup;
    const description = connected orelse return;
    if (description.setup.eql(setup)) register(app, description);
}

/// Once a second: moves everything to its place on newly connected monitors once they've stayed; returns whether a change is still under way, when nothing should be placed.
pub fn follow(app: *App) bool {
    if (!app.global_settings.remember_places_per_setup) return false;
    const now: clock.Ticks = .now();
    const screens: placement.Screens = .current();
    const tracker = &app.setups;
    const is_recent = now.elapsedSince(tracker.identified_at) < IDENTIFY_INTERVAL_MS;
    if (is_recent and !tracker.watch.isPending() and screens.eql(&tracker.identified_screens)) return false;

    var arena: std.heap.ArenaAllocator = .init(app.allocator);
    defer arena.deinit();
    const connected = identify(arena.allocator());
    tracker.identified_screens = screens;
    tracker.identified_at = now;
    const seen = if (connected) |description| description.setup else null;
    const should_switch = tracker.watch.observe(seen, app.global_settings.setup_in_use, now);
    if (!should_switch) return tracker.watch.isPending();
    // What's being dragged would jump out from under the cursor; the next call tries again.
    if (isPointerBusy(app)) return true;
    switchTo(app, connected orelse return false);
    return false;
}

/// After a Save: drops the places every profile keeps, and the copy rules' window layouts, for the setups of `before` the user deleted.
pub fn forgetDeleted(app: *App, before: []const config.MonitorSetup) void {
    for (before) |known| {
        if (monitor_setups.indexOf(app.global_settings.monitor_setups.items, known.setup) != null) continue;
        slog.info("Deleted monitor setup {x:0>16}", .{known.setup.value});
        app.store.forgetSetup(known.setup);
        config.forgetSetupInProfiles(app.allocator, app.io, known.setup, app.store.saved.profile_name) catch |err| {
            slog.err("Failed to drop the deleted monitor setup's places from every profile: {}", .{err});
        };
        setup_layouts.forgetSetup(app.io, known.setup);
    }
}

fn identify(arena: std.mem.Allocator) ?Description {
    return monitor_setup.connected(arena) catch |err| {
        slog.err("Failed to identify the monitors: {}", .{err});
        return null;
    };
}

fn isPointerBusy(app: *const App) bool {
    if (input_state.isKeyDown(vk.VK_LBUTTON) or input_state.isKeyDown(vk.VK_RBUTTON)) return true;
    const thumbnail_set = app.rebuilt.thumbnail_set orelse return false;
    return thumbnail_set.draggedSource() != null;
}

fn switchTo(app: *App, description: Description) void {
    const outcome = app.store.useSetup(description.setup) catch |err| {
        slog.err("Failed to switch to the places of the monitors connected now: {}", .{err});
        return;
    };
    app.global_settings.setup_in_use = description.setup;
    app.setups.watch = .{};
    register(app, description);
    slog.info("Switched to monitor setup {x:0>16} (places {t})", .{ description.setup.value, outcome });
    if (app.dialog) |dialog| dialog.follow_setup_switch();

    if (app.rebuilt.thumbnail_set) |thumbnail_set| thumbnail_set.hideHoverZoom();
    app.syncPanels();
    app.restyleThumbnails(.all);
    // Places copied from other monitors are no better than where a client already is.
    if (outcome == .loaded) app.persistent.auto_move.moveAllFor(.setup_change, &app.store.live, &app.global_settings, app.scout.eveWindows());
}

/// Adds a setup never seen before, to the open configuration window's settings too, whose Save would otherwise drop it.
fn register(app: *App, description: Description) void {
    const is_new = app.global_settings.addSetup(description) catch |err| {
        slog.err("Failed to add a new monitor setup: {}", .{err});
        return;
    };
    if (is_new) {
        // Not its name, as a tablet used as a monitor is often named after its owner.
        slog.info("Found a new monitor setup {x:0>16} of {d} monitor(s)", .{ description.setup.value, description.monitors.len });
        app.global_settings.save(app.io) catch |err| {
            slog.warn("Failed to save the new monitor setup: {}", .{err});
        };
    }
    const setup = app.global_settings.currentSetup() orelse return;
    if (app.dialog) |dialog| dialog.add_setup(setup);
}
