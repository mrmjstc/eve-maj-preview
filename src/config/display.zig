//! Where thumbnails start and are placed, which view shows, and on which monitor.
const types = @import("types.zig");
const wire = @import("wire.zig");
const ranges_mod = @import("ranges.zig");

pub const Display = struct {
    start_x: i32 = 10,
    start_y: i32 = 10,

    /// Gap between unplaced thumbnails, lined up from start_x/start_y instead of stacking.
    new_thumbnail_spacing: i32 = 10,

    view_mode: types.ViewMode = .thumbnails,

    /// Manual ignores thumbnail_spaces, so every thumbnail is placed by hand.
    placement_mode: types.PlacementMode = .manual,

    /// Null leaves start_x and start_y in desktop coordinates, rather than relative to a monitor.
    monitor_index: ?u32 = null,
    use_monitor_work_area: bool = true,

    honor_saved_positions: bool = true,

    const spacing_range = .{ 0, 200 };

    pub const ranges = .{
        .start_x = ranges_mod.SCREEN_POSITION,
        .start_y = ranges_mod.SCREEN_POSITION,
        .new_thumbnail_spacing = spacing_range,
        .monitor_index = .{ 0, 9 },
    };

    pub fn validate(self: *Display) void {
        ranges_mod.clamp(Display, self);
    }

    pub const Wire = wire.Wire(Display);
};
