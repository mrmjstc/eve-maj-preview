//! What the Placement tab's list offers for each way thumbnails are placed, and what's picked in it; main thread only.
const config = @import("../../../../config.zig");
const preview_bench = @import("../preview_bench.zig");

pub const Picker = preview_bench.Picker(Part);

/// Marks New Thumbnails and the places they would take.
pub const NEW_SPOT_COLOR: u32 = 0xFF7FB3D9;

const THUMBNAIL_GROUP: Picker.Group = .{ .heading = "Thumbnails", .parts = &.{ .dragging, .snapping, .new_thumbnails } };
/// The tab lists the spaces themselves under this heading, each of them picking the one part.
pub const SPACE_GROUP: Picker.Group = .{ .heading = "Spaces", .hint = "Higher ones win.", .parts = &.{.space} };
pub const PANEL_GROUP: Picker.Group = .{ .heading = "Panels", .parts = &.{.panel_snapping} };

pub const Part = enum {
    dragging,
    snapping,
    new_thumbnails,
    /// The thumbnail space that Kept.space_id names.
    space,
    panel_snapping,

    /// English.
    pub fn label(self: Part) []const u8 {
        return switch (self) {
            .dragging => "Dragging",
            .snapping => "Snapping",
            .new_thumbnails => "New Thumbnails",
            .space => "Thumbnail Space",
            .panel_snapping => "Panel Snapping",
        };
    }

    /// English; empty for a space, as space_settings describes the built-in ones.
    pub fn description(self: Part) []const u8 {
        return switch (self) {
            .dragging => "Put thumbnails where you want them.",
            .snapping => "How thumbnails line up as you drag them.",
            .new_thumbnails => "Where characters with no saved position go.",
            .space => "",
            .panel_snapping => "How panels line up as you drag them.",
        };
    }
};

/// Who places the thumbnails.
pub const Layout = enum {
    hand,
    spaces,
    /// Nobody, as they aren't shown.
    panels_only,

    pub fn groups(self: Layout) []const Picker.Group {
        return switch (self) {
            .hand => &.{ THUMBNAIL_GROUP, PANEL_GROUP },
            .spaces => &.{ SPACE_GROUP, PANEL_GROUP },
            .panels_only => &.{PANEL_GROUP},
        };
    }

    /// Every part but the spaces, which draw their own settings.
    pub fn handGroups(self: Layout) []const Picker.Group {
        return switch (self) {
            .hand, .spaces => &.{ THUMBNAIL_GROUP, PANEL_GROUP },
            .panels_only => &.{PANEL_GROUP},
        };
    }

    /// The way whose settings are shown, the other one's while a search has turned to them.
    pub fn shownFor(self: Layout, part: Part) Layout {
        return switch (part) {
            .dragging, .snapping, .new_thumbnails => .hand,
            .space => .spaces,
            .panel_snapping => self,
        };
    }

    /// The other way's settings too, after this one's, so a search finds them.
    pub fn searchedGroups(self: Layout) []const Picker.Group {
        return switch (self) {
            .hand => &.{ THUMBNAIL_GROUP, PANEL_GROUP, SPACE_GROUP },
            .spaces => &.{ SPACE_GROUP, PANEL_GROUP, THUMBNAIL_GROUP },
            .panels_only => &.{PANEL_GROUP},
        };
    }
};

/// Kept from one opening of the window to the next.
pub const Kept = struct {
    picker: Picker = .{ .part_key = .str("knots.placement.part"), .selected = .space },
    /// The id of the space whose settings are shown; it follows the space through reorders.
    space_id: u32 = 0,

    /// The picked space's index, after picking the first of the user's own if that one is gone; null with no spaces at all.
    pub fn ensurePickedSpace(self: *Kept, items: []const config.ThumbnailSpace) ?usize {
        if (items.len == 0) return null;
        for (items, 0..) |space, index| {
            if (space.id == self.space_id) return index;
        }
        const first = builtInCount(items);
        const index = if (first < items.len) first else 0;
        self.space_id = items[index].id;
        return index;
    }

    /// False while another part's settings are shown.
    pub fn isSpacePicked(self: *const Kept, space: *const config.ThumbnailSpace) bool {
        return self.picker.selected == .space and self.space_id == space.id;
    }
};

/// Login Screen and Unassigned come first in the profile, as config load puts them (see config/spaces.zig).
pub fn builtInCount(items: []const config.ThumbnailSpace) usize {
    for (items, 0..) |*space, index| {
        if (space.specialName() == null) return index;
    }
    return items.len;
}
