//! A system's right-click menu in a window of its own, for a panel too small to hold it; main thread only.
const std = @import("std");
const input_state = @import("../platform/input_state.zig");
const monitor_id = @import("../platform/monitor_id.zig");
const panel_window = @import("../platform/panel_window.zig");
const window_event = @import("../platform/window_event.zig");
const vk = @import("../platform/virtual_keys.zig");
const text = @import("../platform/text.zig");
const geometry = @import("../util/geometry.zig");
const palette = @import("../palette.zig");
const popup_menu = @import("popup_menu.zig");
const system_menu = @import("system_menu.zig");
const universe = @import("../map/universe.zig");
const log = @import("../log.zig");

const Action = system_menu.Action;
const Context = system_menu.Context;
const PanelWindow = panel_window.PanelWindow;
const PopupMenu = popup_menu.PopupMenu;
const Rect = geometry.Rect;
const SystemIndex = universe.SystemIndex;
const WindowEvent = window_event.WindowEvent;
const slog = log.Scoped("system_menu");

const MENU_WINDOW_CLASS = "EVE_SYSTEM_MENU_CLASS";
const POLL_TIMER_ID: usize = 1;
/// How often an open menu looks for a press outside it, which a window that never takes focus isn't told of, and for new rows.
const POLL_INTERVAL_MS: u32 = 50;

const Class = panel_window.PanelClass(SystemMenuWindow, MENU_WINDOW_CLASS, SystemMenuWindow.handle);

/// What the menu asks of the panel that opened it.
pub const Owner = struct {
    context: *anyopaque,
    /// Takes what the rows wait on, such as Eve Stars' replies.
    poll: *const fn (context: *anyopaque) void,
    /// What it returns is borrowed for one render or press.
    contents: *const fn (context: *anyopaque, system: SystemIndex) Context,
    run: *const fn (context: *anyopaque, action: Action, system: SystemIndex) void,
    /// The rows' ticks', as the panels' other menus draw them in the accent.
    check_color: u32,
};

