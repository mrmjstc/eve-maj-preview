//! The configuration window's sidebar tabs, the categories heading them, their pages and the Simple | Standard | Advanced modes picking what they show.
const std = @import("std");
const config = @import("../../config.zig");
const glyphs = @import("glyphs.zig");

/// In Mode's order.
pub const MODE_LABELS = [_][]const u8{ "Simple", "Standard", "Advanced" };

/// How many of the settings the window shows.
pub const Mode = enum {
    /// The basic tabs, with fewer settings on each.
    simple,
    standard,
    /// Adds the rarely changed settings.
    advanced,

    comptime {
        std.debug.assert(std.enums.values(Mode).len == MODE_LABELS.len);
    }

    /// Simple Mode wins in a file that has both on.
    pub fn current(global: *const config.Global) Mode {
        if (global.simple_mode) return .simple;
        return if (global.advanced_mode) .advanced else .standard;
    }
};

/// A heading in the sidebar over the tabs that belong to it.
pub const Category = enum {
    app,
    clients,
    on_screen,
    map,
    input,
    alerts,

    pub fn label(self: Category) []const u8 {
        return switch (self) {
            .app => "APP",
            .clients => "CLIENTS",
            .on_screen => "ON SCREEN",
            .map => "MAP",
            .input => "INPUT",
            .alerts => "ALERTS",
        };
    }
};

/// In sidebar order, each category's tabs together.
pub const Tab = enum {
    overview,
    general,
    characters,
    hotkey_groups,
    client_windows,
    performance,
    thumbnails,
    client_list,
    placement,
    map,
    intel,
    hotkeys,
    mouse,
    notifications,
    event_alerts,
    chat_alerts,
    notification_history,

    pub fn label(self: Tab) []const u8 {
        return switch (self) {
            .overview => "Overview",
            .characters => "Characters",
            .hotkey_groups => "Hotkey Groups",
            .client_windows => "Client Windows",
            .thumbnails => "Thumbnails",
            .client_list => "Client List",
            .placement => "Placement",
            .notification_history => "Alert History",
            .map => "Map",
            .intel => "Intel",
            .hotkeys => "Hotkeys",
            .mouse => "Mouse",
            .notifications => "Alert Options",
            .event_alerts => "Game Events",
            .chat_alerts => "Chat Events",
            .general => "General",
            .performance => "Performance",
        };
    }

    /// Under the tab's name at the top of its pages; empty for one whose pages are isOneColumn, as their sections describe themselves.
    pub fn description(self: Tab) []const u8 {
        return switch (self) {
            .overview => "What's on, and what needs your attention.",
            .general => "The app itself. These settings are the same in every profile.",
            .characters => "Your characters, and how each one differs from the rest.",
            .hotkey_groups => "Characters you play together, and the keys that switch between them.",
            .client_windows => "What the app does with EVE's own windows.",
            .performance => "Make several clients easier on this PC.",
            .thumbnails => "A picture of each client, wherever you put it.",
            .client_list => "A compact panel of client names. Lighter on your PC than thumbnails.",
            .placement => "Where thumbnails go, and how panels line up.",
            .map => "Your regions, with gates, kills and who's there.",
            .intel => "Reports from your intel channels, on the map and in a panel.",
            .hotkeys => "Keys that work anywhere, not just in this window.",
            .mouse => "What clicking and hovering over a thumbnail does.",
            .notifications, .event_alerts, .chat_alerts, .notification_history => "",
        };
    }

    /// Any of its pages is.
    pub fn isOffered(self: Tab, mode: Mode) bool {
        for (std.enums.values(Page)) |page| {
            if (page.tab() == self and page.isOffered(mode)) return true;
        }
        return false;
    }

    pub fn category(self: Tab) Category {
        return switch (self) {
            .characters, .hotkey_groups, .client_windows, .performance => .clients,
            .thumbnails, .client_list, .placement => .on_screen,
            .map, .intel => .map,
            .hotkeys, .mouse => .input,
            .notifications, .event_alerts, .chat_alerts, .notification_history => .alerts,
            .overview, .general => .app,
        };
    }

    pub fn glyph(self: Tab) glyphs.Glyph {
        return switch (self) {
            .overview => .layers,
            .characters => .person,
            .hotkey_groups => .split_square,
            .client_windows => .open_window,
            .thumbnails => .thumbnail,
            .client_list => .list,
            .placement => .tiles,
            .notification_history => .clock,
            .map => .map,
            .intel => .eye,
            .hotkeys => .keyboard,
            .mouse => .pointer,
            .notifications => .envelope,
            .event_alerts => .bell,
            .chat_alerts => .speech,
            .general => .gear,
            .performance => .bolt,
        };
    }

    // The sidebar heads each category once, so its tabs must be adjacent.
    comptime {
        const tabs = std.enums.values(Tab);
        for (tabs[0 .. tabs.len - 1], tabs[1..]) |previous, tab| {
            std.debug.assert(@backingInt(previous.category()) <= @backingInt(tab.category()));
        }
    }
};

