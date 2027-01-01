//! The configuration window's sidebar tabs, the categories heading them and the Simple | Standard | Advanced modes picking what they show.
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
    about,
    characters,
    hotkey_groups,
    client_windows,
    performance,
    appearance,
    placement,
    map_panel,
    map_colors,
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
            .appearance => "Appearance",
            .placement => "Placement",
            .notification_history => "Alert History",
            .map_panel => "Map Options",
            .intel => "Intel",
            .map_colors => "Map Colors",
            .hotkeys => "Hotkeys",
            .mouse => "Mouse",
            .notifications => "Alert Options",
            .event_alerts => "Game Events",
            .chat_alerts => "Chat Events",
            .general => "General",
            .performance => "Performance",
            .about => "About",
        };
    }

    /// Under the tab's name at the top of its page; empty for one that isOneColumn, whose sections describe themselves.
    pub fn description(self: Tab) []const u8 {
        return switch (self) {
            .overview => "What's on, and what needs your attention.",
            .general, .about, .characters, .hotkey_groups, .client_windows, .performance, .appearance, .placement, .map_panel, .map_colors, .intel, .hotkeys, .mouse, .notifications, .event_alerts, .chat_alerts, .notification_history => "",
        };
    }

    pub fn category(self: Tab) Category {
        return switch (self) {
            .characters, .hotkey_groups, .client_windows, .performance => .clients,
            .appearance, .placement => .on_screen,
            .map_panel, .map_colors, .intel => .map,
            .hotkeys, .mouse => .input,
            .notifications, .event_alerts, .chat_alerts, .notification_history => .alerts,
            .overview, .general, .about => .app,
        };
    }

    pub fn glyph(self: Tab) glyphs.Glyph {
        return switch (self) {
            .overview => .layers,
            .characters => .person,
            .hotkey_groups => .split_square,
            .client_windows => .open_window,
            .appearance => .thumbnail,
            .placement => .tiles,
            .notification_history => .clock,
            .map_panel => .map,
            .intel => .eye,
            .map_colors => .droplet,
            .hotkeys => .keyboard,
            .mouse => .pointer,
            .notifications => .envelope,
            .event_alerts => .bell,
            .chat_alerts => .speech,
            .general => .gear,
            .performance => .bolt,
            .about => .info,
        };
    }

    /// Offered in Simple Mode too.
    pub fn isSimple(self: Tab) bool {
        return switch (self) {
            .overview, .general, .about, .characters, .appearance, .hotkeys, .hotkey_groups => true,
            .client_windows, .performance, .placement, .map_panel, .intel, .map_colors, .mouse, .notifications, .event_alerts, .chat_alerts, .notification_history => false,
        };
    }

    /// Keeps its settings in one column, with each hint in a tooltip, rather than in columns with the hints under the labels.
    pub fn isOneColumn(self: Tab) bool {
        return switch (self) {
            .overview => false,
            .general, .about, .characters, .hotkey_groups, .client_windows, .performance, .appearance, .placement, .map_panel, .map_colors, .intel, .hotkeys, .mouse, .notifications, .event_alerts, .chat_alerts, .notification_history => true,
        };
    }

    /// Fills the content area itself instead of scrolling in it.
    pub fn fills(self: Tab) bool {
        return switch (self) {
            .characters, .hotkey_groups, .event_alerts, .chat_alerts => true,
            .overview, .placement, .client_windows, .appearance, .notification_history, .map_panel, .intel, .map_colors, .hotkeys, .mouse, .notifications, .general, .performance, .about => false,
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
