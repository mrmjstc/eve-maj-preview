//! The window the History and Intel panels share: a header panel listing a notification history, set by its own settings section.
const std = @import("std");
const clock = @import("../platform/clock.zig");
const panel_window = @import("../platform/panel_window.zig");
const text = @import("../platform/text.zig");
const window_event = @import("../platform/window_event.zig");
const geometry = @import("../util/geometry.zig");
const config_mod = @import("../config.zig");
const history_mod = @import("../notifications/history.zig");
const header_panel = @import("header_panel.zig");
const history_look = @import("history_look.zig");
const history_rows = @import("history_rows.zig");
const panel_chrome = @import("panel_chrome.zig");
const panel_header = @import("panel_header.zig");
const panel_look = @import("panel_look.zig");
const panel_host = @import("panel_host.zig");
const panel_lifecycle = @import("panel_lifecycle.zig");
const panel_menu = @import("panel_menu.zig");
const panel_menu_look = @import("panel_menu_look.zig");
const panel_section = @import("panel_section.zig");
const theme_mod = @import("theme.zig");
const log = @import("../log.zig");

const PanelWindow = panel_window.PanelWindow;
const WindowEvent = window_event.WindowEvent;
const slog = log.Scoped("history_window");

/// What a render hands its panel's `Content.draw`.
pub const Scene = struct {
    /// The whole history's, which the window's rows index; borrowed for the draw.
    entries: []const history_mod.Entry,
    width: i32,
    height: i32,
    /// Where a collapsed panel's summary ends; it starts at the frame's summary_left.
    summary_right: i32,
};

