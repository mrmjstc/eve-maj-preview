//! Bringing an EVE client to the foreground, where every thumbnail click and cycle hotkey ends up.
const clock = @import("../platform/clock.zig");
const window_id = @import("../platform/window_id.zig");
const app_mod = @import("../app.zig");
const animation = @import("../clients/animation.zig");
const focus = @import("focus.zig");
const log = @import("../log.zig");

const App = app_mod.App;
const slog = log.Scoped("activation");

/// Restores the client first if it's minimized.
pub fn activate(app: *App, source: window_id.WindowId) void {
    const thumbnail_set = app.rebuilt.thumbnail_set orelse return;
    focus.beforeActivate(app, source);
    // A window filter's app isn't EVE, so it's never locked in front.
    const locks = app.store.live.interaction.block_focus_stealing and app.persistent.roster.isEveClient(source);
    source.activate(.{ .locks = locks, .transition = animation.transitionOf(thumbnail_set.config) }) catch |err| {
        slog.err("Failed to activate window {x}: {}", .{ source.toInt(), err });
        return;
    };
    // Now rather than at the focus event, which can be late, so the active border shows at once; on X11 the event usually does it.
    _ = focus.onClientFocused(app, source);

    // After focus is reconciled above, since that decides which notifications a click dismisses.
    app.persistent.roster.recordClick(source, clock.Ticks.now());

    // Rendering now avoids hotkey lag; past a few, the rest wait for the timer so a rare bulk update can't block.
    const max_immediate_renders: usize = 4;
    thumbnail_set.renderDirtyThumbnails(max_immediate_renders);
}
