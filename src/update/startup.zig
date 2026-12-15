//! The update check each entry point starts, and the release Auto-Update installs before the App shows anything.
const std = @import("std");
const build_options = @import("build_options");
const mailbox = @import("../platform/mailbox.zig");
const splash = @import("../platform/splash.zig");
const config = @import("../config.zig");
const knots_host = @import("../dialog/knots/host.zig");
const update = @import("../update.zig");
const install = @import("install.zig");
const detached = @import("../util/detached.zig");
const log = @import("../log.zig");

const slog = log.Scoped("update");

/// Nothing shows while it waits, so a slow network barely holds up startup; Update Now offers what a late check finds.
const CHECK_WAIT_MS = 3000;

/// How a WaitUntil ended.
pub const WaitEnd = enum {
    met,
    timed_out,
    /// The main loop was asked to quit, which ends this copy.
    quit,
};

/// The entry point's wait for `is_done`, keeping its windows answering; a null `timeout_ms` waits as long as it takes.
pub const WaitUntil = *const fn (io: std.Io, is_done: *const fn () bool, timeout_ms: ?u64) WaitEnd;

/// Before the App starts: true once this copy should exit, as a newer release has taken over.
/// `app_mailbox`: where the install posts its progress.
/// `is_after_update`: this copy is the one an update just started, so it installs nothing.
pub fn installBeforeStart(allocator: std.mem.Allocator, io: std.Io, app_mailbox: mailbox.Mailbox, settings: *config.Global, is_after_update: bool, wait_until: WaitUntil) bool {
    if (settings.disable_update_checks) {
        slog.info("Update checks are disabled", .{});
        return false;
    }
    detached.spawn(update.checkForUpdatesBackground, .{ allocator, io, settings.update_channel == .dev }) catch |err| {
        slog.warn("Failed to start update check thread: {}", .{err});
        return false;
    };
    // A release that still reads as newer once installed would otherwise restart the app over and over.
    if (is_after_update or !settings.auto_update) return false;
    return installFound(allocator, io, app_mailbox, settings, wait_until);
}

/// True once this copy should exit.
fn installFound(allocator: std.mem.Allocator, io: std.Io, app_mailbox: mailbox.Mailbox, settings: *config.Global, wait_until: WaitUntil) bool {
    switch (wait_until(io, isCheckFinished, CHECK_WAIT_MS)) {
        .met => {},
        .timed_out => {
            slog.info("Starting before the update check finished; Update Now offers what it finds", .{});
            return false;
        },
        .quit => return true,
    }
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    const found = update.g_update_status.cloneFound(io, arena.allocator()) orelse return false;
    // Still offered after restarting into it, so installing again would repeat at every start.
    if (std.mem.eql(u8, found.version, settings.last_auto_update_version)) {
        slog.warn("Failed to update to '{s}' at startup: v{s} is still running after it was installed, so only Update Now offers it", .{ found.version, build_options.version });
        return false;
    }
    slog.info("Installing {s} before starting", .{found.version});
    // Left up as this copy exits, since the new one shows none.
    splash.show();
    // HTTP timeouts bound the download, so the wait needs no limit of its own.
    const end: WaitEnd = if (knots_host.installAtStartup(app_mailbox, found, install.detectKind())) wait_until(io, showInstallProgress, null) else .met;
    if (!knots_host.hasHandedOver()) {
        splash.close();
        return end == .quit;
    }
    // Saved before this copy lets go of the single instance, which the new copy waits on before reading settings.
    settings.saveLastAutoUpdateVersion(io, found.version) catch |err| {
        slog.warn("Failed to record '{s}' as installed, so if it didn't take it installs again next start: {}", .{ found.version, err });
    };
    return true;
}

fn isCheckFinished() bool {
    return update.g_update_status.checks_finished.load(.acquire) > 0;
}

/// Colours the splash in as the install gets further; true once the install stops or hands over.
fn showInstallProgress() bool {
    splash.showProgress(knots_host.installDoneFraction());
    return knots_host.hasHandedOver() or !knots_host.isInstalling();
}