/// `Content` is one panel's part: its rows' own state, and how it builds, hashes and draws them and takes the mouse.
/// `Content` decls: `section`, its Config field and SettingsPage tag, then `name`, `History`, `Links`, its class, title, header and settings label.
/// `Content` functions: `init`, `filter`, `buildRows`, `hash`, `draw`, `onLeftClick`, `onMouseMove`, `onMouseLeave`, and `clear` for a clear button.
/// `Content` menu functions: `onRightClick`, `closeMenu` and `deinit`, for a menu on its rows.
/// `Content` timer function: `onTimer`, for a timer it starts on the window's panel.
/// `Content` scrolling functions: `onWheel`, and `endDrag` for a drag with the pointer captured, both returning whether there was anything to do.
pub fn HistoryWindow(comptime Content: type) type {
    return struct {
        const Self = @This();
        const Settings = @FieldType(config_mod.Config, Content.section);
        const Class = header_panel.HeaderPanel(Self, Content.class_name);

        /// What the window borrows from App.
        pub const Links = struct {
            host: panel_host.Host,
            /// Outlives the panel.
            history: Content.History,
            /// What only this panel's `Content` needs.
            content: Content.Links,
        };

        panel: PanelWindow,
        /// Borrowed; outlives the window.
        store: *config_mod.ProfileStore,
        /// Borrowed; outlives the window.
        config: *const config_mod.Config,
        host: panel_host.Host,
        instance: panel_window.Instance,
        /// Borrowed; outlives the window.
        history: Content.History,
        /// What the last render listed; owned.
        rows: std.ArrayList(history_look.Row) = .empty,
        hovered_row: ?usize = null,
        /// The configured font, in the theme's weight for names; for what leads each row.
        name_font: text.CachedFont = .{},
        header_fonts: panel_chrome.HeaderFonts = .{},
        header_input: header_panel.HeaderInput = .{},
        menu: panel_menu.PanelMenu = .{},
        content: Content,

        /// For panel_lifecycle: makes the window in `slot`, or logs why not and leaves it null.
        pub fn create(slot: *?Self, context: panel_host.Context, links: ?Links) void {
            const started = links orelse {
                slog.err("Failed to create {s} window: the panel wasn't started", .{Content.name});
                return;
            };
            panel_lifecycle.install(Self, slot, init(context, started), null, Content.name);
        }

        /// For panel_lifecycle.
        pub fn destroy(slot: *?Self) void {
            if (slot.*) |*window| window.deinit();
            slot.* = null;
        }

        fn init(context: panel_host.Context, links: Links) !Self {
            const settings = &@field(context.store.live, Content.section);
            try Class.register(context.instance);
            const panel: PanelWindow = try .init(context.allocator, context.instance, Content.class_name, Content.window_title, panel_lifecycle.windowRect(settings), settings.always_on_top);
            return .{
                .panel = panel,
                .store = context.store,
                .config = &context.store.live,
                .host = links.host,
                .instance = context.instance,
                .history = links.history,
                .content = .init(links.content),
            };
        }

        pub fn deinit(self: *Self) void {
            self.menu.deinit(self.panel.panelAllocator());
            if (comptime @hasDecl(Content, "deinit")) Content.deinit(self);
            self.rows.deinit(self.panel.panelAllocator());
            self.header_fonts.deinit(self.panel.panelAllocator());
            self.name_font.deinit(self.panel.panelAllocator());
            self.panel.deinit();
        }

        pub fn section(self: *const Self) *const Settings {
            return &@field(self.config, Content.section);
        }

        pub fn hide(self: *Self) void {
            self.closeMenus();
            self.panel.hide();
        }

        fn closeMenus(self: *Self) void {
            self.menu.close();
            if (comptime @hasDecl(Content, "closeMenu")) Content.closeMenu(self);
        }

        /// Turned on, it closes the menus and clears the hover, which the panel's own input can no longer do.
        pub fn setClickThrough(self: *Self, is_click_through: bool) void {
            self.panel.setClickThrough(is_click_through);
            // A hidden panel's new rows haven't been seen, and its hover clears when the mouse next reaches it.
            if (!is_click_through or !self.panel.isShown()) return;
            self.closeMenus();
            _ = self.header_input.leave();
            Content.onMouseLeave(self);
        }

        pub fn headerLayout(self: *const Self) panel_header.Layout {
            return .init(theme_mod.chosen(self.config.panel_theme), @max(1, self.section().width), &Content.header_actions);
        }

        pub fn toggleCollapsed(self: *Self) void {
            panel_section.toggleCollapsed(self.store, Content.section);
            self.redraw();
        }

        pub fn runHeaderAction(self: *Self, action: panel_header.Action) void {
            switch (action) {
                .pin => panel_section.toggleOnTop(self.store, Content.section),
                .menu => self.menu.toggle(self.panel.panelAllocator(), self.instance, panel_menu.ownerFor(Self, self), self.menuButton() orelse return),
                .mute => if (comptime @hasField(Settings, "mute_sounds")) self.store.updateSection(Content.section, .{ .mute_sounds = !self.section().mute_sounds }),
                .lock => panel_section.toggleLocked(self.store, Content.section),
                .clear => if (comptime @hasDecl(Content, "clear")) Content.clear(self),
            }
            self.redraw();
            self.menu.refresh();
        }

        /// The ⋯ button in screen pixels.
        fn menuButton(self: *const Self) ?geometry.Rect {
            const button = self.headerLayout().boxOf(.{ .button = .menu }) orelse return null;
            return panel_menu.screenBox(&self.panel, button);
        }

        pub fn menuContents(self: *const Self) panel_menu_look.Contents {
            var contents = panel_section.menuContents(self.config, Content.section, Content.settings_label, true);
            if (comptime @hasField(Settings, "group_by_jumps")) contents.groups_by_jumps = self.section().group_by_jumps;
            return contents;
        }

        pub fn runMenuAction(self: *Self, action: panel_menu_look.Action) void {
            if (!panel_section.runMenuAction(self.store, Content.section, action)) switch (action) {
                .command => |command| switch (command) {
                    .settings => self.host.run(.{ .open_settings = @field(panel_host.SettingsPage, Content.section) }),
                    .hide => {
                        self.store.updateSection(Content.section, .{ .hidden = true });
                        self.hide();
                        return;
                    },
                },
                .toggle => |toggle| switch (toggle) {
                    .group_by_jumps => if (comptime @hasField(Settings, "group_by_jumps")) self.store.updateSection(Content.section, .{ .group_by_jumps = !self.section().group_by_jumps }),
                    .keep_on_top, .group_by_system, .lock_position => {},
                },
                .order, .opacity => {},
            };
            self.redraw();
        }

        pub fn isPositionLocked(self: *const Self) bool {
            return self.section().lock_position;
        }

        pub fn saveWindowPosition(self: *const Self) void {
            panel_section.savePosition(self.store, Content.section, &self.panel);
        }

        /// Now, for input that changed what the panel shows, rather than on the next tick.
        pub fn redraw(self: *Self) void {
            // A frame would re-show a hidden panel, which can still be told the mouse left it.
            if (!self.panel.isShown()) return;
            self.render() catch |err| {
                slog.err("Failed to redraw {s} window: {}", .{ Content.name, err });
            };
        }

        /// False for an event left to the OS.
        pub fn handleEvent(self: *Self, event: WindowEvent) bool {
            switch (event) {
                .pointer_move => |point| Content.onMouseMove(self, point.x, point.y),
                .pointer_leave => Content.onMouseLeave(self),
                .left_press => |point| if (!self.section().collapsed) Content.onLeftClick(self, point.x, point.y),
                .right_press => |point| {
                    if (comptime !@hasDecl(Content, "onRightClick")) return false;
                    if (!self.section().collapsed) Content.onRightClick(self, point.x, point.y);
                },
                .timer => |id| if (comptime @hasDecl(Content, "onTimer")) Content.onTimer(self, id) else return false,
                .wheel => |wheel| return if (comptime @hasDecl(Content, "onWheel")) Content.onWheel(self, wheel) else false,
                .left_release => {
                    // Ended first, so the capture_lost from releasing the pointer finds no drag.
                    if (!self.endDrag()) return false;
                    self.panel.releasePointer();
                },
                .capture_lost => return self.endDrag(),
                .set_cursor, .move_ended, .caption_double_click, .right_release, .key_press, .text_input, .focus_lost, .resized, .paint, .close_requested => return false,
            }
            return true;
        }

        fn endDrag(self: *Self) bool {
            return if (comptime @hasDecl(Content, "endDrag")) Content.endDrag(self) else false;
        }

        fn header(self: *const Self) panel_chrome.Header {
            const settings = self.section();
            return .{
                .theme = theme_mod.chosen(self.config.panel_theme),
                .layout = self.headerLayout(),
                .title = Content.header_text,
                .is_collapsed = settings.collapsed,
                .hovered = self.header_input.hovered,
                .lit = .init(.{ .pin = settings.always_on_top, .mute = isMuted(settings), .lock = settings.lock_position }),
                .accent = self.config.accent_color,
            };
        }

        fn isMuted(settings: *const Settings) bool {
            return if (comptime @hasField(Settings, "mute_sounds")) settings.mute_sounds else false;
        }

        /// Every setting in the section is hashed, so none can change without a redraw; reads the entries in place, as most ticks draw nothing.
        fn computeRenderSignature(self: *const Self, panel_header_state: *const panel_chrome.Header) u64 {
            const settings = self.section();
            var hasher: std.hash.Wyhash = .init(0);
            panel_chrome.hashHeader(&hasher, panel_header_state);
            panel_look.hashSettings(&hasher, settings.*);
            hasher.update(std.mem.asBytes(&self.history.revision));
            const hovered_row = self.hovered_row orelse std.math.maxInt(usize);
            hasher.update(std.mem.asBytes(&hovered_row));
            const now: ?clock.Ticks = if (settings.show_timestamp) .now() else null;
            const filter = Content.filter(self);
            for (self.history.entries.items) |*entry| {
                if (filter.allows(entry)) history_rows.hashEntry(&hasher, panel_header_state.theme, entry, &self.config.notifications, now);
            }
            Content.hash(self, &hasher);
            return hasher.final();
        }

        /// Called every tick; redraws only when the render signature changed.
        pub fn render(self: *Self) !void {
            const settings = self.section();
            self.panel.followTopmost(settings.always_on_top);
            const theme = theme_mod.chosen(self.config.panel_theme);
            try panel_chrome.ensureFonts(&self.panel, theme, settings.font_name, settings.font_size, settings.font_weight);
            try self.name_font.ensure(self.panel.panelAllocator(), Content.name ++ " names", theme.fonts.face(settings.font_name), settings.font_size, theme.fonts.nameWeight(settings.font_weight));
            try self.header_fonts.ensure(self.panel.panelAllocator(), theme);

            const panel_header_state = self.header();
            const signature = self.computeRenderSignature(&panel_header_state);
            if (self.panel.isUnchanged(signature)) return;

            const entries = self.history.entries.items;
            try Content.buildRows(self, entries);
            const panel_width: i32 = @max(1, settings.width);
            const panel_height = panel_header.panelHeight(theme, settings.collapsed, settings.height);
            var frame = try panel_chrome.beginFrame(&self.panel, &self.header_fonts, &panel_header_state, panel_width, panel_height);
            Content.draw(self, &frame, .{
                .entries = entries,
                .width = panel_width,
                .height = panel_height,
                .summary_right = panel_header_state.layout.content_right,
            });
            panel_chrome.finish(frame.canvas, theme);
            self.panel.present(settings.opacity, signature);
        }
    };
}
