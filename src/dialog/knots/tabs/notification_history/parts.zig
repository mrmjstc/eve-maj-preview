//! The parts of the Alert History tab's preview; main thread only.
const preview_bench = @import("../preview_bench.zig");

pub const GROUPS = [_]Picker.Group{
    .{ .heading = "PANEL", .parts = &.{ .window, .rows } },
    .{ .heading = "SHOWS", .parts = &.{ .category_filters, .timestamps, .merge_repeats } },
};

pub const Picker = preview_bench.Picker(Part);

pub const Part = enum {
    window,
    rows,
    category_filters,
    timestamps,
    merge_repeats,

    /// English.
    pub fn label(self: Part) []const u8 {
        return switch (self) {
            .window => "Window",
            .rows => "Rows",
            .category_filters => "Category Filters",
            .timestamps => "Timestamps",
            .merge_repeats => "Merge Repeats",
        };
    }

    /// English.
    pub fn description(self: Part) []const u8 {
        return switch (self) {
            .window => "The panel itself: its look, size and when it hides.",
            .rows => "How many, and how they look.",
            .category_filters => "The categories the panel lists.",
            .timestamps => "When each alert came in.",
            .merge_repeats => "Keeps a busy fight from filling the panel.",
        };
    }
};

/// Kept from one opening of the window to the next.
pub const Kept = struct {
    picker: Picker = .{ .part_key = .str("knots.notification_history.part"), .selected = .window },
};
