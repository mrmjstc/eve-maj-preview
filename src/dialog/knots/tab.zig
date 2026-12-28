//! The configuration window's sidebar tabs, the categories heading them and the Simple | Standard modes picking them.
const std = @import("std");
const glyphs = @import("glyphs.zig");

/// Simple first, as the mode controls read them.
pub const MODE_LABELS = [_][]const u8{ "Simple", "Standard" };

/// A heading in the sidebar over the tabs that belong to it.
pub const Category = enum {
    app,
    clients,
    display,
    map,
    input,
    alerts,

    pub fn label(self: Category) []const u8 {
        return switch (self) {
            .app => "APP",
            .clients => "CLIENTS",
            .display => "DISPLAY",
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
    client_windows,
    performance,
    appearance,
    placement,
    mining,
    map_panel,
    intel,
    map_colors,
    hotkeys,
    hotkey_groups,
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
            .mining => "Mining",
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

    pub fn category(self: Tab) Category {
        return switch (self) {
            .characters, .client_windows, .performance => .clients,
            .appearance, .placement, .mining => .display,
            .map_panel, .intel, .map_colors => .map,
            .hotkeys, .hotkey_groups, .mouse => .input,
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
            .mining => .pickaxe,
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

    pub fn isAdvanced(self: Tab) bool {
        return switch (self) {
            .mining => true,
            .overview, .characters, .hotkey_groups, .client_windows, .appearance, .placement, .notification_history, .map_panel, .intel, .map_colors, .hotkeys, .mouse, .notifications, .event_alerts, .chat_alerts, .general, .performance, .about => false,
        };
    }

    /// Offered in Simple Mode too.
    pub fn isSimple(self: Tab) bool {
        return switch (self) {
            .overview, .general, .about, .characters, .appearance, .hotkeys, .hotkey_groups => true,
            .client_windows, .performance, .placement, .mining, .map_panel, .intel, .map_colors, .mouse, .notifications, .event_alerts, .chat_alerts, .notification_history => false,
        };
    }

    /// Fills the content area itself instead of scrolling in it.
    pub fn fills(self: Tab) bool {
        return switch (self) {
            .characters, .hotkey_groups, .event_alerts, .chat_alerts => true,
            .overview, .placement, .client_windows, .appearance, .mining, .notification_history, .map_panel, .intel, .map_colors, .hotkeys, .mouse, .notifications, .general, .performance, .about => false,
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
