//! The one-time desktop notification, after a first run's settings window closes, that the app is still running in the tray.
const std = @import("std");
const config = @import("../config.zig");
const tray = @import("../tray.zig");
const lang = @import("../lang/lang.zig");
const log = @import("../log.zig");

const slog = log.Scoped("tray");

const TITLE = "EVE-Maj Preview is still running";
const BODY = "Find it in the system tray by the clock. Double-click the icon to open settings. This is the only time the app will send a notification like this.";

/// Called each time the settings window closes, but shows the notice only once, on a first run while the tray has the icon.
pub fn showOnce(icon: *const tray.Icon, global_settings: *config.Global, io: std.Io) void {
    if (!icon.isShown()) return;
    // Saved first, since a first run that can't be ended would show it again.
    const is_first = global_settings.endFirstRun(io) catch |err| {
        slog.warn("Failed to save the settings, so not saying that the app is in the tray: {}", .{err});
        return;
    };
    if (!is_first or !tray.CAN_NOTIFY) return;
    slog.info("Showing the one-time notice that the app is in the tray", .{});
    icon.notify(lang.text(TITLE), lang.text(BODY));
}

const testing = std.testing;
const types = @import("../config/types.zig");
const wording = @import("../lang/wording.zig");

/// What Windows takes, in UTF-16 units.
const TITLE_MAX_UNITS = 63;
/// About what fits in the four lines Windows shows before cutting the text off.
const BODY_MAX_UNITS = 150;

test "the notice fits Windows' notification in every language" {
    for (std.enums.values(types.Language)) |language| {
        const strings = try std.json.parseFromSlice(wording.Strings, testing.allocator, wording.fileText(language), .{});
        defer strings.deinit();
        const title = strings.value.map.get(TITLE) orelse return error.MissingTitle;
        const body = strings.value.map.get(BODY) orelse return error.MissingBody;
        try testing.expect(try std.unicode.calcUtf16LeLen(title) <= TITLE_MAX_UNITS);
        try testing.expect(try std.unicode.calcUtf16LeLen(body) <= BODY_MAX_UNITS);
    }
}
