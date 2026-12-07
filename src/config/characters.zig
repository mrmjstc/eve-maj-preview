//! Per-character overrides and the helpers that rank characters by the configured list.
const std = @import("std");
const types = @import("types.zig");
const wire = @import("wire.zig");
const key_list = @import("key_list.zig");
const ranges_mod = @import("ranges.zig");
const thumbnail = @import("thumbnail.zig");

const KeyList = key_list.KeyList;
const ThumbnailConfig = thumbnail.ThumbnailConfig;

pub const Position = struct {
    x: i32,
    y: i32,
};

pub const WindowSize = struct {
    width: i32,
    height: i32,
};

pub const CharacterBorderColorsConfig = struct {
    active_border_color: ?u32 = null,
    inactive_border_color: ?u32 = null,

    pub const Wire = wire.Wire(CharacterBorderColorsConfig);
};

pub const CharacterThumbnailSizeConfig = struct {
    width: ?i32 = null,
    height: ?i32 = null,

    pub const ranges = .{
        .width = ThumbnailConfig.WIDTH,
        .height = ThumbnailConfig.HEIGHT,
    };

    pub fn validate(self: *CharacterThumbnailSizeConfig) void {
        ranges_mod.clamp(CharacterThumbnailSizeConfig, self);
    }
};

pub const CharacterConfig = struct {
    name: []const u8 = "",
    position: ?Position = null,
    window_position: ?Position = null,
    /// Saved with window_position, for the config dialog's preview; null on positions saved before sizes were.
    window_size: ?WindowSize = null,
    border_colors: ?CharacterBorderColorsConfig = null,
    name_color: ?u32 = null,
    thumbnail_size: ?CharacterThumbnailSizeConfig = null,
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
    /// The dialog's handle across renames and reorders; 0 until assigned (see config/patch.zig).
    id: u32 = 0,

    pub const runtime_fields = .{"id"};

    pub const ranges = .{
        .opacity = ranges_mod.OPACITY,
    };

    /// Never receives a chat alert, so another client must.
    pub fn mutesChatAlerts(self: *const CharacterConfig) bool {
        return self.notifications_muted or self.exclude_from_chat_alerts;
    }

    /// ThumbnailConfig.validate() skips these overrides, and a negative size would panic as a usize.
    pub fn validate(self: *CharacterConfig) void {
        ranges_mod.clamp(CharacterConfig, self);
    }

    pub const Wire = wire.Wire(CharacterConfig);
};

/// Name -> first index in the configured Characters list, for ranking thumbnails; caller owns the map.
pub fn buildCharacterOrderMap(characters: []const CharacterConfig, allocator: std.mem.Allocator) !std.StringHashMapUnmanaged(usize) {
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
    const characters = [_]CharacterConfig{ .{ .name = "B" }, .{ .name = "A" }, .{ .name = "B" } };
    var order_map = try buildCharacterOrderMap(&characters, testing.allocator);
    defer order_map.deinit(testing.allocator);
    try testing.expectEqual(0, order_map.get("B"));
    try testing.expectEqual(1, order_map.get("A"));
}

test "orderMapLessThan ranks listed names by the list, then unlisted ones last by array position" {
    const characters = [_]CharacterConfig{ .{ .name = "B" }, .{ .name = "A" } };
    var order_map = try buildCharacterOrderMap(&characters, testing.allocator);
    defer order_map.deinit(testing.allocator);
    try testing.expect(orderMapLessThan(&order_map, "B", "A", 5, 0));
    try testing.expect(orderMapLessThan(&order_map, "A", "Z", 9, 0));
    try testing.expect(!orderMapLessThan(&order_map, "Z", "A", 0, 9));
    try testing.expect(orderMapLessThan(&order_map, "Y", "Z", 0, 1));
    try testing.expect(!orderMapLessThan(&order_map, "Z", "Y", 1, 0));
}
