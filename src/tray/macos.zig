//! macOS's menu bar icon, whose menu AppKit draws from what `menu.zig` lists as it opens.
const std = @import("std");
const native = @import("../platform/macos/native.zig");
const clock = @import("../platform/clock.zig");
const app_mod = @import("../app.zig");
const app_mark = @import("../app_mark.zig");
const lang = @import("../lang/lang.zig");
const permissions_macos = @import("../permissions/macos.zig");
const menu = @import("menu.zig");
const color = @import("../util/color.zig");
const log = @import("../log.zig");

const Entry = menu.Entry;
const slog = log.Scoped("tray");

/// Past every ID menu.zig hands out.
const ID_PERMISSIONS = 60_000;

pub const Owner = void;
/// macOS would first ask for permission to send notifications, only to point at an icon always in sight.
pub const CAN_NOTIFY = false;

pub const Icon = struct {
    /// Fails only without an icon to show.
    pub fn init(allocator: std.mem.Allocator, _: Owner) !Icon {
        var mark = try app_mark.unpackFull();
        for (&mark) |*pixel| pixel.* = color.premultiplyAlpha(pixel.*);
        g_commands = .init(allocator);
        if (!native.maj_tray_show(.{ .pixels = &mark, .width = app_mark.FULL_SIZE, .height = app_mark.FULL_SIZE, .row_width = app_mark.FULL_SIZE }, build, run)) return error.ShowIconFailed;
        return .{};
    }

    pub fn deinit(_: *Icon) void {
        native.maj_tray_hide();
        if (g_commands) |*commands| commands.deinit();
        g_commands = null;
    }

    pub fn isShown(_: *const Icon) bool {
        return true;
    }

    /// Nothing to do: see CAN_NOTIFY.
    pub fn notify(_: *const Icon, _: []const u8, _: []const u8) void {}

    /// Nothing to do, as the menu bar never loses it.
    pub fn retryIfMissing(_: *Icon, _: clock.Ticks) void {}
};

/// Null without an icon; main thread only.
var g_commands: ?menu.Commands = null;

fn build() callconv(.c) void {
    const app = app_mod.g_app orelse return;
    const commands = if (g_commands) |*open| open else return;
    var arena: std.heap.ArenaAllocator = .init(commands.allocator);
    defer arena.deinit();
    if (!permissions_macos.areGranted()) {
        addItem(.{ .id = ID_PERMISSIONS, .label = lang.text("Grant Permissions\u{2026}") });
        native.maj_tray_add_rule();
    }
    const entries = commands.build(arena.allocator(), app) catch |err| {
        slog.err("Failed to build the tray menu: {}", .{err});
        return;
    };
    addEntries(entries);
}

fn addEntries(entries: []const Entry) void {
    for (entries, 0..) |entry, index| {
        if (entry.submenu) |submenu| {
            native.maj_tray_begin_submenu(entry.label.ptr, entry.label.len);
            addEntries(submenu);
            native.maj_tray_end_submenu();
        } else addItem(entry);
        if (entry.has_rule_below and index + 1 < entries.len) native.maj_tray_add_rule();
    }
}

fn addItem(entry: Entry) void {
    native.maj_tray_add_item(entry.id, entry.label.ptr, entry.label.len, entry.is_checked, entry.is_switch, entry.is_enabled);
}

fn run(id: u16) callconv(.c) void {
    if (id == ID_PERMISSIONS) return permissions_macos.show(app_mod.requestExit);
    const app = app_mod.g_app orelse return;
    const commands = if (g_commands) |*open| open else return;
    app.wake();
    commands.run(id, app);
}
