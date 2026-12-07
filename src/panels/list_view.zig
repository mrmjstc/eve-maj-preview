//! The client list: one compact panel with a row per client, in place of or beside the thumbnail windows.
const std = @import("std");
const win32 = @import("../platform/win32.zig");
const gdi_overlay = @import("../platform/gdi_overlay.zig");
const panel_window = @import("../platform/panel_window.zig");
const config_mod = @import("../config.zig");
const types = @import("../config/types.zig");
const list_look = @import("list_look.zig");
const universe = @import("../map/universe.zig");
const security = @import("../map/security.zig");
const window = @import("../thumbnail/window.zig");
const state = @import("../thumbnail/state.zig");
const set = @import("../thumbnail/set.zig");
const scout = @import("../clients/scout.zig");
const auto_colors_mod = @import("../clients/auto_colors.zig");
const header_panel = @import("header_panel.zig");
const palette = @import("../palette.zig");
const panel_chrome = @import("panel_chrome.zig");
const panel_header = @import("panel_header.zig");
const panel_host = @import("panel_host.zig");
const panel_menu = @import("panel_menu.zig");
const panel_menu_look = @import("panel_menu_look.zig");
const panel_section = @import("panel_section.zig");
const template = @import("../notifications/template.zig");
const stack = @import("../notifications/stack.zig");
const roster_mod = @import("../clients/roster.zig");
const box = @import("../util/box.zig");
const pixel_buffer = @import("../util/pixel_buffer.zig");
const laser_glyphs = @import("../activity/laser_glyphs.zig");
const stat_text = @import("../activity/stat_text.zig");
const log = @import("../log.zig");

const PanelWindow = panel_window.PanelWindow;
const NotificationStack = stack.NotificationStack;
const Client = roster_mod.Client;
const Roster = roster_mod.Roster;
const ThumbnailSet = set.ThumbnailSet;
const AutoColorStore = auto_colors_mod.AutoColorStore;
const Line = list_look.Line;
const Box = box.Box;
const slog = log.Scoped("list_view");

const TEXT_BUFFER_SIZE: usize = 256;

const LIST_WINDOW_CLASS = "EVE_LIST_CLASS";
const SETTINGS_SECTION = "list_view";
const HEADER_ACTIONS = [_]panel_header.Action{ .pin, .menu };
/// Fits a system's name, upper-cased for its heading.
const HEADING_TEXT_MAX = 64;
/// Fits alert_text's longest result.
const ALERT_TEXT_MAX = 32;
/// Fits eight lasers' three-byte circles, as the state file records them.
const LASER_NAME_MAX = 24;

const Class = header_panel.HeaderPanel(ListWindow, LIST_WINDOW_CLASS);

/// thumbnail_input's, passed in by App, so rows click like thumbnails without panels/ importing input code.
pub const RowInput = struct {
    press: *const fn (hwnd: win32.HWND, source_hwnd: win32.HWND) void,
    release: *const fn (hwnd: win32.HWND) void,
    /// False when Windows should set the class cursor.
    apply_hover_cursor: *const fn () bool,
};

/// What the list follows of the thumbnails; with no thumbnail set, it acts as if they're shown.
pub const View = struct {
    /// False once the visibility toggle or auto-hide has hidden the thumbnails.
    are_thumbnails_shown: bool = true,
    /// The client whose thumbnail is being dragged.
    dragged_hwnd: ?win32.HWND = null,
};

/// What a row draws that comes from the profile rather than the client, worked out again only when either changes.
const Look = struct {
    /// Null for the default name colour.
    name_color: ?u32,
    system_color: u32,
    /// The character's own or unique active border colour, else the shown active colour.
    active_color: u32,
    is_hidden: bool,
};

const LookKey = struct {
    hwnd: win32.HWND,
    revision: u32,
};

/// Who is active and dragged at one render, which decides each row's state.
const Focus = struct {
    active_hwnd: ?win32.HWND,
    dragged_hwnd: ?win32.HWND,
    /// Which phase a flashing alert's border is in.
    now: win32.Ticks,

    fn stateOf(self: Focus, client: *const Client) config_mod.ThumbnailState {
        return state.renderState(.{
            .is_dragged = client.hwnd == self.dragged_hwnd,
            .has_alert = isAlerting(&client.notifications),
            .is_focused = client.hwnd == self.active_hwnd,
            .is_minimized = win32.isWindowIconic(client.hwnd),
        });
    }

    /// Also while alerting, which no longer tints the row.
    fn isActive(self: Focus, client: *const Client) bool {
        return client.hwnd == self.active_hwnd and client.hwnd != self.dragged_hwnd;
    }

    /// The newest alert's border colour round the row, or null for none or a flash's off phase.
    fn alertBorder(self: Focus, client: *const Client) ?u32 {
        const newest = client.notifications.newest() orelse return null;
        if (!newest.shows_border or newest.isFlashOff(self.now)) return null;
        if (newest.suppresses_when_focused and client.hwnd == self.active_hwnd) return null;
        return alertColor(&client.notifications);
    }
};

const RowText = struct {
    /// Bold on every row, so a name's width doesn't change as it's activated.
    name_font: win32.HFONT,
    small_font: win32.HFONT,
    /// The small font in bold, for the system or notification at a row's right.
    slot_font: win32.HFONT,
    name_height: i32,
    small_height: i32,
};

/// The room at a row's right: text at `y`, ending at `right` and starting no further left than `min_left`.
const Slot = struct {
    y: i32,
    text_height: i32,
    min_left: i32,
    right: i32,
};

