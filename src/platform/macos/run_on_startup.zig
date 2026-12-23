//! Starting the app at login as a macOS login item, which only an app bundle can be.
const std = @import("std");
const log = @import("../../log.zig");

const slog = log.Scoped("run_on_startup");

pub const STARTS_WITH_WINDOWS = false;

/// Room for a system error's description.
const ERROR_TEXT_SIZE = 256;

/// The login item results native/services.h numbers.
const Outcome = enum(c_int) { not_bundled, unchanged, registered, unregistered, needs_approval, failed, _ };

extern fn services_set_login_item(is_enabled: bool, error_text: [*]u8, error_capacity: usize) Outcome;

pub fn apply(_: std.mem.Allocator, _: std.Io, is_enabled: bool) void {
    var error_text: [ERROR_TEXT_SIZE]u8 = @splat(0);
    switch (services_set_login_item(is_enabled, &error_text, error_text.len)) {
        .not_bundled => if (is_enabled) {
            slog.warn("Failed to start the app at login: it isn't running from an .app bundle", .{});
        } else {
            slog.debug("No login item to remove outside an .app bundle", .{});
        },
        .unchanged => {},
        .registered => slog.info("Added the app to the login items", .{}),
        .unregistered => slog.info("Removed the app from the login items", .{}),
        .needs_approval => slog.warn("Failed to start the app at login: it's turned off in System Settings, under General, Login Items", .{}),
        .failed, _ => slog.err("Failed to change the login item: {s}", .{std.mem.sliceTo(&error_text, 0)}),
    }
}
