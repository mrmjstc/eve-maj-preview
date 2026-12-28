//! Which panels let the mouse through to what's beneath them, and the pause that lets the user reach them again; no I/O.
const std = @import("std");
const config_mod = @import("../config.zig");
const panel_look = @import("panel_look.zig");

const Config = config_mod.Config;
const Kind = panel_look.Kind;
const Kinds = std.EnumSet(Kind);

pub const ClickThrough = struct {
    /// Toggled by the user and never saved, so a restart ends it.
    is_paused: bool = false,
    /// Those whose setting was on when last followed.
    configured: Kinds = .empty,

    /// Ends the pause once another panel's setting is on, as turning it on would otherwise seem to do nothing.
    pub fn follow(self: *ClickThrough, config: *const Config) void {
        const configured = configuredKinds(config);
        if (!configured.subsetOf(self.configured)) self.is_paused = false;
        self.configured = configured;
    }

    /// As last followed.
    pub fn isActive(self: *const ClickThrough, kind: Kind) bool {
        return !self.is_paused and self.configured.contains(kind);
    }
};

/// Whether a panel with a window of its own has the setting on, so there's something to pause.
pub fn isUsed(config: *const Config) bool {
    if (!config.allowsPanels()) return false;
    const configured = configuredKinds(config);
    return (panel_look.isWanted(&config.history_panel) and configured.contains(.history)) or
        (panel_look.isWanted(&config.map_panel) and configured.contains(.map)) or
        (panel_look.isWanted(&config.intel_panel) and !config.intel_panel.attached and configured.contains(.intel));
}

fn configuredKinds(config: *const Config) Kinds {
    return .init(.{
        .history = config.history_panel.click_through,
        .intel = config.intel_panel.click_through,
        .map = config.map_panel.click_through,
    });
}

const testing = std.testing;

fn sampleConfig() Config {
    var config: Config = .{ .allocator = testing.allocator, .profile_name = "" };
    config.map_panel.show = true;
    config.map_panel.click_through = true;
    return config;
}

test "a pause reaches every panel and resuming keeps each one's setting" {
    const config = sampleConfig();
    var click_through: ClickThrough = .{};
    click_through.follow(&config);
    try testing.expect(click_through.isActive(.map));
    try testing.expect(!click_through.isActive(.history));
    click_through.is_paused = true;
    click_through.follow(&config);
    try testing.expect(!click_through.isActive(.map));
    click_through.is_paused = false;
    try testing.expect(click_through.isActive(.map));
}

test "turning the setting on for another panel ends a pause, and turning one off doesn't" {
    var config = sampleConfig();
    config.history_panel.click_through = true;
    var click_through: ClickThrough = .{};
    click_through.follow(&config);
    click_through.is_paused = true;
    config.history_panel.click_through = false;
    click_through.follow(&config);
    try testing.expect(click_through.is_paused);
    config.intel_panel.click_through = true;
    click_through.follow(&config);
    try testing.expect(click_through.isActive(.intel));
}

test "an Intel Panel inside the map, or a panel that's off or hidden, leaves nothing to pause" {
    var config = sampleConfig();
    try testing.expect(isUsed(&config));
    config.map_panel.hidden = true;
    try testing.expect(!isUsed(&config));
    config.map_panel.hidden = false;
    config.map_panel.show = false;
    config.intel_panel.show = true;
    config.intel_panel.click_through = true;
    try testing.expect(!isUsed(&config));
    config.intel_panel.attached = false;
    try testing.expect(isUsed(&config));
    config.is_simple_mode = true;
    try testing.expect(!isUsed(&config));
}