pub const ListWindow = struct {
    panel: PanelWindow,
    /// Borrowed; outlives the window.
    store: *config_mod.ProfileStore,
    /// Borrows store.live.
    config: *const config_mod.Config,
    /// App's PANEL_HOST, which redraws read the clients from and drags snap through.
    host: panel_host.Host,
    /// Borrowed from App; the rows' system and name colours come from it.
    auto_colors: *AutoColorStore,
    instance: win32.HINSTANCE,
    row_input: RowInput,
    /// Indices into the roster's clients at the last render, one per row in display order; characters hidden from the list get none.
    rows: std.ArrayList(usize) = .empty,
    /// Each client's look at the last render, by the same index as the roster's clients.
    looks: std.ArrayList(Look) = .empty,
    /// Which client and roster revision each look was worked out for, by the same index; null for none yet.
    look_keys: std.ArrayList(?LookKey) = .empty,
    /// Set by sync, as a profile change can change every look without touching a client.
    are_looks_stale: bool = true,
    /// What ordering reads of each client at the last render, by the same index; borrows from the roster.
    names: std.ArrayList(list_look.RowNames) = .empty,
    /// Each row's client, for clicks between renders.
    row_source_hwnds: std.ArrayList(win32.HWND) = .empty,
    /// From the last render, top to bottom; a line of rows is as tall as its tallest.
    lines: std.ArrayList(Line) = .empty,
    /// The client whose row is under the cursor.
    hovered_source_hwnd: ?win32.HWND = null,
    /// The configured font in bold, for the rows' names.
    bold_font: gdi_overlay.CachedFont = .{},
    /// The small font in bold, for the rows' systems and notifications.
    small_bold_font: gdi_overlay.CachedFont = .{},
    header_fonts: panel_chrome.HeaderFonts = .{},
    header_input: header_panel.HeaderInput = .{},
    menu: panel_menu.PanelMenu = .{},

    pub fn init(context: panel_host.Context, host: panel_host.Host, row_input: RowInput) !ListWindow {
        const config = &context.store.live;
        try Class.register(context.instance);
        const x = config.list_view.x;
        const y = config.list_view.y;
        const sizes = list_look.metrics(&config.list_view);
        const panel: PanelWindow = try .init(context.allocator, context.instance, LIST_WINDOW_CLASS, "EVE Client List", .{
            .left = x,
            .top = y,
            .right = x + sizes.column_width,
            .bottom = y + sizes.header_height,
        }, config.list_view.always_on_top);
        win32.setClickThroughStyle(panel.hwnd, config.interaction.click_through);
        return .{
            .panel = panel,
            .store = context.store,
            .config = config,
            .host = host,
            .auto_colors = context.auto_colors,
            .instance = context.instance,
            .row_input = row_input,
        };
    }

    pub fn deinit(self: *ListWindow) void {
        self.menu.deinit(self.panel.allocator);
        self.header_fonts.deinit(self.panel.allocator);
        self.bold_font.deinit(self.panel.allocator);
        self.small_bold_font.deinit(self.panel.allocator);
        self.rows.deinit(self.panel.allocator);
        self.looks.deinit(self.panel.allocator);
        self.look_keys.deinit(self.panel.allocator);
        self.names.deinit(self.panel.allocator);
        self.row_source_hwnds.deinit(self.panel.allocator);
        self.lines.deinit(self.panel.allocator);
        self.panel.deinit();
    }

    /// After a profile change: matches the panel to its configured position, and works every row's look out again.
    pub fn sync(self: *ListWindow) void {
        self.are_looks_stale = true;
        self.panel.followPosition(self.config.list_view.x, self.config.list_view.y);
        win32.setClickThroughStyle(self.panel.hwnd, self.config.interaction.click_through);
    }

    /// From the last render; null over the header or an empty cell.
    fn rowSourceAt(self: *const ListWindow, x: i32, y: i32) ?win32.HWND {
        const list_settings = &self.config.list_view;
        if (list_settings.collapsed) return null;
        const line = for (self.lines.items) |candidate| {
            if (y >= candidate.top and y < candidate.bottom) break candidate;
        } else return null;
        if (line.is_heading) return null;
        const column: usize = @intCast(@max(0, @divTrunc(x, list_look.metrics(list_settings).column_width)));
        if (column >= line.row_count) return null;
        const index = line.first_row_index + column;
        if (index >= self.row_source_hwnds.items.len) return null;
        return self.row_source_hwnds.items[index];
    }

    fn hoverRow(self: *ListWindow, source_hwnd: ?win32.HWND) void {
        if (self.hovered_source_hwnd == source_hwnd) return;
        self.hovered_source_hwnd = source_hwnd;
        self.redraw();
    }

    /// As last drawn.
    pub fn headerLayout(self: *const ListWindow) panel_header.Layout {
        return .init(@max(1, self.panel.width), &HEADER_ACTIONS);
    }

    pub fn toggleCollapsed(self: *ListWindow) void {
        panel_section.toggleCollapsed(self.store, SETTINGS_SECTION);
        self.redraw();
    }

    pub fn runHeaderAction(self: *ListWindow, action: panel_header.Action) void {
        switch (action) {
            .pin => panel_section.toggleOnTop(self.store, SETTINGS_SECTION),
            .menu => self.menu.toggle(self.panel.allocator, self.instance, panel_menu.ownerFor(ListWindow, self), self.menuButton() orelse return),
            .clear, .mute => {},
        }
        self.redraw();
        self.menu.refresh();
    }

    /// The ⋯ button in screen pixels.
    fn menuButton(self: *const ListWindow) ?Box {
        const button = self.headerLayout().boxOf(.{ .button = .menu }) orelse return null;
        return panel_menu.screenBox(&self.panel, button);
    }

    pub fn menuContents(self: *const ListWindow) panel_menu_look.Contents {
        // It's shown by the view mode, which belongs to the dialog.
        var contents = panel_section.menuContents(self.config, SETTINGS_SECTION, "Client List Settings\u{2026}", false);
        contents.groups_by_system = self.config.list_view.group_by_system;
        contents.order = self.config.list_view.order;
        return contents;
    }

    pub fn runMenuAction(self: *ListWindow, action: panel_menu_look.Action) void {
        if (!panel_section.runMenuAction(self.store, SETTINGS_SECTION, action)) switch (action) {
            .toggle => |toggle| switch (toggle) {
                .group_by_system => self.store.update(.{ .list_view = .{ .group_by_system = !self.config.list_view.group_by_system } }),
                .keep_on_top, .lock_position => {},
            },
            .order => |order| self.store.update(.{ .list_view = .{ .order = order } }),
            .command => |command| switch (command) {
                .settings => self.host.run(.{ .open_settings = .client_list }),
                .hide => {},
            },
            .opacity => {},
        };
        self.redraw();
    }

    pub fn isPositionLocked(self: *const ListWindow) bool {
        return self.config.list_view.lock_position;
    }

    /// Now, for input that changed what the panel shows, rather than on the next tick.
    pub fn redraw(self: *ListWindow) void {
        const roster = self.host.roster() orelse return;
        self.render(roster, viewOf(self.host.thumbnail_set())) catch |err| {
            slog.err("Failed to redraw list window: {}", .{err});
        };
    }

    fn header(self: *const ListWindow, panel_width: i32, count_text: []const u8) panel_chrome.Header {
        const list_settings = &self.config.list_view;
        return .{
            .layout = .init(panel_width, &HEADER_ACTIONS),
            .title = list_look.HEADER_TEXT,
            .count = count_text,
            .is_collapsed = list_settings.collapsed,
            .hovered = self.header_input.hovered,
            .lit = .init(.{ .pin = list_settings.always_on_top }),
            .accent = self.config.accent_color,
        };
    }

    pub fn saveWindowPosition(self: *const ListWindow) void {
        panel_section.savePosition(self.store, SETTINGS_SECTION, &self.panel);
    }

    /// Null for a message left to Windows.
    pub fn handleMessage(self: *ListWindow, hwnd: win32.HWND, msg: win32.UINT, wParam: win32.WPARAM, lParam: win32.LPARAM) ?win32.LRESULT {
        _ = wParam;
        switch (msg) {
            win32.WM_MOUSEMOVE => {
                self.hoverRow(self.rowSourceAt(win32.lparamX(lParam), win32.lparamY(lParam)));
                return 0;
            },
            win32.WM_MOUSELEAVE => {
                self.hoverRow(null);
                return 0;
            },
            win32.WM_LBUTTONDOWN => {
                const source_hwnd = self.rowSourceAt(win32.lparamX(lParam), win32.lparamY(lParam)) orelse return 0;
                self.row_input.press(hwnd, source_hwnd);
                return 0;
            },
            win32.WM_LBUTTONUP => {
                self.row_input.release(hwnd);
                return 0;
            },
            win32.WM_SETCURSOR => {
                // Rows only: the header is the drag handle.
                const hit_test: win32.LRESULT = @as(u16, @truncate(@as(usize, @bitCast(lParam))));
                if (hit_test == win32.HTCLIENT and self.row_input.apply_hover_cursor()) return 1;
                return null;
            },
            else => return null,
        }
    }

    /// Assigns a unique colour the first time a name or system needs one, as the thumbnails do.
    fn lookOf(self: *const ListWindow, client: *const Client) Look {
        const config = self.config;
        const is_logged_in = !scout.isGenericCharacterName(client.character_name);
        const border_colors = if (is_logged_in) self.auto_colors.characterBorderColors(config, client.character_name) else null;
        const own_active_color = if (border_colors) |colors| colors.active_border_color else null;
        return .{
            .name_color = if (is_logged_in) self.auto_colors.listNameColor(config, client.character_name) else null,
            .system_color = window.systemColor(config, self.auto_colors, client.system_name),
            .active_color = own_active_color orelse config.shownColors().active_color,
            .is_hidden = config.isHiddenFromClientList(client.character_name),
        };
    }

    /// Uses cycling's exclusions, which go by name.
    fn isExcluded(self: *const ListWindow, client: *const Client) bool {
        const exclusions = self.host.exclusions() orelse return false;
        return exclusions.contains(client.character_name);
    }

    /// Puts `rows` in the configured order and records each row's client.
    fn sortRows(self: *ListWindow, clients: []const Client) !void {
        const list_settings = &self.config.list_view;
        try list_look.orderRows(self.panel.allocator, self.rows.items, self.names.items, .{
            .order = list_settings.order,
            .configured = self.config.characters.items,
            .groups_by_system = list_settings.group_by_system,
        });
        try self.row_source_hwnds.resize(self.panel.allocator, self.rows.items.len);
        for (self.rows.items, self.row_source_hwnds.items) |client_index, *hwnd| hwnd.* = clients[client_index].hwnd;
    }

    /// A hash of everything that affects the rendered pixels, to skip the redraw when nothing changed.
    fn computeRenderSignature(self: *const ListWindow, clients: []const Client, focus: Focus, panel_header_state: *const panel_chrome.Header) u64 {
        const list_settings = &self.config.list_view;
        var hasher: std.hash.Wyhash = .init(0);
        panel_chrome.hashHeader(&hasher, panel_header_state);
        hasher.update(std.mem.asBytes(&self.rows.items.len));
        hasher.update(std.mem.asBytes(&list_settings.columns));
        hasher.update(std.mem.asBytes(&list_settings.column_width));
        hasher.update(std.mem.asBytes(&list_settings.order));
        hasher.update(std.mem.asBytes(&list_settings.group_by_system));
        hasher.update(std.mem.asBytes(&list_settings.opacity));
        hasher.update(list_settings.font_name);
        hasher.update(std.mem.asBytes(&list_settings.font_size));
        hasher.update(std.mem.asBytes(&list_settings.font_weight));
        hasher.update(std.mem.asBytes(&list_settings.show_system_name));
        hasher.update(std.mem.asBytes(&list_settings.show_system_security));
        hasher.update(std.mem.asBytes(&list_settings.indicator_style));
        hasher.update(std.mem.asBytes(&list_settings.show_notifications));
        hasher.update(std.mem.asBytes(&list_settings.notification_color));
        if (list_settings.notification_chip_color) |*chip_color| hasher.update(std.mem.asBytes(chip_color));
        hasher.update(std.mem.asBytes(&list_settings.show_incoming_dps));
        hasher.update(std.mem.asBytes(&list_settings.show_incoming_prefix));
        hasher.update(std.mem.asBytes(&list_settings.incoming_dps_color));
        hasher.update(std.mem.asBytes(&list_settings.show_outgoing_dps));
        hasher.update(std.mem.asBytes(&list_settings.show_outgoing_prefix));
        hasher.update(std.mem.asBytes(&list_settings.outgoing_dps_color));
        hasher.update(std.mem.asBytes(&list_settings.show_mining_rate));
        hasher.update(std.mem.asBytes(&list_settings.show_mining_prefix));
        hasher.update(std.mem.asBytes(&list_settings.show_mining_lasers));
        hasher.update(std.mem.asBytes(&list_settings.mining_rate_color));
        hasher.update(std.mem.asBytes(&list_settings.show_bounty_rate));
        hasher.update(std.mem.asBytes(&list_settings.show_bounty_prefix));
        hasher.update(std.mem.asBytes(&list_settings.bounty_rate_color));
        hasher.update(std.mem.asBytes(&list_settings.show_totals));
        hasher.update(std.mem.asBytes(&self.config.bounty.isk_rate_unit));
        hasher.update(std.mem.asBytes(&self.config.mining.m3_rate_unit));
        const hovered_address: usize = if (self.hovered_source_hwnd) |hovered| @intFromPtr(hovered) else 0;
        hasher.update(std.mem.asBytes(&hovered_address));
        // Rows are hashed before they're sorted, so the configured order has to be hashed itself.
        if (list_settings.order == .configured_characters) {
            for (self.config.characters.items) |character| hashString(&hasher, character.name);
        }

        for (self.rows.items) |client_index| {
            const client = &clients[client_index];
            const look = &self.looks.items[client_index];
            const render_state = focus.stateOf(client);
            hashString(&hasher, client.character_name);
            hashString(&hasher, client.display_name);
            hashString(&hasher, client.system_name);
            hasher.update(std.mem.asBytes(&render_state));
            hasher.update(std.mem.asBytes(&self.isExcluded(client)));
            hasher.update(std.mem.asBytes(&client.stats.incoming_dps));
            hasher.update(std.mem.asBytes(&client.stats.outgoing_dps));
            hasher.update(std.mem.asBytes(&client.stats.mining_rate));
            hasher.update(std.mem.asBytes(&client.stats.active_laser_count));
            hasher.update(std.mem.asBytes(&client.stats.fitted_laser_count));
            hasher.update(std.mem.asBytes(&client.stats.bounty_isk_rate));
            hasher.update(std.mem.asBytes(&client.stats.has_dps));
            hasher.update(std.mem.asBytes(&client.stats.has_mining));
            hasher.update(std.mem.asBytes(&client.stats.has_bounty));
            if (client.system_name.len > 0) hasher.update(std.mem.asBytes(&look.system_color));
            if (look.name_color) |name_color| hasher.update(std.mem.asBytes(&name_color));
            if (focus.isActive(client)) hasher.update(std.mem.asBytes(&look.active_color));
            // An optional's padding is undefined, so it isn't hashed itself.
            const alert_border: u32 = focus.alertBorder(client) orelse 0;
            hasher.update(std.mem.asBytes(&alert_border));
            for (client.notifications.items()) |notification| {
                hashString(&hasher, notification.text);
                hasher.update(std.mem.asBytes(&notification.border_color_override));
                hasher.update(std.mem.asBytes(&notification.text_color_override));
                hasher.update(std.mem.asBytes(&notification.chip_color_override));
                hasher.update(std.mem.asBytes(&notification.shows_text));
                if (notification.lead) |lead| hasher.update(std.mem.asBytes(&lead.color));
            }
        }

        return hasher.final();
    }

    fn statSettings(self: *const ListWindow) list_look.StatSettings {
        const config = self.config;
        return .{ .list_settings = &config.list_view, .mining = &config.mining, .bounty = &config.bounty };
    }

    /// In writing order; empty when the list shows none.
    fn statReadings(self: *const ListWindow, client: *const Client, out: *[list_look.STAT_COUNT]list_look.StatReading) []const list_look.StatReading {
        const config = self.config;
        const settings = self.statSettings();
        const stats = &client.stats;
        var reading_count: usize = 0;
        for (std.enums.values(list_look.Stat)) |stat| {
            if (!list_look.showsStat(settings, stat)) continue;
            const unit = list_look.rateUnit(settings, stat);
            const period_seconds: f32 = if (unit) |known| known.seconds() else 1.0;
            const per_second = switch (stat) {
                .incoming_dps => stats.shownIncoming(),
                .outgoing_dps => stats.shownOutgoing(),
                .mining_rate => stats.shownMining(),
                .bounty_rate => stats.shownBounty(),
            } orelse continue;
            const shows_lasers = stat == .mining_rate and config.list_view.show_mining_lasers;
            out[reading_count] = .{
                .stat = stat,
                .value = per_second * period_seconds,
                .has_prefix = list_look.hasPrefix(&config.list_view, stat),
                .unit = unit,
                .active_laser_count = if (shows_lasers) stats.active_laser_count else 0,
                .fitted_laser_count = if (shows_lasers) stats.fitted_laser_count else 0,
            };
            reading_count += 1;
        }
        return out[0..reading_count];
    }

    /// Called every tick; redraws only when the render signature changed.
    pub fn render(self: *ListWindow, roster: *const Roster, view: View) !void {
        const list_settings = &self.config.list_view;
        self.panel.followTopmost(list_settings.always_on_top);
        try self.panel.ensureFont("List View", list_settings.font_name, list_settings.font_size, list_settings.font_weight);
        try self.panel.ensureSmallFont("List View small", list_settings.font_name, list_look.smallFontSize(list_settings.font_size), list_settings.font_weight);
        try self.bold_font.ensure(self.panel.allocator, "List View names", list_settings.font_name, list_settings.font_size, list_settings.font_weight.bolded());
        try self.small_bold_font.ensure(self.panel.allocator, "List View systems", list_settings.font_name, list_look.smallFontSize(list_settings.font_size), list_settings.font_weight.bolded());

        const clients = roster.clients.items;
        const focus: Focus = .{ .active_hwnd = roster.active_hwnd, .dragged_hwnd = view.dragged_hwnd, .now = win32.Ticks.now() };
        const known_count = self.look_keys.items.len;
        try self.looks.resize(self.panel.allocator, clients.len);
        try self.look_keys.resize(self.panel.allocator, clients.len);
        if (clients.len > known_count) @memset(self.look_keys.items[known_count..], null);
        try self.names.resize(self.panel.allocator, clients.len);
        self.rows.clearRetainingCapacity();
        var has_visible_row = false;
        for (clients, self.looks.items, self.look_keys.items, self.names.items, 0..) |*client, *look, *look_key, *row_names, i| {
            const key: LookKey = .{ .hwnd = client.hwnd, .revision = client.revision };
            if (self.are_looks_stale or !std.meta.eql(look_key.*, key)) {
                look.* = self.lookOf(client);
                look_key.* = key;
            }
            row_names.* = .{ .display_name = client.display_name, .character_name = client.character_name, .system_name = client.system_name };
            if (look.is_hidden) continue;
            try self.rows.append(self.panel.allocator, i);
            // Shown for the same reasons a hidden thumbnail stays up: a revealing alert or a drag.
            if (view.are_thumbnails_shown or client.notifications.revealsThumbnail() or client.hwnd == view.dragged_hwnd) has_visible_row = true;
        }
        self.are_looks_stale = false;
        // Also hidden once the visibility toggle or auto-hide has hidden every client.
        if (!has_visible_row) {
            self.menu.close();
            self.panel.hide();
            return;
        }

        const columns = list_look.effectiveColumns(list_settings.columns, self.rows.items.len);
        const sizes = list_look.metrics(list_settings);
        const panel_width = columns * sizes.column_width;
        var count_buffer: [list_look.COUNT_TEXT_MAX]u8 = undefined;
        const panel_header_state = self.header(panel_width, list_look.countText(&count_buffer, self.rows.items.len));
        const signature = self.computeRenderSignature(clients, focus, &panel_header_state);
        if (self.panel.isUnchanged(signature)) return;

        try self.sortRows(clients);
        // Room for stats whether or not there are any yet, so the list doesn't grow when combat starts.
        const row_height = if (list_look.showsAnyStat(self.statSettings())) sizes.stats_row_height else sizes.row_height;
        const lines_bottom = try list_look.layOutLines(self.panel.allocator, &self.lines, self.rows.items, self.names.items, .{
            .columns = @intCast(columns),
            .groups_by_system = list_settings.group_by_system,
            .top = sizes.header_height,
            .row_height = row_height,
        });
        try self.header_fonts.ensure(self.panel.allocator);

        const is_collapsed = list_settings.collapsed;
        // Kept while every rate is zero, so the list doesn't grow when combat starts; it pads the bottom itself.
        const shows_totals = list_look.showsTotals(self.statSettings());
        const content_bottom = if (shows_totals) lines_bottom + sizes.footer_height else lines_bottom + list_look.BOTTOM_PADDING;
        const panel_height = panel_header.panelHeight(is_collapsed, content_bottom);
        const frame = try panel_chrome.beginFrame(&self.panel, &self.header_fonts, &panel_header_state, panel_width, panel_height);
        defer frame.end();
        const bitmap = frame.bitmap;
        const dc = frame.dc;
        const canvas = frame.canvas;
        if (is_collapsed) {
            self.drawSummary(canvas, dc, clients, focus, frame.summary_left, panel_header_state.layout.content_right);
        } else {
            var row_text: ?RowText = null;
            if (self.panel.font.handle) |regular_font| {
                if (self.panel.small_font.handle) |small_font| {
                    const name_font = self.bold_font.handle orelse regular_font;
                    _ = win32.SelectObject(dc, small_font);
                    const small_height = panel_chrome.lineHeight(dc);
                    _ = win32.SelectObject(dc, name_font);
                    row_text = .{
                        .name_font = name_font,
                        .small_font = small_font,
                        .slot_font = self.small_bold_font.handle orelse small_font,
                        .name_height = panel_chrome.lineHeight(dc),
                        .small_height = small_height,
                    };
                }
            }
            for (self.lines.items) |line| {
                if (line.is_heading) {
                    self.drawHeading(canvas, dc, clients, line, panel_width);
                    continue;
                }
                for (0..line.row_count) |column| self.drawRow(bitmap, clients, self.rows.items[line.first_row_index + column], line, column, sizes.column_width, row_text, focus);
            }
            if (shows_totals) {
                if (row_text) |text| self.drawTotals(canvas, dc, clients, text, lines_bottom, sizes.footer_height, panel_width);
            }
        }

        panel_chrome.finish(canvas);
        self.panel.present(list_settings.opacity, signature);
    }

    /// The active client, and how many are alerting, after the title of a collapsed list.
    fn drawSummary(self: *const ListWindow, canvas: pixel_buffer.Canvas, dc: win32.HDC, clients: []const Client, focus: Focus, left: i32, right: i32) void {
        var active_index: ?usize = null;
        var alert_count: usize = 0;
        for (self.rows.items) |client_index| {
            switch (focus.stateOf(&clients[client_index])) {
                .active => active_index = client_index,
                .alert => alert_count += 1,
                .inactive, .minimized, .dragging => {},
            }
        }
        var alert_buffer: [ALERT_TEXT_MAX]u8 = undefined;
        const alert_text = if (alert_count == 0) "" else alertText(&alert_buffer, alert_count);
        var text_left = left;
        if (active_index) |index| text_left = panel_chrome.drawSummaryDot(canvas, left, self.looks.items[index].active_color);
        const runs = [_]panel_chrome.Run{
            .{ .text = if (active_index) |index| clients[index].display_name else "", .color = palette.TEXT_SECONDARY },
            .{ .text = alert_text, .color = palette.ERROR, .fill = palette.ERROR_TINT },
        };
        panel_chrome.drawSummary(canvas, dc, &self.header_fonts, text_left, right, &runs);
    }

    /// The system's name and security, a rule, and how many clients are there.
    fn drawHeading(self: *const ListWindow, canvas: pixel_buffer.Canvas, dc: win32.HDC, clients: []const Client, line: Line, panel_width: i32) void {
        const font = self.header_fonts.small.handle orelse return;
        _ = win32.SelectObject(dc, font);
        const text_height = panel_chrome.lineHeight(dc);
        const y = line.top + @divTrunc(line.bottom - line.top - text_height, 2);
        const right = panel_width - list_look.PADDING_X;
        const system_name = clients[self.rows.items[line.first_row_index]].system_name;
        var heading_buffer: [HEADING_TEXT_MAX]u8 = undefined;
        const heading = if (system_name.len == 0) list_look.NO_SYSTEM_TEXT else std.ascii.upperString(&heading_buffer, system_name[0..@min(system_name.len, heading_buffer.len)]);

        var count_buffer: [list_look.COUNT_TEXT_MAX]u8 = undefined;
        const count_text = list_look.countText(&count_buffer, line.row_count);
        const count_left = right - panel_chrome.textWidth(dc, count_text);
        panel_chrome.drawLine(dc, count_text, count_left, y, list_look.MUTED);
        const text_right = count_left - list_look.GROUP_HEADING_GAP;

        var x = list_look.PADDING_X;
        x += panel_chrome.drawFitted(dc, heading, x, y, list_look.MUTED, text_right - x);
        if (self.config.list_view.show_system_security) security_suffix: {
            const system = universe.findSystem(system_name) orelse break :security_suffix;
            const security_tenths = universe.systemInfo(system).security_tenths;
            var security_buffer: [security.SECURITY_TEXT_MAX]u8 = undefined;
            x += list_look.SECURITY_GAP;
            if (x < text_right) x += panel_chrome.drawFitted(dc, security.securityText(&security_buffer, security_tenths), x, y, security.securityTextColor(security_tenths), text_right - x);
        }
        const rule_left = x + list_look.GROUP_HEADING_GAP;
        const rule_top = line.top + @divTrunc(line.bottom - line.top, 2);
        pixel_buffer.fillBox(canvas, .{ .left = rule_left, .top = rule_top, .right = text_right, .bottom = rule_top + 1 }, list_look.DIVIDER);
    }

    /// A rule, then each rate the rows show added up.
    fn drawTotals(self: *const ListWindow, canvas: pixel_buffer.Canvas, dc: win32.HDC, clients: []const Client, text: RowText, top: i32, height: i32, panel_width: i32) void {
        var totals: list_look.Totals = .initFill(.{});
        for (self.rows.items) |client_index| {
            var readings_buffer: [list_look.STAT_COUNT]list_look.StatReading = undefined;
            list_look.addReadings(&totals, self.statReadings(&clients[client_index], &readings_buffer));
        }
        pixel_buffer.fillBox(canvas, .{ .left = 0, .top = top, .right = panel_width, .bottom = top + 1 }, list_look.DIVIDER);
        const y = top + @divTrunc(height - text.small_height, 2);
        const left = list_look.PADDING_X;
        const right = panel_width - list_look.PADDING_X;
        _ = win32.SelectObject(dc, text.slot_font);
        const label_width = panel_chrome.drawFitted(dc, list_look.TOTALS_TEXT, left, y, list_look.MUTED, right - left);
        _ = win32.SelectObject(dc, text.small_font);
        var readings_buffer: [list_look.STAT_COUNT]list_look.StatReading = undefined;
        drawStats(canvas, dc, &self.config.list_view, list_look.totalReadings(self.statSettings(), &totals, &readings_buffer), left + label_width + list_look.STAT_GAP, y, right);
    }

    /// `column` is within `line`; `client_index` is into `clients`.
    fn drawRow(self: *const ListWindow, bitmap: *const gdi_overlay.OverlayBitmap, clients: []const Client, client_index: usize, line: Line, column: usize, column_width: i32, row_text: ?RowText, focus: Focus) void {
        const list_settings = &self.config.list_view;
        const canvas = bitmap.canvas();
        const client = &clients[client_index];
        const look = &self.looks.items[client_index];
        const row_top = line.top;
        const row_height = line.bottom - line.top;
        const column_left: i32 = @as(i32, @intCast(column)) * column_width;
        const render_state = focus.stateOf(client);
        const is_active = focus.isActive(client);
        const is_alert = render_state == .alert;
        const is_excluded = self.isExcluded(client);
        const active_color = look.active_color;

        const background: u32 = if (is_active)
            list_look.activeTint(active_color)
        else if (self.hovered_source_hwnd == client.hwnd)
            list_look.ROW_HOVER
        else
            list_look.PANEL;
        if (background != list_look.PANEL) pixel_buffer.fillBox(canvas, .{
            .left = column_left,
            .top = row_top,
            .right = column_left + column_width,
            .bottom = row_top + row_height,
        }, background);
        if (focus.alertBorder(client)) |border_color| {
            const inset = list_look.ALERT_BORDER_INSET;
            pixel_buffer.drawRectOutline(canvas, column_left + inset, row_top + inset, @intCast(column_width - 2 * inset), @intCast(row_height - 2 * inset), list_look.ALERT_BORDER_WIDTH, border_color);
        }

        const badge_color: u32 = if (is_excluded)
            list_look.BADGE_EXCLUDED
        else if (is_alert)
            list_look.BADGE_ALERT
        else if (is_active)
            active_color
        else if (render_state == .minimized)
            list_look.BADGE_MINIMIZED
        else
            list_look.BADGE_INACTIVE;
        const indicator_style = list_settings.indicator_style;
        const center_y = row_top + @divTrunc(row_height, 2);
        drawIndicator(canvas, indicator_style, column_left + list_look.PADDING_X + list_look.LIT_BADGE_RADIUS, center_y, badge_color, if (!is_excluded and (is_active or is_alert)) background else null);

        const text = row_text orelse return;
        const dc = bitmap.mem_dc;
        const text_left = column_left + list_look.textLeft(indicator_style);
        const right_x = column_left + column_width - list_look.PADDING_X;
        var readings_buffer: [list_look.STAT_COUNT]list_look.StatReading = undefined;
        const readings = self.statReadings(client, &readings_buffer);

        _ = win32.SelectObject(dc, text.slot_font);
        const slot_left = self.drawRightSlot(canvas, dc, client, look, .{
            .y = center_y - @divTrunc(text.small_height, 2),
            .text_height = text.small_height,
            .min_left = text_left + list_look.MIN_NAME_WIDTH,
            .right = right_x,
        });
        const name_right = if (slot_left < right_x) slot_left - list_look.SLOT_GAP else right_x;

        const text_height = if (readings.len > 0) text.name_height + list_look.LINE_GAP + text.small_height else text.name_height;
        const name_y = row_top + @divTrunc(row_height - text_height, 2);
        _ = win32.SelectObject(dc, text.name_font);
        const name_color: u32 = if (is_excluded)
            list_look.MUTED
        else
            look.name_color orelse if (is_active) list_look.ACTIVE_NAME else list_look.NAME;
        _ = panel_chrome.drawFitted(dc, client.display_name, text_left, name_y, name_color, name_right - text_left);

        if (readings.len == 0) return;
        _ = win32.SelectObject(dc, text.small_font);
        drawStats(canvas, dc, list_settings, readings, text_left, name_y + text.name_height + list_look.LINE_GAP, name_right);
    }

    /// The newest notification's pill, else "Excluded", else the system and security unless grouped; returns where it starts, or `slot.right` if empty.
    fn drawRightSlot(self: *const ListWindow, canvas: pixel_buffer.Canvas, dc: win32.HDC, client: *const Client, look: *const Look, slot: Slot) i32 {
        const list_settings = &self.config.list_view;
        var notification_buffer: [TEXT_BUFFER_SIZE]u8 = undefined;
        const alerts = &client.notifications;
        const newest = if (list_settings.show_notifications) alerts.newestWithText() else null;
        if (newest) |notification| {
            const line = template.oneLine(notification.text, &notification_buffer);
            const text_color = notification.text_color_override orelse list_settings.notification_color;
            const lead: Lead = if (notification.lead) |lead| .{ .length = @min(lead.length, line.len), .color = lead.color } else .{ .length = 0, .color = text_color };
            return drawPill(canvas, dc, slot, line, lead, text_color, .{ .alert = alertColor(alerts), .chip = notification.chip_color_override orelse list_settings.notification_chip_color });
        }
        if (self.isExcluded(client)) return drawRightAligned(dc, slot, "Excluded", list_look.MUTED);
        // Grouped rows sit under their system's heading.
        if (!list_settings.show_system_name or list_settings.group_by_system or client.system_name.len == 0) return slot.right;

        var system_slot = slot;
        if (list_settings.show_system_security) security_suffix: {
            const system = universe.findSystem(client.system_name) orelse break :security_suffix;
            const security_tenths = universe.systemInfo(system).security_tenths;
            var security_buffer: [security.SECURITY_TEXT_MAX]u8 = undefined;
            system_slot.right = drawRightAligned(dc, slot, security.securityText(&security_buffer, security_tenths), security.securityTextColor(security_tenths)) - list_look.SECURITY_GAP;
        }
        return drawRightAligned(dc, system_slot, client.system_name, look.system_color);
    }
};

