//! When the History, Map and Intel panels have a window: their settings make one, and showing or hiding a panel changes those; main thread only.
const geometry = @import("../util/geometry.zig");
const config = @import("../config.zig");
const panel_host = @import("panel_host.zig");
const log = @import("../log.zig");

const slog = log.Scoped("panel_lifecycle");

/// Creates or destroys the window to match the settings.
/// `panel` decl: `section`, its Config field.
/// `panel` fields: `window` and `visibility`.
/// `panel` methods: `wantsWindow`, `createWindow` and `destroyWindow`.
pub fn sync(panel: anytype, context: panel_host.Context) void {
    const section = @TypeOf(panel.*).section;
    const settings = &@field(context.store.live, section);
    // Otherwise turning the panel off and on again in the dialog would leave it hidden.
    if (!settings.show and settings.hidden) context.store.previewSection(section, .{ .hidden = false });
    const is_wanted = panel.wantsWindow(&context.store.live);
    if (is_wanted and panel.window == null) {
        panel.createWindow(context);
    } else if (!is_wanted and panel.window != null) {
        panel.destroyWindow();
        panel.visibility.release();
    }
}

/// Hides a visible panel, else shows it past its auto-hide; `panel` as for sync, with a `hideWindow` method too.
pub fn toggle(panel: anytype, context: panel_host.Context, is_visible: bool) void {
    if (is_visible) return hide(panel, context.store);
    show(panel, context);
}

/// Keeps the panel shown past its auto-hide, and raises its window without taking the keyboard from the game; `panel` as for sync.
pub fn open(panel: anytype, context: panel_host.Context, is_visible: bool) void {
    if (is_visible) panel.visibility.force() else show(panel, context);
    if (panel.window) |*window| window.panel.bringForward();
}

/// Shows the panel past its auto-hide, turning it on if it was off; `panel` as for sync.
pub fn show(panel: anytype, context: panel_host.Context) void {
    // Simple Mode has no panels, and turning `show` on would open it once Simple Mode is off.
    if (!context.store.live.allowsPanels()) {
        slog.debug("Not showing a panel in Simple Mode", .{});
        return;
    }
    context.store.updateSection(@TypeOf(panel.*).section, .{ .show = true, .hidden = false });
    panel.visibility.force();
    sync(panel, context);
}

/// Leaves the panel turned on, and saves that it's hidden so a restart doesn't bring it back; `panel` as for toggle.
pub fn hide(panel: anytype, store: *config.ProfileStore) void {
    store.updateSection(@TypeOf(panel.*).section, .{ .hidden = true });
    panel.visibility.release();
    // The window stays until the next sync, so showing it again soon finds it as it was.
    panel.hideWindow();
}

/// Keeps `created` in `slot`; on failure logs it, naming the panel `name`, and leaves `slot` null.
/// `owner`: what its window links to, or null for the window `slot` keeps.
pub fn install(comptime Window: type, slot: *?Window, created: anyerror!Window, owner: ?*anyopaque, name: []const u8) void {
    slot.* = created catch |err| {
        slog.err("Failed to create the {s} window: {}", .{ name, err });
        return;
    };
    const window = &slot.*.?;
    window.panel.attachOwner(owner orelse window) catch |err| {
        slog.err("Failed to link the {s} window to its panel: {}", .{ name, err });
        window.deinit();
        slot.* = null;
    };
}

/// Where a panel's settings section, with x, y, width and height, puts its window.
pub fn windowRect(settings: anytype) geometry.Rect {
    return .fromSized(.{ .left = settings.x, .top = settings.y, .width = settings.width, .height = settings.height });
}
