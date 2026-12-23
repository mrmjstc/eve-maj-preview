//! Making the app bundle the default handler of evemajpreview:// links, which its Info.plist declares.
const std = @import("std");
const log = @import("../../log.zig");

const slog = log.Scoped("protocol_handler");

const SCHEME = "evemajpreview";

/// The results native/services.h numbers.
const Outcome = enum(c_int) { not_bundled, already_default, requested, failed, _ };

extern fn services_claim_url_scheme(scheme: [*:0]const u8, done: *const fn (error_text: ?[*:0]const u8) callconv(.c) void) Outcome;

/// macOS has no way to unregister a handler, so turning it off leaves the bundle's claim in place.
pub fn apply(_: std.mem.Allocator, _: std.Io, is_enabled: bool) void {
    if (!is_enabled) return;
    switch (services_claim_url_scheme(SCHEME, onClaimed)) {
        .not_bundled => slog.debug("Not registering the protocol handler outside an .app bundle", .{}),
        .already_default => slog.debug("Protocol handler already registered", .{}),
        .requested => slog.info("Protocol handler missing or registered to another app, registering", .{}),
        .failed, _ => slog.warn("Failed to register the protocol handler for '{s}'", .{SCHEME}),
    }
}

/// Runs on a thread of the system's.
fn onClaimed(error_text: ?[*:0]const u8) callconv(.c) void {
    const reason = error_text orelse return slog.info("Protocol handler registered", .{});
    slog.warn("Failed to make the app the default for '{s}' links: {s}", .{ SCHEME, std.mem.span(reason) });
}