/// A notification's first bytes, drawn in their own colour.
const Lead = struct { length: usize, color: u32 };

const PillColors = struct {
    /// The newest notification's border colour.
    alert: u32,
    /// The pill's notification's own colour, else the list's chip colour; null for a shade of `alert`.
    chip: ?u32,
};

/// The thumbnails' visibility and drag, from App's current set.
pub fn viewOf(thumbnail_set: ?*const ThumbnailSet) View {
    const active_set = thumbnail_set orelse return .{};
    return .{ .are_thumbnails_shown = active_set.thumbnailsShown(), .dragged_hwnd = active_set.draggedSourceHwnd() };
}

fn alertText(buffer: *[ALERT_TEXT_MAX]u8, count: usize) []const u8 {
    return std.mem.print(buffer, "{d} {s}", .{ count, if (count == 1) "alert" else "alerts" }) catch unreachable;
}

/// Whether the thumbnail would show an alert: any entry with text, or a border on the newest, since only the newest sets the border.
fn isAlerting(alerts: *const NotificationStack) bool {
    const newest = alerts.newest() orelse return false;
    return newest.shows_border or alerts.newestWithText() != null;
}

/// The newest notification's border colour, for the row's border and pill.
fn alertColor(alerts: *const NotificationStack) u32 {
    const notification = alerts.newest() orelse return list_look.BADGE_ALERT;
    return notification.border_color_override orelse list_look.BADGE_ALERT;
}

