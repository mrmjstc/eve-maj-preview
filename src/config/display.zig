//! Where thumbnails start and are placed, which view shows, and on which monitor.
const types = @import("types.zig");
const wire = @import("wire.zig");
const ranges_mod = @import("ranges.zig");

pub const DisplayConfig = struct {
    start_x: i32 = 10,
    start_y: i32 = 10,

    /// Gap between unplaced thumbnails, lined up from start_x/start_y instead of stacking.
    new_thumbnail_spacing: i32 = 10,

    view_mode: types.ViewMode = .Thumbnails,

    /// Manual ignores thumbnail_spaces, so every thumbnail is placed by hand.
    placement_mode: types.PlacementMode = .Manual,

    monitor_index: ?u32 = null,
    use_monitor_work_area: bool = true,

    honor_saved_positions: bool = true,

    const SPACING = .{ 0, 200 };

    pub const ranges = .{
        .start_x = ranges_mod.SCREEN_X,
        .start_y = ranges_mod.SCREEN_Y,
        .new_thumbnail_spacing = SPACING,
        .monitor_index = .{ 0, 9 },
    };

    pub fn validate(self: *DisplayConfig) void {
        ranges_mod.clamp(DisplayConfig, self);
    }

    pub const Wire = wire.Wire(DisplayConfig);
};
