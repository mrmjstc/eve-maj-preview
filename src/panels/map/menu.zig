//! The Map Panel's own menus: right-click on a region, and Layers; their rows, and what pressing each asks for; no I/O.
const std = @import("std");
const geometry = @import("../../util/geometry.zig");
const popup_look = @import("../popup_look.zig");
const system_menu = @import("../system_menu.zig");
const look = @import("look.zig");
const text = @import("text.zig");
const universe = @import("../../map/universe.zig");
const system_links = @import("../../map/system_links.zig");

const PopupRow = popup_look.PopupRow;
const RegionIndex = universe.RegionIndex;

/// Opened by right-clicking a region in New Eden, a region's name, or empty map.
pub const RegionMenu = struct {
    region: RegionIndex,
    anchor: geometry.Point,

    /// The heading, then one row per site.
    const row_count = 1 + system_links.SITES.len;

    /// Null for the heading, or a row past the list.
    pub fn siteAt(_: *const RegionMenu, row_index: usize) ?system_links.Site {
        if (row_index == 0 or row_index >= row_count) return null;
        return system_links.SITES[row_index - 1];
    }

    /// `buffer` holds what's returned.
    pub fn fill(self: *const RegionMenu, buffer: *[system_menu.MAX_ROWS]PopupRow) []const PopupRow {
        buffer[0] = .{
            .text = .print("{s}", .{universe.regionName(self.region)}),
            .role = .title,
            .has_rule_below = true,
        };
        for (buffer[1..row_count], system_links.SITES) |*row, site| row.* = .{
            .text = .print("Open in {s}", .{system_links.siteName(site)}),
            .glyph = system_menu.siteGlyph(site),
        };
        return buffer[0..row_count];
    }

    /// The hovered row, past the heading.
    pub fn litRow(_: *const RegionMenu, hovered_index: ?usize) ?usize {
        const index = hovered_index orelse return null;
        return if (index > 0) index else null;
    }

    pub fn hash(self: *const RegionMenu, hasher: *std.hash.Wyhash) void {
        hasher.update(std.mem.asBytes(&self.region));
        hasher.update(std.mem.asBytes(&self.anchor.x));
        hasher.update(std.mem.asBytes(&self.anchor.y));
    }
};

/// Opened from the Layers button; pressing a row turns its layer on or off and leaves the menu open.
pub const LayersMenu = struct {
    anchor: geometry.Point,

    /// Null past the list.
    pub fn layerAt(_: *const LayersMenu, row_index: usize) ?look.Layer {
        if (row_index >= look.LAYER_ORDER.len) return null;
        return look.LAYER_ORDER[row_index];
    }

    /// `shown` is by LAYER_ORDER; `buffer` holds what's returned.
    pub fn fill(_: *const LayersMenu, shown: [look.LAYER_ORDER.len]bool, buffer: *[system_menu.MAX_ROWS]PopupRow) []const PopupRow {
        for (buffer[0..look.LAYER_ORDER.len], look.LAYER_ORDER, shown) |*row, layer, is_shown| {
            row.* = .{ .text = .print("{s}", .{text.layerLabel(layer)}), .is_checked = is_shown };
        }
        return buffer[0..look.LAYER_ORDER.len];
    }

    pub fn hash(self: *const LayersMenu, hasher: *std.hash.Wyhash) void {
        hasher.update(std.mem.asBytes(&self.anchor.x));
        hasher.update(std.mem.asBytes(&self.anchor.y));
    }
};

const testing = std.testing;

test "the region menu's rows past its heading open each site" {
    const menu: RegionMenu = .{ .region = .fromInt(0), .anchor = .{ .x = 0, .y = 0 } };
    try testing.expectEqual(null, menu.siteAt(0));
    try testing.expectEqual(system_links.SITES[0], menu.siteAt(1));
    try testing.expectEqual(null, menu.siteAt(RegionMenu.row_count));
    var buffer: [system_menu.MAX_ROWS]PopupRow = undefined;
    const rows = menu.fill(&buffer);
    try testing.expectEqual(.title, rows[0].role);
    try testing.expectEqualStrings("Open in Dotlan", rows[1].text.slice());
    try testing.expectEqual(null, menu.litRow(0));
}
