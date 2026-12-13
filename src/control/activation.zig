//! Bringing an EVE client to the foreground, where every thumbnail click and cycle hotkey ends up.
const builtin = @import("builtin");
const win32 = @import("../platform/win32.zig");
const clock = @import("../platform/clock.zig");
const focus_grant = @import("../platform/windows/focus_grant.zig");
const window_id = @import("../platform/window_id.zig");
const connection_mod = @import("../platform/x11/connection.zig");
const window_manager = @import("../platform/x11/window_manager.zig");
const app_mod = @import("../app.zig");
const config_mod = @import("../config.zig");
const animation = @import("../clients/animation.zig");
const focus = @import("focus.zig");
const log = @import("../log.zig");

const App = app_mod.App;
const slog = log.Scoped("activation");

/// Restores the client first if it's minimized.
pub fn activate(app: *App, source: window_id.WindowId) void {
    const thumbnail_set = app.rebuilt.thumbnail_set orelse return;
    if (builtin.os.tag == .windows) {
        if (!bringForwardOnWindows(app, source, thumbnail_set.config)) return;
        // Handled now rather than when the foreground hook fires, which can be late, so the active border shows at once.
        _ = focus.onClientFocused(app, source);
    } else {
        // The window manager restores it, and focus is taken up once _NET_ACTIVE_WINDOW reports it.
        const connection = connection_mod.current() orelse return;
        window_manager.activate(connection, source.toInt()) catch |err| {
            slog.err("Failed to activate window {x}: {}", .{ source.toInt(), err });
            return;
        };
    }

    // After focus is reconciled above, since that decides which notifications a click dismisses.
    app.persistent.roster.recordClick(source, clock.Ticks.now());

    // Rendering now avoids hotkey lag; past a few, the rest wait for the timer so a rare bulk update can't block.
    const max_immediate_renders: usize = 4;
    thumbnail_set.renderDirtyThumbnails(max_immediate_renders);
}

/// False if the window is gone or its placement can't be read.
fn bringForwardOnWindows(app: *App, source: window_id.WindowId, config: *const config_mod.Config) bool {
    const source_hwnd = source.toHwnd();
    if (!win32.isWindow(source_hwnd)) return false;

    var placement: win32.WINDOWPLACEMENT = undefined;
    placement.length = @sizeOf(win32.WINDOWPLACEMENT);
    if (!win32.toBool(win32.GetWindowPlacement(source_hwnd, &placement))) {
        slog.err("Failed to get the placement of window {*}", .{source_hwnd});
        return false;
    }
    const was_minimized = placement.showCmd == win32.SW_SHOWMINIMIZED;

    app.persistent.cpu_priority.focusClient(&app.global_settings.cpu_priority, app.scout.getWindows(), source, clock.Ticks.now());
    // A window filter's app isn't EVE, so it's never locked in front.
    const locks = app.store.live.interaction.block_focus_stealing and app.persistent.roster.isEveClient(source);
    focus_grant.forceSetForegroundWindow(source_hwnd, .{ .locks = locks });

    // SW_RESTORE returns a maximized window to maximized, so no need to track was_maximized separately.
    if (was_minimized) animation.showClient(config, source_hwnd, win32.SW_RESTORE);
    return true;
}