/// `glow_background` is set for a lit dot, whose halo is blended onto it.
fn drawIndicator(canvas: pixel_buffer.Canvas, style: types.ListIndicatorStyle, center_x: i32, center_y: i32, argb: u32, glow_background: ?u32) void {
    const radius = if (glow_background != null) list_look.LIT_BADGE_RADIUS else list_look.BADGE_RADIUS;
    switch (style) {
        .dot => {
            if (glow_background) |background| pixel_buffer.fillCircle(canvas, center_x, center_y, @floatFromInt(radius + list_look.GLOW_WIDTH), list_look.glowColor(argb, background));
            pixel_buffer.fillCircle(canvas, center_x, center_y, @floatFromInt(radius), argb);
        },
        .square => pixel_buffer.fillBox(canvas, .{
            .left = center_x - radius,
            .top = center_y - radius,
            .right = center_x + radius,
            .bottom = center_y + radius,
        }, argb),
        .none => {},
    }
}

/// Cut short rather than start left of `slot.min_left`; returns where it starts, or `slot.right` when there's no room.
fn drawRightAligned(dc: win32.HDC, slot: Slot, text: []const u8, argb: u32) i32 {
    if (slot.right <= slot.min_left) return slot.right;
    const left = @max(slot.min_left, slot.right - panel_chrome.wideTextWidth(dc, text));
    _ = panel_chrome.drawFitted(dc, text, left, slot.y, argb, slot.right - left);
    return left;
}