/// Lives inside its panel's window, which deinits it.
pub const SystemMenuWindow = struct {
    /// Null while it's closed.
    shown: ?Shown = null,
    name_font: text.CachedFont = .{},
    small_font: text.CachedFont = .{},
    title_font: text.CachedFont = .{},
    heading_font: text.CachedFont = .{},

    pub fn isOpen(self: *const SystemMenuWindow) bool {
        return self.shown != null;
    }

    /// Opens a menu on `system` beside `point`, in screen pixels, in place of any already open.
    pub fn open(self: *SystemMenuWindow, allocator: std.mem.Allocator, instance: panel_window.Instance, owner: Owner, system: SystemIndex, point: geometry.Point) void {
        self.close();
        self.create(allocator, instance, owner, .{ .system = system, .anchor = point }) catch |err| {
            slog.err("Failed to open a menu for '{s}': {}", .{ universe.systemName(system), err });
            self.close();
        };
    }

    pub fn close(self: *SystemMenuWindow) void {
        if (self.shown) |*shown| {
            shown.window.stopTimer(POLL_TIMER_ID);
            shown.window.deinit();
        }
        self.shown = null;
    }

    /// `allocator` is the one open was given.
    pub fn deinit(self: *SystemMenuWindow, allocator: std.mem.Allocator) void {
        self.close();
        self.name_font.deinit(allocator);
        self.small_font.deinit(allocator);
        self.title_font.deinit(allocator);
        self.heading_font.deinit(allocator);
    }

    /// `menu`'s anchor is in screen pixels.
    fn create(self: *SystemMenuWindow, allocator: std.mem.Allocator, instance: panel_window.Instance, owner: Owner, menu: system_menu.Menu) !void {
        try Class.register(instance);
        try self.name_font.ensure(allocator, "system menu", palette.FACE, palette.FONT_SIZE, .regular);
        try self.small_font.ensure(allocator, "system menu small", palette.FACE, palette.SMALL_FONT_SIZE, .regular);
        try self.title_font.ensure(allocator, "system menu title", palette.SEMIBOLD_FACE, palette.FONT_SIZE, .regular);
        try self.heading_font.ensure(allocator, "system menu heading", palette.SEMIBOLD_FACE, palette.SMALL_FONT_SIZE, .regular);
        const monitor = monitor_id.MonitorId.nearestTo(menu.anchor) orelse return error.MissingMonitor;
        const area = monitor.workRect() orelse return error.MissingMonitor;
        // Sized and placed by the first render.
        self.shown = .{
            .window = try .init(allocator, instance, MENU_WINDOW_CLASS, "EVE System Menu", .fromSized(.{ .left = menu.anchor.x, .top = menu.anchor.y, .width = 1, .height = 1 }), true),
            .owner = owner,
            .menu = menu,
            .area = area,
        };
        const window = &self.shown.?.window;
        try window.attachOwner(self);
        window.startTimer(POLL_TIMER_ID, POLL_INTERVAL_MS) catch |err| {
            slog.warn("Failed to watch for presses outside a system's menu, so only its rows close it: {}", .{err});
        };
        try self.render();
    }

    fn refresh(self: *SystemMenuWindow) void {
        self.render() catch |err| slog.err("Failed to draw a system's menu: {}", .{err});
    }

    /// Draws the menu if anything it shows has changed.
    fn render(self: *SystemMenuWindow) !void {
        const shown = if (self.shown) |*open_menu| open_menu else return;
        const fonts = try self.menuFonts();
        const context = shown.contents();
        var buffers: system_menu.RowBuffers = .{};
        shown.growBox(fonts, context, &buffers);
        const box = shown.box orelse return;

        const options = shown.menu.drawOptions(context, shown.hovered, shown.owner.check_color, &buffers);
        var hasher: std.hash.Wyhash = .init(0);
        options.hash(&hasher);
        std.hash.autoHash(&hasher, box);
        const signature = hasher.final();
        if (shown.window.isUnchanged(signature)) return;

        const corner = box.topLeft();
        shown.window.followPosition(corner.x, corner.y);
        const bitmap = try shown.window.beginFrame(box.width(), box.height());
        shown.popup.draw(bitmap, fonts, shown.area.relativeTo(corner), shown.localPoint(shown.menu.anchor), options);
        shown.window.present(255, signature);
        // Over its own panel, which Keep on Top raises, and over the map kept above the panels.
        shown.window.raiseTopmost();
    }

    fn menuFonts(self: *const SystemMenuWindow) !popup_menu.Fonts {
        const name_font = self.name_font.font() orelse return error.MissingFont;
        const small_font = self.small_font.font() orelse return error.MissingFont;
        return .{
            .chrome = .{ .name_font = name_font, .small_font = small_font, .name_height = name_font.lineHeight(), .small_height = small_font.lineHeight() },
            .title = self.title_font.font() orelse name_font,
            .heading = self.heading_font.font() orelse small_font,
        };
    }

    /// The menu's input, as its window decodes it; false for an event left to the OS.
    fn handle(self: *SystemMenuWindow, event: WindowEvent) bool {
        const shown = if (self.shown) |*open_menu| open_menu else return false;
        switch (event) {
            .pointer_move => |point| self.onPointerMove(shown, point.x, point.y),
            .pointer_leave => {
                shown.is_tracking_leave = false;
                shown.hovered = null;
                self.refresh();
            },
            .left_press => |point| self.onPress(shown, point.x, point.y),
            .timer => |id| if (id == POLL_TIMER_ID) self.poll(shown),
            .left_release, .capture_lost, .set_cursor, .move_ended, .caption_double_click, .right_press, .right_release, .wheel, .key_press, .text_input, .focus_lost, .resized, .paint, .close_requested => return false,
        }
        return true;
    }

    fn onPointerMove(self: *SystemMenuWindow, shown: *Shown, x: i32, y: i32) void {
        if (!shown.is_tracking_leave) shown.is_tracking_leave = shown.window.trackPointerLeave();
        const hit = shown.popup.hitAt(x, y);
        if (std.meta.eql(hit, shown.hovered)) return;
        shown.hovered = hit;
        if (hit) |found| switch (found) {
            .main => |row_index| shown.menu.followRow(shown.contents(), row_index),
            .submenu => |row_index| shown.menu.followSubmenuRow(shown.contents(), row_index),
            .nested => {},
        };
        self.refresh();
    }

    /// The menu closes before its panel acts, as the panel may hide and tear it down.
    fn onPress(self: *SystemMenuWindow, shown: *Shown, x: i32, y: i32) void {
        // X11's clear parts take presses, where Windows' let them through for poll to see.
        if (!shown.popup.containsPoint(.{ .x = x, .y = y })) return self.close();
        const hit = shown.popup.hitAt(x, y) orelse return;
        const context = shown.contents();
        const action = switch (hit) {
            .main => |row_index| shown.menu.pressRow(context, row_index),
            .submenu => |row_index| shown.menu.pressSubmenuRow(context, row_index),
            .nested => |row_index| shown.menu.pressNestedRow(context.targets, row_index),
        };
        const owner = shown.owner;
        const system = shown.menu.system;
        if (action.closesMenu()) self.close();
        owner.run(owner.context, action, system);
        self.refresh();
    }

    /// Closes on Escape or a press outside the lists, and shows what has arrived since.
    fn poll(self: *SystemMenuWindow, shown: *Shown) void {
        if (input_state.isKeyDown(vk.VK_ESCAPE)) return self.close();
        const is_right_down = input_state.isKeyDown(vk.VK_RBUTTON);
        if (!is_right_down) shown.is_opening_press_held = false;
        const is_new_right_press = is_right_down and !shown.is_opening_press_held;
        if ((is_new_right_press or input_state.isKeyDown(vk.VK_LBUTTON)) and shown.isCursorOutside()) return self.close();
        shown.owner.poll(shown.owner.context);
        self.refresh();
    }
};

