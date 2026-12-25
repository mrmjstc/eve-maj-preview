//! Draws the Map Panel's popup: a menu on a system or region, the Layers checklist, or the search's results.
const overlay_bitmap = @import("../../platform/overlay_bitmap.zig");
const geometry = @import("../../util/geometry.zig");
const config_mod = @import("../../config.zig");
const popup_look = @import("../popup_look.zig");
const popup_menu = @import("../popup_menu.zig");
const system_menu = @import("../system_menu.zig");
const look = @import("look.zig");
const search = @import("search.zig");
const state_mod = @import("state.zig");

const MapState = state_mod.MapState;
const OverlayBitmap = overlay_bitmap.OverlayBitmap;
const PopupRow = popup_look.PopupRow;

/// The menu, while it's open, and what its rows show.
pub const OpenMenu = struct {
    /// Borrowed for one render.
    menu: *const system_menu.Menu,
    context: system_menu.Context,
};

/// What the popup reads, for one render.
pub const Popups = struct {
    /// Borrowed for one render.
    state: *const MapState,
    /// Borrowed for one render.
    config: *const config_mod.Config,
    areas: look.Areas,
    /// Null while the menu's closed.
    menu: ?OpenMenu,

    pub fn drawPopup(self: *const Popups, bitmap: *const OverlayBitmap, fonts: popup_menu.Fonts, popup: *popup_menu.PopupMenu) void {
        if (!self.state.isPopupOpen()) return;
        var buffers: system_menu.RowBuffers = .{};
        const options = if (self.menu) |open| open.menu.drawOptions(open.context, self.hoveredHit(), self.config.accent_color, &buffers) else self.listOptions(&buffers.main);
        popup.draw(bitmap, fonts, self.areas.body, self.anchor(), options);
    }

    /// The region menu, Layers or the search's results; `buffer` holds the rows.
    fn listOptions(self: *const Popups, buffer: *[system_menu.MAX_ROWS]PopupRow) popup_menu.DrawOptions {
        const is_searching = self.state.search != null;
        return .{
            .rows = self.fillRows(buffer),
            .check_color = self.config.accent_color,
            .min_column_width = if (is_searching) look.SEARCH_WIDTH else 0,
            .lit_row = self.litRow(),
            .flat_lit_color = if (is_searching) popup_look.MENU_LIT else null,
            .row_height = if (is_searching) popup_look.rowHeightForBox(self.areas.search_box.height()) else null,
        };
    }

    /// `buffer` holds what's returned.
    fn fillRows(self: *const Popups, buffer: *[system_menu.MAX_ROWS]PopupRow) []const PopupRow {
        if (self.state.region_menu) |*region_menu| return region_menu.fill(buffer);
        if (self.state.layers_menu) |*layers_menu| {
            var shown: [look.LAYER_ORDER.len]bool = undefined;
            for (&shown, look.LAYER_ORDER) |*is_shown, layer| is_shown.* = look.isLayerShown(&self.config.map_panel, layer);
            return layers_menu.fill(shown, buffer);
        }
        const open = if (self.state.search) |*shown| shown else return buffer[0..0];
        return open.fill(&self.config.map_panel.colors, buffer[0..search.MAX_ROWS]);
    }

    fn litRow(self: *const Popups) ?usize {
        if (self.state.search) |*open| return open.litRow();
        const hovered = self.state.hoveredRow(.popup_row);
        return if (self.state.region_menu) |*region_menu| region_menu.litRow(hovered) else hovered;
    }

    fn hoveredHit(self: *const Popups) ?popup_menu.Hit {
        if (self.state.hoveredRow(.popup_row)) |row_index| return .{ .main = row_index };
        if (self.state.hoveredRow(.submenu_row)) |row_index| return .{ .submenu = row_index };
        const row_index = self.state.hoveredRow(.nested_row) orelse return null;
        return .{ .nested = row_index };
    }

    fn anchor(self: *const Popups) geometry.Point {
        if (self.state.menu) |menu| return menu.anchor;
        if (self.state.region_menu) |region_menu| return region_menu.anchor;
        if (self.state.layers_menu) |layers_menu| return layers_menu.anchor;
        const search_box = self.areas.search_box;
        // Offset by the gaps the grid leaves, so the results open flush with the box's right edge just below it.
        return .{
            .x = search_box.right + 2 * popup_look.TOOLTIP_PADDING,
            .y = search_box.bottom + look.SEARCH_RESULTS_GAP - popup_look.TOOLTIP_PADDING,
        };
    }
};
