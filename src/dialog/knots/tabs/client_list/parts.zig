//! The parts of the Client List tab's preview, and which of them each mode offers; main thread only.
const config = @import("../../../../config.zig");
const list_look = @import("../../../../panels/list_look.zig");
const preview_bench = @import("../preview_bench.zig");

const GROUPS = [_]Picker.Group{
    .{ .heading = "PANEL", .parts = &.{ .window, .layout, .active_client } },
    .{ .heading = "ROWS", .parts = &.{ .character_names, .system_names, .alerts } },
    .{ .heading = "RATES", .parts = &.{ .incoming_dps, .outgoing_dps, .mining_rate, .bounty_rate, .totals } },
};
const SIMPLE_GROUPS = [_]Picker.Group{
    .{ .heading = "PANEL", .parts = &.{ .layout, .active_client } },
    .{ .heading = "ROWS", .parts = &.{.character_names} },
};

pub const Picker = preview_bench.Picker(Part);

pub const Part = enum {
    window,
    layout,
    active_client,
    character_names,
    system_names,
    alerts,
    incoming_dps,
    outgoing_dps,
    mining_rate,
    bounty_rate,
    totals,

    pub fn ofStat(stat: list_look.Stat) Part {
        return switch (stat) {
            .incoming_dps => .incoming_dps,
            .outgoing_dps => .outgoing_dps,
            .mining_rate => .mining_rate,
            .bounty_rate => .bounty_rate,
        };
    }

    /// Null for what isn't a rate.
    pub fn rate(self: Part) ?list_look.Stat {
        return switch (self) {
            .window, .layout, .active_client, .character_names, .system_names, .alerts, .totals => null,
            .incoming_dps => .incoming_dps,
            .outgoing_dps => .outgoing_dps,
            .mining_rate => .mining_rate,
            .bounty_rate => .bounty_rate,
        };
    }

    /// English.
    pub fn label(self: Part) []const u8 {
        return switch (self) {
            .window => "Window",
            .layout => "Layout",
            .active_client => "Active Client",
            .character_names => "Character Names",
            .system_names => "System Names",
            .alerts => "Alerts",
            .incoming_dps => "Incoming DPS",
            .outgoing_dps => "Outgoing DPS",
            .mining_rate => "Mining Rate",
            .bounty_rate => "Bounty Rate",
            .totals => "Totals",
        };
    }

    /// English.
    pub fn description(self: Part) []const u8 {
        return switch (self) {
            .window => "The panel itself: its look, and when it hides.",
            .layout => "The order of the rows, and how they're set out.",
            .active_client => "Marks the client you're in.",
            .character_names => "The character's name, or its display name.",
            .system_names => "Where each character is. Needs Log Monitoring.",
            .alerts => "The newest alert, in place of the system.",
            .incoming_dps => "Damage taken. Needs Log Monitoring.",
            .outgoing_dps => "Damage dealt. Needs Log Monitoring.",
            .mining_rate => "What's being mined. Needs Log Monitoring.",
            .bounty_rate => "Bounties earned. Needs Log Monitoring.",
            .totals => "A last line that adds up the rates the rows show.",
        };
    }
};

/// Kept from one opening of the window to the next.
pub const Kept = struct {
    picker: Picker = .{ .part_key = .str("knots.client_list.part"), .selected = .window },
};

pub fn offered(global: *const config.Global) []const Picker.Group {
    return if (global.simple_mode) &SIMPLE_GROUPS else &GROUPS;
}
