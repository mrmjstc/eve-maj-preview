//! The two permissions macOS asks the user for, and the window that shows which are missing.
const std = @import("std");
const native = @import("../platform/macos/native.zig");
const lang = @import("../lang/lang.zig");
const log = @import("../log.zig");

const slog = log.Scoped("permissions");

/// Room for every text of the window in any language.
const TEXTS_SIZE = 4096;

/// Main thread only, as is every global here; what the restart button ends the app with.
var g_quit: ?*const fn () void = null;
var g_should_restart: bool = false;

pub fn areGranted() bool {
    return native.maj_permission_is_granted(.screen_recording) and native.maj_permission_is_granted(.accessibility);
}

/// Whether the app ends to be started again, which the entry point does.
pub fn shouldRestart() bool {
    return g_should_restart;
}

/// Brings the window forward if it's open.
pub fn show(quit: *const fn () void) void {
    g_quit = quit;
    var buffer: [TEXTS_SIZE]u8 = undefined;
    var fixed: std.heap.FixedBufferAllocator = .init(&buffer);
    const shown = texts(fixed.allocator()) catch |err| {
        slog.err("Failed to show the permissions window: {}", .{err});
        return;
    };
    native.maj_permissions_show(shown, onRestart);
}

fn texts(arena: std.mem.Allocator) !native.PermissionTexts {
    return .{
        .title = "EVE-Maj Preview",
        .introduction = try terminated(arena, lang.text("EVE-Maj Preview needs both of these, which you turn on in System Settings.")),
        .names = .{ try terminated(arena, lang.text("Screen Recording")), try terminated(arena, lang.text("Accessibility")) },
        .reasons = .{
            try terminated(arena, lang.text("Shows live previews of your clients and reads their characters' names. Takes effect after a restart.")),
            try terminated(arena, lang.text("Switches between your clients and listens for your hotkeys.")),
        },
        .stale = try terminated(arena, lang.text("Already switched on there? Remove EVE-Maj Preview from the list with the minus button, then click Open Settings again.")),
        .grant = try terminated(arena, lang.text("Open Settings")),
        .granted = try terminated(arena, lang.text("Granted")),
        .restart = try terminated(arena, lang.text("Restart EVE-Maj Preview")),
        .close = try terminated(arena, lang.text("Close")),
    };
}

fn terminated(arena: std.mem.Allocator, text: []const u8) ![*:0]const u8 {
    return (try arena.dupeSentinel(u8, text, 0)).ptr;
}

fn onRestart() callconv(.c) void {
    const quit = g_quit orelse return;
    g_should_restart = true;
    quit();
}