/// Outlined in a shade of `colors.alert`; returns where it starts, or `slot.right` when there's no room.
fn drawPill(canvas: pixel_buffer.Canvas, dc: win32.HDC, slot: Slot, text: []const u8, lead: Lead, text_color: u32, colors: PillColors) i32 {
    const padding = list_look.PILL_PADDING_X;
    const room = slot.right - slot.min_left - 2 * padding;
    if (room <= 0) return slot.right;
    const text_width = @min(panel_chrome.wideTextWidth(dc, text), room);
    const left = slot.right - text_width - 2 * padding;
    const pill: Box = .{ .left = left, .top = slot.y - 1, .right = left + text_width + 2 * padding, .bottom = slot.y + slot.text_height + 1 };
    pixel_buffer.fillRoundedBox(canvas, pill, list_look.PILL_RADIUS, list_look.pillBorder(colors.alert));
    pixel_buffer.fillRoundedBox(canvas, pill.inset(1), list_look.PILL_RADIUS - 1, list_look.pillFill(colors.alert, colors.chip));
    const lead_width = panel_chrome.drawFitted(dc, text[0..lead.length], left + padding, slot.y, lead.color, text_width);
    _ = panel_chrome.drawFitted(dc, text[lead.length..], left + padding + lead_width, slot.y, text_color, text_width - lead_width);
    return left;
}