/// One open menu.
const Shown = struct {
    window: PanelWindow,
    owner: Owner,
    /// Anchored where it was opened, in screen pixels.
    menu: system_menu.Menu,
    /// The lists as last drawn, in the window's pixels.
    popup: PopupMenu = .{},
    hovered: ?popup_menu.Hit = null,
    /// What the lists stay inside, in screen pixels: its monitor, without the taskbar.
    area: Rect,
    /// The window, in screen pixels; null until the first render.
    box: ?Rect = null,
    /// The right button hasn't been let go since it opened the menu.
    is_opening_press_held: bool = true,
    is_tracking_leave: bool = false,

    fn contents(self: *const Shown) Context {
        return self.owner.contents(self.owner.context, self.menu.system);
    }

    /// Takes in every list the menu could open, and never shrinks, so the window doesn't move under the pointer; `buffers` is overwritten.
    fn growBox(self: *Shown, fonts: popup_menu.Fonts, context: Context, buffers: *system_menu.RowBuffers) void {
        var trial = self.menu;
        var popup: PopupMenu = .{};
        for (system_menu.OPENINGS) |opening| {
            trial.branch = opening.branch;
            trial.nested = opening.nested;
            if (!trial.hasParentRow(context)) continue;
            const options = trial.drawOptions(context, null, 0, buffers);
            popup.layOut(fonts, self.area, trial.anchor, &options);
            const lists = popup.bounds() orelse continue;
            self.box = if (self.box) |box| box.enclosing(lists) else lists;
        }
    }

    /// `screen` in the window's pixels.
    fn localPoint(self: *const Shown, screen: geometry.Point) geometry.Point {
        const box = self.box orelse return screen;
        return .{ .x = screen.x - box.left, .y = screen.y - box.top };
    }

    fn isCursorOutside(self: *const Shown) bool {
        const cursor = input_state.cursorPosition() orelse {
            // Debug, as the poll runs every POLL_INTERVAL_MS; the next one tries again.
            slog.debug("Failed to read the cursor for a system menu's outside press", .{});
            return false;
        };
        return !self.popup.containsPoint(self.localPoint(cursor));
    }
};