/// What a tab shows at once: most have one page, and the rest pick between theirs beside the tab's name, in this order.
pub const Page = enum {
    overview,
    app,
    logs_and_prices,
    about,
    characters,
    hotkey_groups,
    client_windows,
    window_filters,
    performance,
    thumbnails,
    client_list,
    placement,
    map,
    intel,
    hotkeys,
    app_hotkeys,
    mouse,
    notifications,
    event_alerts,
    chat_alerts,
    notification_history,

    pub fn tab(self: Page) Tab {
        return switch (self) {
            .app, .logs_and_prices, .about => .general,
            .overview => .overview,
            .characters => .characters,
            .hotkey_groups => .hotkey_groups,
            .client_windows, .window_filters => .client_windows,
            .performance => .performance,
            .thumbnails => .thumbnails,
            .client_list => .client_list,
            .placement => .placement,
            .map => .map,
            .intel => .intel,
            .hotkeys, .app_hotkeys => .hotkeys,
            .mouse => .mouse,
            .notifications => .notifications,
            .event_alerts => .event_alerts,
            .chat_alerts => .chat_alerts,
            .notification_history => .notification_history,
        };
    }

    /// Its name beside the tab's other pages; a page that's its tab's only one is never listed.
    pub fn label(self: Page) []const u8 {
        return switch (self) {
            .app => "App",
            .logs_and_prices => "Logs & Prices",
            .about => "About",
            .client_windows => "Windows",
            .window_filters => "Window Filters",
            .hotkeys => "Clients",
            .app_hotkeys => "App and Outside EVE",
            .overview, .characters, .hotkey_groups, .performance, .thumbnails, .client_list, .placement, .map, .intel, .mouse, .notifications, .event_alerts, .chat_alerts, .notification_history => self.tab().label(),
        };
    }

    pub fn isOffered(self: Page, mode: Mode) bool {
        return @backingInt(mode) >= @backingInt(self.firstMode());
    }

    /// Keeps its settings in one column, with each hint in a tooltip, rather than in columns with the hints under the labels.
    pub fn isOneColumn(self: Page) bool {
        return switch (self) {
            .overview, .app, .logs_and_prices, .about, .characters, .hotkey_groups, .client_windows, .window_filters, .performance, .thumbnails, .client_list, .placement, .map, .intel, .hotkeys, .app_hotkeys, .mouse => false,
            .notifications, .event_alerts, .chat_alerts, .notification_history => true,
        };
    }

    /// Fills the content area itself instead of scrolling in it.
    pub fn fills(self: Page) bool {
        return switch (self) {
            .characters, .hotkey_groups, .window_filters, .thumbnails, .client_list, .placement, .map, .intel, .event_alerts, .chat_alerts => true,
            .overview, .app, .logs_and_prices, .about, .client_windows, .notification_history, .hotkeys, .app_hotkeys, .mouse, .notifications, .performance => false,
        };
    }

    /// The simplest mode that offers it.
    fn firstMode(self: Page) Mode {
        return switch (self) {
            .overview, .app, .about, .characters, .thumbnails, .client_list, .hotkeys, .hotkey_groups => .simple,
            .logs_and_prices, .client_windows, .performance, .placement, .map, .intel, .app_hotkeys, .mouse, .notifications, .event_alerts, .chat_alerts, .notification_history => .standard,
            .window_filters => .advanced,
        };
    }

    // Pages run in their tabs' order, each tab's together, so the first match of a search is the first in the sidebar.
    comptime {
        const pages = std.enums.values(Page);
        for (pages[0 .. pages.len - 1], pages[1..]) |previous, page| {
            std.debug.assert(@backingInt(previous.tab()) <= @backingInt(page.tab()));
        }
    }
};