/// Each reading in its own colour, left to right, mining's lasers after its rate; stops at the first that won't fit before `right`.
fn drawStats(canvas: pixel_buffer.Canvas, dc: win32.HDC, list_settings: *const config_mod.ListViewConfig, readings: []const list_look.StatReading, left: i32, y: i32, right: i32) void {
    const laser_size: laser_glyphs.Size = .forFont(@floatFromInt(list_look.smallFontSize(list_settings.font_size)));
    var x = left;
    for (readings) |reading| {
        var stat_buffer: [list_look.STAT_TEXT_MAX]u8 = undefined;
        var writer: std.Io.Writer = .fixed(&stat_buffer);
        list_look.writeStat(&writer, reading);
        const reading_text = writer.buffered();
        const text_width = panel_chrome.textWidth(dc, reading_text);
        const lasers_width = if (reading.fitted_laser_count == 0) 0 else list_look.LASER_GAP + laser_size.width(reading.fitted_laser_count);
        if (x + text_width + lasers_width > right) return;
        const color = list_look.statColor(list_settings, reading.stat);
        panel_chrome.drawLine(dc, reading_text, x, y, color);
        if (reading.fitted_laser_count > 0) drawLasers(canvas, dc, laser_size, reading, x + text_width + list_look.LASER_GAP, y, color);
        x += text_width + lasers_width + list_look.STAT_GAP;
    }
}

/// Centred on the line of text at `y` in the font selected into `dc`, and recorded as text for the state file.
fn drawLasers(canvas: pixel_buffer.Canvas, dc: win32.HDC, size: laser_glyphs.Size, reading: list_look.StatReading, left: i32, y: i32, color: u32) void {
    const lasers: laser_glyphs.Lasers = .{ .active_count = reading.active_laser_count, .fitted_count = reading.fitted_laser_count };
    laser_glyphs.draw(canvas, size, lasers, left, y + @divTrunc(panel_chrome.lineHeight(dc), 2), color | 0xFF00_0000);
    var name_buffer: [LASER_NAME_MAX]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&name_buffer);
    stat_text.writeLasers(&writer, lasers.active_count, lasers.fitted_count);
    panel_chrome.recordText(dc, writer.buffered(), left, y, color);
}

/// Length-prefixed, so swapping "Bob" and "BobBob" can't leave the hashed byte stream unchanged.
fn hashString(hasher: *std.hash.Wyhash, text: []const u8) void {
    hasher.update(std.mem.asBytes(&text.len));
    hasher.update(text);
}
