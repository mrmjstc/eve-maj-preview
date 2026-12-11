//! Minimizing and restoring EVE clients, with Windows' minimize animation off when the profile asks for No Animation.
const builtin = @import("builtin");
const win32 = @import("../platform/win32.zig");
const window_id = @import("../platform/window_id.zig");
const connection_mod = @import("../platform/x11/connection.zig");
const window_manager = @import("../platform/x11/window_manager.zig");
const config_mod = @import("../config.zig");
const log = @import("../log.zig");

const slog = log.Scoped("animation");

/// On X11 the window manager animates it, or not, by its own settings.
pub fn minimizeClient(config: *const config_mod.Config, window: window_id.WindowId) void {
    if (builtin.os.tag == .windows) return showClient(config, window.toHwnd(), win32.SW_FORCEMINIMIZE);
    const connection = connection_mod.current() orelse return;
    window_manager.minimize(connection, window.toInt()) catch |err| slog.warn("Failed to minimize window {x}: {}", .{ window.toInt(), err });
}

/// Windows only; with No Animation, turns the Windows setting off around the call and puts the user's value back.
pub fn showClient(config: *const config_mod.Config, hwnd: win32.HWND, show_command: c_int) void {
    switch (config.interaction.animation_style) {
        .original_animation => _ = win32.ShowWindowAsync(hwnd, show_command),
        .no_animation => {
            const restore_to = turnOffAnimation();
            _ = win32.ShowWindowAsync(hwnd, show_command);
            if (restore_to) |user_setting| restoreAnimation(user_setting);
        },
    }
}

/// The user's setting to put back afterwards, or null if animation was already off or couldn't be turned off.
fn turnOffAnimation() ?i32 {
    const user_setting = getMinimizeAnimation() orelse {
        slog.warn("Failed to read the Windows minimize animation setting", .{});
        return null;
    };
    if (user_setting == 0) return null;
    if (!setMinimizeAnimation(0)) {
        slog.warn("Failed to turn off the Windows minimize animation", .{});
        return null;
    }
    return user_setting;
}

fn restoreAnimation(user_setting: i32) void {
    if (!setMinimizeAnimation(user_setting)) slog.err("Failed to restore the Windows minimize animation setting to {}", .{user_setting});
}

fn getMinimizeAnimation() ?i32 {
    var animation_info: win32.ANIMATIONINFO = .{ .cbSize = @sizeOf(win32.ANIMATIONINFO), .iMinAnimate = 0 };
    if (!win32.toBool(win32.SystemParametersInfoA(win32.SPI_GETANIMATION, @sizeOf(win32.ANIMATIONINFO), &animation_info, 0))) return null;
    return animation_info.iMinAnimate;
}

fn setMinimizeAnimation(value: i32) bool {
    var animation_info: win32.ANIMATIONINFO = .{ .cbSize = @sizeOf(win32.ANIMATIONINFO), .iMinAnimate = value };
    return win32.toBool(win32.SystemParametersInfoA(win32.SPI_SETANIMATION, @sizeOf(win32.ANIMATIONINFO), &animation_info, 0));
}
