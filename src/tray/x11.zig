//! Linux's tray icon: a StatusNotifierItem where the desktop's tray takes one, else docked by the XEmbed protocol with its menu drawn as the panels' popup menus are.
const std = @import("std");
const xlib = @import("../platform/x11/xlib.zig");
const connection_mod = @import("../platform/x11/connection.zig");
const handles = @import("../platform/x11/handles.zig");
const session_bus = @import("../platform/linux/session_bus.zig");
const desktop_notification = @import("../platform/linux/desktop_notification.zig");
const argb_window = @import("../platform/x11/argb_window.zig");
const clock = @import("../platform/clock.zig");
const panel_window = @import("../platform/panel_window.zig");
const ceiling = @import("../platform/x11/ceiling.zig");
const text = @import("../platform/text.zig");
const overlay_bitmap = @import("../platform/overlay_bitmap.zig");
const window_event = @import("../platform/window_event.zig");
const geometry = @import("../util/geometry.zig");
const app_mod = @import("../app.zig");
const app_mark = @import("../app_mark.zig");
const menu_mod = @import("menu.zig");
const status_notifier = @import("linux/status_notifier.zig");
const double_click_mod = @import("../panels/double_click.zig");
const panel_chrome = @import("../panels/panel_chrome.zig");
const popup_look = @import("../panels/popup_look.zig");
const popup_menu = @import("../panels/popup_menu.zig");
const theme_mod = @import("../panels/theme.zig");
const monitors = @import("../layout/monitors.zig");
const pixel_buffer = @import("../util/pixel_buffer.zig");
const log = @import("../log.zig");

const App = app_mod.App;
const ArgbWindow = argb_window.ArgbWindow;
const Connection = connection_mod.Connection;
const Entry = menu_mod.Entry;
const OverlayBitmap = overlay_bitmap.OverlayBitmap;
const PanelWindow = panel_window.PanelWindow;
const PopupRow = popup_look.PopupRow;
const WindowEvent = window_event.WindowEvent;
const Writer = panel_chrome.Writer;
const slog = log.Scoped("tray");

/// How often the tray is looked for again, for one started after the app or restarted under it.
const RETRY_INTERVAL_MS: u64 = 5000;
/// Until the tray sizes the icon.
const START_SIZE = 22;
/// The system tray protocol's opcode asking to dock a window.
const SYSTEM_TRAY_REQUEST_DOCK = 0;
/// _XEMBED_INFO's flag asking the tray to map the icon once docked.
const XEMBED_MAPPED = 1;
const MENU_CLASS = "EVE_TRAY_MENU_CLASS";

pub const Owner = void;

