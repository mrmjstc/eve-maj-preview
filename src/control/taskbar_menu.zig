//! What the app's taskbar button lists when it's right-clicked: the windows it can open, in the chosen language.
const std = @import("std");
const jump_list = @import("../platform/jump_list.zig");
const arguments = @import("../arguments.zig");
const config = @import("../config.zig");
const lang = @import("../lang/lang.zig");
const log = @import("../log.zig");

const slog = log.Scoped("taskbar_menu");

/// At launch, once the language is loaded, and after each Save.
pub fn apply(allocator: std.mem.Allocator, settings: *const config.Global) void {
    if (!jump_list.IS_SUPPORTED) return;
    const panel_tasks = [_]jump_list.Task{
        .{ .label = lang.text("Open Map"), .argument = arguments.openArgument(.map) },
        .{ .label = lang.text("Open Intel Panel"), .argument = arguments.openArgument(.intel) },
        .{ .label = lang.text("Open Alert History"), .argument = arguments.openArgument(.history) },
    };
    const config_task = [_]jump_list.Task{.{ .label = lang.text("Open Configuration"), .argument = arguments.openArgument(.config) }};
    // Simple Mode has no panels.
    const tasks: []const jump_list.Task = if (settings.simple_mode) &config_task else &(panel_tasks ++ config_task);
    jump_list.setTasks(allocator, tasks) catch |err| slog.warn("Failed to add the app's entries to its taskbar menu: {}", .{err});
}
