//! Runs what a link or the command line asks of the app: a command another launch forwarded, or a window to open.
const app_mod = @import("../app.zig");
const config = @import("../config.zig");
const activation = @import("../control/activation.zig");
const host = @import("../dialog/knots/host.zig");
const url = @import("url.zig");
const log = @import("../log.zig");

const App = app_mod.App;
const slog = log.Scoped("protocol");

/// A URL another launch forwarded.
pub fn handleText(app: *App, text: []const u8) void {
    slog.info("Protocol command received: '{s}'", .{text});
    // parse logs its own failures.
    var command = url.parse(app.allocator, text) catch return;
    defer command.deinit(app.allocator);
    if (command.closeAction()) |action| {
        if (!isAllowed(&app.global_settings.protocol_links, action)) {
            slog.warn("Failed to run protocol command '{s}': links aren't allowed to {s}, which General > Protocol Links can change", .{ text, @tagName(action) });
            return;
        }
    }
    run(app, command);
}

/// For a link, and for the window this launch's own arguments name.
pub fn open(app: *App, window: url.Window) void {
    switch (window) {
        .config => host.open(),
        .map => app.openPanel(.map),
        .intel => app.openPanel(.intel),
        .history => app.openPanel(.history),
    }
}

fn isAllowed(links: *const config.ProtocolLinks, action: url.CloseAction) bool {
    return switch (action) {
        .close_all => links.allow_close_all,
        .close_active => links.allow_close_active,
        .close_group => links.allow_close_group,
        .exit_app => links.allow_exit_app,
    };
}

fn run(app: *App, command: url.Command) void {
    switch (command) {
        .switch_character => |character_name| {
            const window = app.scout.windowByName(character_name) orelse {
                slog.warn("Failed to switch to character '{s}': not running", .{character_name});
                return;
            };
            activation.activate(app, window);
        },
        .profile => |profile_name| app.switchProfile(profile_name),
        .hotkey => |action| app.runHotkeyOutcome(app.commands().runGlobal(action, app.rebuilt.thumbnail_set)),
        .group => |group| app.runHotkeyOutcome(app.commands().runGroup(group.action, group.name, app.rebuilt.thumbnail_set)),
        .open => |window| open(app, window),
    }
}