pub const Icon = struct {
    allocator: std.mem.Allocator,
    commands: menu_mod.Commands,
    window: ArgbWindow,
    /// Null if it couldn't be unpacked, which leaves the icon blank.
    mark: ?app_mark.Mark,
    /// As the tray sizes it.
    size: geometry.Size = .{ .width = START_SIZE, .height = START_SIZE },
    bitmap: ?OverlayBitmap = null,
    /// The selection the screen's running tray owns, named for the screen's number.
    tray_selection: xlib.Atom,
    opcode_atom: xlib.Atom,
    /// The tray it last docked into; None until one takes it.
    docked_tray: xlib.Window = .none,
    last_tray_check: clock.Ticks,
    double_click: double_click_mod.DoubleClick = .{},
    /// While it's open; it points back at this Icon, which mustn't move meanwhile.
    menu: ?Menu = null,
    /// The desktop's tray took the icon over D-Bus, so the X window stays undocked.
    is_status_notifier: bool = false,

    /// Fails without an X connection or window, too.
    pub fn init(allocator: std.mem.Allocator, owner: Owner) !Icon {
        _ = owner;
        const connection = connection_mod.current() orelse return error.MissingConnection;
        var window: ArgbWindow = try .init(connection, .{ .x = 0, .y = 0 }, .{ .width = START_SIZE, .height = START_SIZE }, "EVE-Maj Preview", .managed);
        errdefer window.deinit(connection);
        const xembed_info = xlib.XInternAtom(connection.display, "_XEMBED_INFO", 0);
        // The protocol's version, then its flags.
        const info = [2]c_ulong{ 0, XEMBED_MAPPED };
        _ = xlib.XChangeProperty(connection.display, window.window, xembed_info, xembed_info, 32, xlib.PropModeReplace, std.mem.sliceAsBytes(&info).ptr, info.len);
        // Trays name and remember icons by it.
        connection.setAppClass(window.window);
        // The tray sizes the icon from this hint, as the window gives it no other.
        const hints: xlib.XSizeHints = .{ .flags = xlib.PMinSize, .min_width = START_SIZE, .min_height = START_SIZE };
        xlib.XSetWMNormalHints(connection.display, window.window, &hints);

        var name_buffer: [32]u8 = undefined;
        const selection_name = std.mem.printSentinel(&name_buffer, "_NET_SYSTEM_TRAY_S{d}", .{xlib.XDefaultScreen(connection.display)}, 0) catch unreachable;
        var icon: Icon = .{
            .allocator = allocator,
            .commands = .init(allocator),
            .window = window,
            .mark = app_mark.unpack() catch |err| blk: {
                slog.warn("Failed to unpack the app's mark, so the tray icon is blank: {}", .{err});
                break :blk null;
            },
            .tray_selection = xlib.XInternAtom(connection.display, selection_name.ptr, 0),
            .opcode_atom = xlib.XInternAtom(connection.display, "_NET_SYSTEM_TRAY_OPCODE", 0),
            .last_tray_check = .now(),
        };
        if (session_bus.current()) |bus| icon.is_status_notifier = status_notifier.start(allocator, bus);
        if (icon.is_status_notifier) return icon;
        icon.dock(connection);
        if (icon.docked_tray == .none) slog.warn("Failed to find a system tray, retrying until one runs", .{});
        return icon;
    }

    pub fn deinit(self: *Icon) void {
        if (self.is_status_notifier) status_notifier.stop();
        self.closeMenu();
        self.commands.deinit();
        if (self.bitmap) |*bitmap| bitmap.deinit();
        const connection = connection_mod.current() orelse return;
        self.window.deinit(connection);
    }

    /// Docks into a tray that has started or restarted since.
    pub fn retryIfMissing(self: *Icon, now: clock.Ticks) void {
        if (self.is_status_notifier) return;
        if (now.elapsedSince(self.last_tray_check) < RETRY_INTERVAL_MS) return;
        self.last_tray_check = now;
        const connection = connection_mod.current() orelse return;
        const tray = xlib.XGetSelectionOwner(connection.display, self.tray_selection);
        if (tray == self.docked_tray) return;
        self.dock(connection);
    }

    pub fn isShown(self: *const Icon) bool {
        return self.is_status_notifier or self.docked_tray != .none;
    }

    pub fn notify(self: *const Icon, title: []const u8, body: []const u8) void {
        self.sendNotification(title, body) catch |err| slog.warn("Failed to show the notification '{s}': {}", .{ title, err });
    }

    fn sendNotification(self: *const Icon, title: []const u8, body: []const u8) !void {
        const terminated_title = try self.allocator.dupeSentinel(u8, title, 0);
        defer self.allocator.free(terminated_title);
        const terminated_body = try self.allocator.dupeSentinel(u8, body, 0);
        defer self.allocator.free(terminated_body);
        desktop_notification.show(terminated_title, terminated_body, .desktop_default);
    }

    /// The icon window's own events; the menu's reach it through panel_window.
    pub fn handleXEvent(self: *Icon, event: *const xlib.XEvent, app: *App) void {
        if (event.xany.window != self.window.window) return;
        switch (event.type) {
            xlib.Expose => self.draw(),
            xlib.ConfigureNotify => {
                self.size = .{ .width = event.xconfigure.width, .height = event.xconfigure.height };
                self.draw();
            },
            xlib.ButtonPress => {
                const button = &event.xbutton;
                switch (button.button) {
                    xlib.Button3 => self.openMenu(app, .{ .x = button.x_root, .y = button.y_root }),
                    xlib.Button1 => if (self.double_click.isDoubleClick(.{ .x = button.x, .y = button.y })) {
                        slog.info("Opening configuration dialog from system tray double-click", .{});
                        self.commands.run(menu_mod.ID_OPEN_CONFIG, app);
                    },
                    else => {},
                }
            },
            else => {},
        }
    }

    fn dock(self: *Icon, connection: *const Connection) void {
        const tray = xlib.XGetSelectionOwner(connection.display, self.tray_selection);
        self.docked_tray = tray;
        if (tray == .none) return;
        var event: xlib.XEvent = .{ .xclient = .{
            .type = xlib.ClientMessage,
            .serial = 0,
            .send_event = 1,
            .display = connection.display,
            .window = tray,
            .message_type = self.opcode_atom,
            .format = 32,
            .data = .{ xlib.CurrentTime, SYSTEM_TRAY_REQUEST_DOCK, self.window.window.toLong(), 0, 0 },
        } };
        if (xlib.XSendEvent(connection.display, tray, 0, xlib.NoEventMask, &event) == 0) {
            slog.warn("Failed to dock the tray icon, retrying", .{});
            self.docked_tray = .none;
            return;
        }
        connection.flush();
        slog.info("Docked the tray icon in system tray {x}", .{tray});
    }

    fn draw(self: *Icon) void {
        const bitmap = OverlayBitmap.ensureSize(&self.bitmap, self.size.width, self.size.height) catch |err| {
            slog.warn("Failed to draw the tray icon: {}", .{err});
            return;
        };
        bitmap.clear();
        if (self.mark) |*mark| {
            pixel_buffer.blendImage(bitmap.canvas(), @divTrunc(self.size.width - app_mark.SIZE, 2), @divTrunc(self.size.height - app_mark.SIZE, 2), mark, app_mark.SIZE);
        }
        const connection = connection_mod.current() orelse return;
        self.window.present(connection, bitmap.canvas()) catch |err| slog.warn("Failed to show the tray icon: {}", .{err});
    }

    /// Over the monitor under `point`, with the menu beside it.
    fn openMenu(self: *Icon, app: *App, point: geometry.Point) void {
        self.closeMenu();
        self.menu = Menu.open(self, app, point) catch |err| {
            slog.err("Failed to open the tray menu: {}", .{err});
            return;
        };
        const menu = &self.menu.?;
        menu.panel.attachOwner(menu) catch |err| {
            slog.err("Failed to link the tray menu to its window: {}", .{err});
            return self.closeMenu();
        };
        menu.render();
    }

    fn closeMenu(self: *Icon) void {
        if (self.menu) |*menu| menu.deinit();
        self.menu = null;
    }
};

