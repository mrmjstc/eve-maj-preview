//! What the app's taskbar button lists when it's right-clicked: the windows it can open, in the chosen language.
const std = @import("std");
const jump_list = @import("../platform/jump_list.zig");
const arguments = @import("../arguments.zig");
const config = @import("../config.zig");
const types = @import("../config/types.zig");
const lang = @import("../lang/lang.zig");
const background = @import("../util/background.zig");
const log = @import("../log.zig");

const slog = log.Scoped("taskbar_menu");

/// Never delivers a menu; each run frees the one it was given.
const SetJob = background.Job(Menu, destroyMenu);

/// Main thread only.
pub const TaskbarMenu = struct {
    /// What the menu was last set for, even if that failed; null until the first tick.
    choice: ?Choice = null,
    job: SetJob = .{},

    /// The settings the entries depend on.
    const Choice = struct {
        language: types.Language,
        /// Simple Mode has no panels.
        lists_panels: bool,
    };

    pub fn deinit(self: *TaskbarMenu) void {
        self.job.deinit();
    }

    /// Each tick: sets the menu at launch and once a Save changes it, on a thread of its own, as Windows can take a third of a second.
    pub fn update(self: *TaskbarMenu, allocator: std.mem.Allocator, settings: *const config.Global) void {
        if (!jump_list.IS_SUPPORTED) return;
        const choice: Choice = .{ .language = settings.language, .lists_panels = !settings.simple_mode };
        if (std.meta.eql(self.choice, choice) or self.job.isBusy()) return;
        self.choice = choice;
        self.start(allocator, choice.lists_panels) catch |err| slog.warn("Failed to start adding the app's entries to its taskbar menu: {}", .{err});
    }

    fn start(self: *TaskbarMenu, allocator: std.mem.Allocator, lists_panels: bool) !void {
        const menu = try createMenu(allocator, lists_panels);
        errdefer destroyMenu(allocator, menu);
        try self.job.start(allocator, setMenu, .{menu});
    }
};

const Menu = struct {
    arena: std.heap.ArenaAllocator,
    /// In `arena`, as a label borrowed from the language file could go while a run reads it.
    tasks: []const jump_list.Task,
};

fn createMenu(allocator: std.mem.Allocator, lists_panels: bool) !*Menu {
    const menu = try allocator.create(Menu);
    errdefer allocator.destroy(menu);
    menu.* = .{ .arena = .init(allocator), .tasks = &.{} };
    errdefer menu.arena.deinit();
    const arena = menu.arena.allocator();

    const panel_tasks = [_]jump_list.Task{
        .{ .label = lang.text("Open Map"), .argument = arguments.openArgument(.map) },
        .{ .label = lang.text("Open Intel Panel"), .argument = arguments.openArgument(.intel) },
        .{ .label = lang.text("Open Alert History"), .argument = arguments.openArgument(.history) },
    };
    const config_task = [_]jump_list.Task{.{ .label = lang.text("Open Configuration"), .argument = arguments.openArgument(.config) }};
    const tasks = try arena.dupe(jump_list.Task, if (lists_panels) &(panel_tasks ++ config_task) else &config_task);
    for (tasks) |*task| task.label = try arena.dupe(u8, task.label);
    menu.tasks = tasks;
    return menu;
}

fn destroyMenu(allocator: std.mem.Allocator, menu: *Menu) void {
    menu.arena.deinit();
    allocator.destroy(menu);
}

fn setMenu(run: SetJob.Run, menu: *Menu) void {
    defer destroyMenu(run.allocator(), menu);
    jump_list.setTasks(run.allocator(), menu.tasks) catch |err| slog.warn("Failed to add the app's entries to its taskbar menu: {}", .{err});
}
