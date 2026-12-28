//! What a profile's sections keep for a monitor setup that isn't in use: the places and sizes picked to suit its screens.
const monitor_setups = @import("monitor_setups.zig");
const display_mod = @import("display.zig");
const panels = @import("panels.zig");
const thumbnail_mod = @import("thumbnail.zig");
const ranges_mod = @import("ranges.zig");
const wire = @import("wire.zig");

const Display = display_mod.Display;
const ListView = panels.ListView;
const Thumbnail = thumbnail_mod.Thumbnail;

const DisplayPlaces = struct {
    start_x: i32 = (Display{}).start_x,
    start_y: i32 = (Display{}).start_y,
    monitor_index: ?u32 = (Display{}).monitor_index,

    pub const ranges = .{
        .start_x = Display.ranges.start_x,
        .start_y = Display.ranges.start_y,
        .monitor_index = Display.ranges.monitor_index,
    };

    pub fn validate(self: *DisplayPlaces) void {
        ranges_mod.clamp(DisplayPlaces, self);
    }

    pub const Wire = wire.Wire(DisplayPlaces);
};

const ThumbnailSize = struct {
    width: i32 = (Thumbnail{}).width,
    height: i32 = (Thumbnail{}).height,

    pub const ranges = .{
        .width = Thumbnail.width_range,
        .height = Thumbnail.height_range,
    };

    pub fn validate(self: *ThumbnailSize) void {
        ranges_mod.clamp(ThumbnailSize, self);
    }
};

const ListViewPlaces = struct {
    x: i32 = (ListView{}).x,
    y: i32 = (ListView{}).y,
    columns: u32 = (ListView{}).columns,
    column_width: i32 = (ListView{}).column_width,

    pub const ranges = .{
        .x = ListView.ranges.x,
        .y = ListView.ranges.y,
        .columns = ListView.ranges.columns,
        .column_width = ListView.ranges.column_width,
    };

    pub fn validate(self: *ListViewPlaces) void {
        ranges_mod.clamp(ListViewPlaces, self);
    }

    pub const Wire = wire.Wire(ListViewPlaces);
};

/// Each field but `setup` names a section of Config, and each field within it one of that section's; characters and spaces keep their own.
pub const SetupPlaces = struct {
    setup: monitor_setups.SetupId = .{},
    display: DisplayPlaces = .{},
    thumbnail: ThumbnailSize = .{},
    list_view: ListViewPlaces = .{},
    history_panel: PanelPlaces(panels.HistoryPanel) = .{},
    map_panel: PanelPlaces(panels.MapPanel) = .{},
    intel_panel: PanelPlaces(panels.IntelPanel) = .{},

    pub fn validate(self: *SetupPlaces) void {
        ranges_mod.clamp(SetupPlaces, self);
    }

    pub const Wire = wire.Wire(SetupPlaces);
};

fn PanelPlaces(comptime Panel: type) type {
    return struct {
        x: i32 = (Panel{}).x,
        y: i32 = (Panel{}).y,
        width: i32 = (Panel{}).width,
        height: i32 = (Panel{}).height,

        const Self = @This();

        pub const ranges = .{
            .x = Panel.ranges.x,
            .y = Panel.ranges.y,
            .width = Panel.ranges.width,
            .height = Panel.ranges.height,
        };

        pub fn validate(self: *Self) void {
            ranges_mod.clamp(Self, self);
        }
    };
}