/// The open menu: a window over a whole monitor, clear but for the menu, so a press anywhere else closes it as a Windows menu's does; main thread only.
const Menu = struct {
    panel: PanelWindow,
    /// Borrowed; owns this menu.
    icon: *Icon,
    /// Holds `entries` and the rows.
    arena: std.heap.ArenaAllocator,
    entries: []const Entry,
    rows: []const PopupRow,
    /// The main entry whose submenu shows; null for none.
    submenu_parent: ?usize = null,
    submenu_rows: []const PopupRow = &.{},
    lit: ?popup_menu.Hit = null,
    popup: popup_menu.PopupMenu = .{},
    /// Where the menu opened, in the window's pixels.
    anchor: geometry.Point,
    check_color: u32,
    title_font: text.CachedFont = .{},
    heading_font: text.CachedFont = .{},
    frame_count: u64 = 0,

    fn open(icon: *Icon, app: *App, point: geometry.Point) !Menu {
        try panel_window.PanelClass(Menu, MENU_CLASS, handle).register({});
        const area = monitors.monitorBounds(.nearestTo(point)).bounds;
        var panel: PanelWindow = try .init(icon.allocator, {}, MENU_CLASS, "EVE-Maj Preview Menu", area, true);
        errdefer panel.deinit();
        // Opens over the settings window too, as Windows' own tray menu does.
        if (connection_mod.current()) |connection| ceiling.forget(connection, handles.windowOf(panel.ownWindow().windowId()));
        var arena: std.heap.ArenaAllocator = .init(icon.allocator);
        errdefer arena.deinit();
        const entries = try icon.commands.build(arena.allocator(), app);
        return .{
            .panel = panel,
            .icon = icon,
            .entries = entries,
            .rows = try rowsOf(arena.allocator(), entries),
            .arena = arena,
            .anchor = .{ .x = point.x - area.left, .y = point.y - area.top },
            .check_color = app.store.live.accent_color,
        };
    }

    fn deinit(self: *Menu) void {
        self.title_font.deinit(self.icon.allocator);
        self.heading_font.deinit(self.icon.allocator);
        self.panel.deinit();
        self.arena.deinit();
    }

    fn render(self: *Menu) void {
        self.draw() catch |err| slog.warn("Failed to draw the tray menu: {}", .{err});
    }

    fn draw(self: *Menu) !void {
        const allocator = self.icon.allocator;
        // The app's own menu rather than a panel's, so it keeps the app's look.
        const theme = theme_mod.chosen(.eve_maj);
        const body = theme.fonts.body;
        const small = theme.fonts.small;
        try self.panel.ensureFont("tray menu", body.face, body.size, body.weight);
        try self.panel.ensureSmallFont("tray menu small", small.face, small.size, small.weight);
        try panel_chrome.ensureFont(&self.title_font, allocator, "tray menu title", theme.fonts.strong);
        try panel_chrome.ensureFont(&self.heading_font, allocator, "tray menu heading", theme.fonts.small_strong);
        const name_font = self.panel.font().font() orelse return error.MissingFont;
        const small_font = self.panel.smallFont().font() orelse return error.MissingFont;

        const area = self.panel.bounds() orelse return error.MissingBounds;
        const width = area.width();
        const height = area.height();
        const bitmap = try self.panel.beginFrame(width, height);
        var writer: Writer = .init(bitmap, theme);
        writer.select(small_font);
        const small_height = writer.lineHeight();
        writer.select(name_font);
        const fonts: popup_menu.Fonts = .{
            .theme = theme,
            .chrome = .{ .name_font = name_font, .small_font = small_font, .name_height = writer.lineHeight(), .small_height = small_height },
            .title = self.title_font.font() orelse name_font,
            .heading = self.heading_font.font() orelse small_font,
        };
        self.popup.draw(bitmap, fonts, .{ .left = 0, .top = 0, .right = width, .bottom = height }, self.anchor, .{
            .rows = self.rows,
            .check_color = self.check_color,
            .lit_row = if (self.lit) |hit| switch (hit) {
                .main => |index| index,
                .submenu, .nested => self.submenu_parent,
            } else null,
            .submenu = if (self.submenu_parent) |parent| .{
                .rows = self.submenu_rows,
                .parent_index = parent,
                .has_check_column = hasChecks(self.entries[parent].submenu orelse &.{}),
                .lit_row = if (self.lit) |hit| switch (hit) {
                    .submenu => |index| index,
                    .main, .nested => null,
                } else null,
            } else null,
        });
        self.frame_count += 1;
        self.panel.present(255, self.frame_count);
    }

    /// False for an event the menu leaves alone.
    fn handle(self: *Menu, event: WindowEvent) bool {
        switch (event) {
            .pointer_move => |point| self.hover(self.popup.hitAt(point.x, point.y)),
            .left_press, .right_press => |point| if (self.popup.hitAt(point.x, point.y) == null) self.icon.closeMenu(),
            .left_release, .right_release => |point| self.pick(self.popup.hitAt(point.x, point.y) orelse return true),
            .pointer_leave, .wheel, .key_press, .text_input, .focus_lost, .resized, .paint, .close_requested, .capture_lost, .timer, .set_cursor, .move_ended, .caption_double_click => return false,
        }
        return true;
    }

    /// A main entry with a submenu opens it, and leaves it open as the pointer moves on into it.
    fn hover(self: *Menu, hit: ?popup_menu.Hit) void {
        if (std.meta.eql(hit, self.lit)) return;
        self.lit = hit;
        if (hit) |found| switch (found) {
            .main => |index| self.openSubmenu(index),
            .submenu, .nested => {},
        };
        self.render();
    }

    fn openSubmenu(self: *Menu, index: usize) void {
        if (self.submenu_parent == index) return;
        const submenu = self.entries[index].submenu orelse {
            self.submenu_parent = null;
            return;
        };
        self.submenu_rows = rowsOf(self.arena.allocator(), submenu) catch |err| {
            slog.warn("Failed to list a tray submenu: {}", .{err});
            return;
        };
        self.submenu_parent = index;
    }

    /// Closes the menu before running the item, which may end the app.
    fn pick(self: *const Menu, hit: popup_menu.Hit) void {
        const entry = switch (hit) {
            .main => |index| self.entries[index],
            .submenu => |index| (self.entries[self.submenu_parent orelse return].submenu orelse return)[index],
            .nested => return,
        };
        if (entry.submenu != null or !entry.is_enabled or entry.id == 0) return;
        const icon = self.icon;
        icon.closeMenu();
        const app = app_mod.g_app orelse return;
        icon.commands.run(entry.id, app);
    }
};

/// So a submenu that never shows a tick, as the group lists don't, has no room kept for one.
fn hasChecks(entries: []const Entry) bool {
    for (entries) |entry| {
        if (entry.is_checked) return true;
    }
    return false;
}

/// Allocated in `arena`; a disabled entry is shown as a heading, muted and not pressable.
fn rowsOf(arena: std.mem.Allocator, entries: []const Entry) ![]const PopupRow {
    const rows = try arena.alloc(PopupRow, entries.len);
    for (entries, rows) |entry, *row| {
        row.* = .{
            .text = .print("{s}", .{entry.label}),
            .is_checked = entry.is_checked,
            .has_submenu = entry.submenu != null,
            .has_rule_below = entry.has_rule_below,
            .role = if (entry.is_enabled) .item else .heading,
        };
    }
    return rows;
}
