//! The parts of the Intel tab's preview; main thread only.
const widgets = @import("../../widgets.zig");
const preview_bench = @import("../preview_bench.zig");

const INITIAL_PICKER: Picker = .{ .part_key = .str("knots.intel.part"), .selected = .marked_systems };
pub const GROUPS = [_]Picker.Group{
    .{ .heading = "ON THE MAP", .parts = &.{ .marked_systems, .cleared_systems } },
    .{ .heading = "INTEL PANEL", .parts = &.{ .window, .reports, .pilots_and_peek } },
    .{ .heading = "SOURCES", .parts = &.{.channels} },
};

pub const Picker = preview_bench.Picker(Part);

pub const Part = enum {
    marked_systems,
    cleared_systems,
    window,
    reports,
    pilots_and_peek,
    channels,

    /// English.
    pub fn label(self: Part) []const u8 {
        return switch (self) {
            .marked_systems => "Marked Systems",
            .cleared_systems => "Cleared Systems",
            .window => "Window",
            .reports => "Reports",
            .pilots_and_peek => "Pilots and Peek",
            .channels => "Channels",
        };
    }

    /// English.
    pub fn description(self: Part) []const u8 {
        return switch (self) {
            .marked_systems => "Circles the systems named in your intel channels.",
            .cleared_systems => "Recolors a system's circle once it's called clear.",
            .window => "The panel itself: its look, size and when it hides.",
            .reports => "What each report shows.",
            .pilots_and_peek => "What a report can do.",
            .channels => "The chat alerts that name your intel channels.",
        };
    }
};

/// Kept from one opening of the window to the next.
pub const Kept = struct {
    picker: Picker = INITIAL_PICKER,
};

/// Where a link to the part's settings leads.
pub fn placeOf(part: Part) widgets.Place {
    return .{ .page = .intel, .section = INITIAL_PICKER.sectionOf(part) };
}
