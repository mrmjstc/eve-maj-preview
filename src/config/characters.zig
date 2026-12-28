//! Per-character overrides and the helpers that rank characters by the configured list.
const std = @import("std");
const types = @import("types.zig");
const wire = @import("wire.zig");
const key_list = @import("key_list.zig");
const ranges_mod = @import("ranges.zig");
const thumbnail_mod = @import("thumbnail.zig");
const monitor_setups = @import("monitor_setups.zig");
const geometry = @import("../util/geometry.zig");

const KeyList = key_list.KeyList;

/// Saved as {x, y}.
pub const Position = geometry.Point;
/// Saved as {width, height}.
pub const WindowSize = geometry.Size;

const POSITION_RANGE = .{ .x = ranges_mod.SCREEN_POSITION, .y = ranges_mod.SCREEN_POSITION };

pub const CharacterBorderColors = struct {
    active_border_color: ?u32 = null,
    inactive_border_color: ?u32 = null,
    hover_border_color: ?u32 = null,

    pub const Wire = wire.Wire(CharacterBorderColors);
};

pub const CharacterThumbnailSize = struct {
    width: ?i32 = null,
    height: ?i32 = null,

    pub const ranges = .{
        .width = thumbnail_mod.Thumbnail.width_range,
        .height = thumbnail_mod.Thumbnail.height_range,
    };

    pub fn validate(self: *CharacterThumbnailSize) void {
        ranges_mod.clamp(CharacterThumbnailSize, self);
    }
};

/// What a character has on a monitor setup that isn't in use, under names of one word since a list's items save as they are.
pub const CharacterPlaces = struct {
    setup: monitor_setups.SetupId = .{},
    /// Character.position and thumbnail_size.
    thumbnail: struct { position: ?Position = null, size: ?CharacterThumbnailSize = null } = .{},
    /// Character.window_position and window_size.
    window: struct { position: ?Position = null, size: ?WindowSize = null } = .{},

    pub fn validate(self: *CharacterPlaces) void {
        if (self.thumbnail.size) |*size| size.validate();
    }
};

pub const Character = struct {
    name: []const u8 = "",
    position: ?Position = null,
    window_position: ?Position = null,
    /// Saved with window_position, for moves that restore the size and the config dialog's map; null on positions saved before sizes were.
    window_size: ?WindowSize = null,
    border_colors: ?CharacterBorderColors = null,
    name_color: ?u32 = null,
    thumbnail_size: ?CharacterThumbnailSize = null,
    display_name: ?[]const u8 = null,
    hotkey: KeyList = .empty,
    exclude_from_minimize: bool = false,
    exclude_from_close_all: bool = false,
    exclude_from_auto_move: bool = false,
    exclude_from_chat_alerts: bool = false,
    exclude_from_cpu_priority: bool = false,
    hide_thumbnail: bool = false,
    hide_from_client_list: bool = false,
    notifications_muted: bool = false,
    opacity: ?u8 = null,
    preview: types.PreviewOverride = .default,
    blank_thumbnail_color: ?u32 = null,
    /// Its places on the other monitor setups; the fields above hold those of the one in use, see Config.places_setup.
    setup_places: std.ArrayList(CharacterPlaces) = .empty,
    /// The dialog's handle across renames and reorders; 0 until assigned (see config/patch.zig).
    id: u32 = 0,

    pub const runtime_fields = [_][]const u8{"id"};

    pub const ranges = .{
        .position = POSITION_RANGE,
        .window_position = POSITION_RANGE,
        .window_size = .{ .width = ranges_mod.SCREEN_EXTENT, .height = ranges_mod.SCREEN_EXTENT },
        .opacity = ranges_mod.OPACITY,
    };

    /// Never receives a chat alert, so another client must.
    pub fn mutesChatAlerts(self: *const Character) bool {
        return self.notifications_muted or self.exclude_from_chat_alerts;
    }

    /// thumbnail.Thumbnail.validate() skips these overrides, and a negative size would panic as a usize.
    pub fn validate(self: *Character) void {
        ranges_mod.clamp(Character, self);
        for (self.setup_places.items) |*places| places.validate();
    }

    pub const Wire = wire.Wire(Character);
};

/// Name -> first index in the configured Characters list, for ranking thumbnails; caller owns the map.
pub fn buildCharacterOrderMap(characters: []const Character, allocator: std.mem.Allocator) !std.StringHashMapUnmanaged(usize) {
    var map: std.StringHashMapUnmanaged(usize) = .empty;
    errdefer map.deinit(allocator);
    for (characters, 0..) |character, i| {
        const entry = try map.getOrPut(allocator, character.name);
        if (!entry.found_existing) entry.value_ptr.* = i;
    }
    return map;
}

/// Names missing from order_map sort last; ties fall back to array position.
pub fn orderMapLessThan(order_map: *const std.StringHashMapUnmanaged(usize), first_name: []const u8, second_name: []const u8, first_index: usize, second_index: usize) bool {
    const first_order = order_map.get(first_name);
    const second_order = order_map.get(second_name);
    if (first_order) |first_rank| {
        if (second_order) |second_rank| {
            if (first_rank != second_rank) return first_rank < second_rank;
        } else return true;
    } else if (second_order != null) return false;
    return first_index < second_index;
}

const testing = std.testing;

test "buildCharacterOrderMap keeps each name's first index" {
    const characters = [_]Character{ .{ .name = "B" }, .{ .name = "A" }, .{ .name = "B" } };
    var order_map = try buildCharacterOrderMap(&characters, testing.allocator);
    defer order_map.deinit(testing.allocator);
    try testing.expectEqual(0, order_map.get("B"));
    try testing.expectEqual(1, order_map.get("A"));
}

test "orderMapLessThan ranks listed names by the list, then unlisted ones last by array position" {
    const characters = [_]Character{ .{ .name = "B" }, .{ .name = "A" } };
    var order_map = try buildCharacterOrderMap(&characters, testing.allocator);
    defer order_map.deinit(testing.allocator);
    try testing.expect(orderMapLessThan(&order_map, "B", "A", 5, 0));
    try testing.expect(orderMapLessThan(&order_map, "A", "Z", 9, 0));
    try testing.expect(!orderMapLessThan(&order_map, "Z", "A", 0, 9));
    try testing.expect(orderMapLessThan(&order_map, "Y", "Z", 0, 1));
    try testing.expect(!orderMapLessThan(&order_map, "Z", "Y", 1, 0));
}
