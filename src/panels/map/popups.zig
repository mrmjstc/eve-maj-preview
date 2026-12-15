//! Draws the Map Panel's popup: a menu on a system or region, the Layers checklist, or the search's results.
const overlay_bitmap = @import("../../platform/overlay_bitmap.zig");
const geometry = @import("../../util/geometry.zig");
const config_mod = @import("../../config.zig");
const popup_look = @import("../popup_look.zig");
const popup_menu = @import("../popup_menu.zig");
const look = @import("look.zig");
const menu_mod = @import("menu.zig");
const search = @import("search.zig");
const state_mod = @import("state.zig");

const MapState = state_mod.MapState;
const OverlayBitmap = overlay_bitmap.OverlayBitmap;
const PopupRow = popup_look.PopupRow;

/// The menu, while it's open, and what its rows show.
pub const OpenMenu = struct {
    /// Borrowed for one render.
    menu: *const menu_mod.Menu,
    context: menu_mod.Context,
};

/// What the popup reads, for one render.
pub const Popups = struct {
    /// Borrowed for one render.
    state: *const MapState,
    /// Borrowed for one render.
    config: *const config_mod.Config,
    areas: look.Areas,
    has_eve_stars: bool,
    /// Null while the menu's closed.
    menu: ?OpenMenu,

    /// A menu's rows, or the search's results; `buffer` holds what's returned.
    fn fillMainRows(self: *const Popups, buffer: *[menu_mod.MAX_ROWS]PopupRow) []const PopupRow {
        if (self.menu) |open| return open.menu.fill(open.context, .main, buffer);
        if (self.state.region_menu) |*region_menu| return region_menu.fill(buffer);
        if (self.state.layers_menu) |*layers_menu| {
            var shown: [look.LAYER_ORDER.len]bool = undefined;
            for (&shown, look.LAYER_ORDER) |*is_shown, layer| is_shown.* = look.isLayerShown(&self.config.map_panel, layer);
            return layers_menu.fill(shown, buffer);
        }
        const open = if (self.state.search) |*shown| shown else return buffer[0..0];
        return open.fill(buffer[0..search.MAX_ROWS]);
    }

    fn litPopupRow(self: *const Popups) ?usize {
        if (self.state.search) |*open| return open.litRow();
        if (self.state.region_menu) |*region_menu| return region_menu.litRow(self.state.hoveredRow(.popup_row));
        if (self.state.layers_menu != null) return self.state.hoveredRow(.popup_row);
        const open = self.menu orelse return null;
        return open.menu.litRow(self.has_eve_stars, self.state.hoveredRow(.popup_row));
    }

    pub fn drawPopup(self: *const Popups, bitmap: *const OverlayBitmap, fonts: popup_menu.Fonts, popup: *popup_menu.PopupMenu) void {
        if (!self.state.isPopupOpen()) return;
        const search_box = self.areas.search_box;
        const is_searching = self.state.search != null;
        var main_rows: [menu_mod.MAX_ROWS]PopupRow = undefined;
        var options: popup_menu.DrawOptions = .{
            .rows = self.fillMainRows(&main_rows),
            .check_color = self.config.accent_color,
            .min_column_width = if (is_searching) look.SEARCH_WIDTH else 0,
            .lit_row = self.litPopupRow(),
            .flat_lit_color = if (is_searching) popup_look.MENU_LIT else null,
            .row_height = if (is_searching) popup_look.rowHeightForBox(search_box.height()) else null,
        };
        var submenu_rows: [menu_mod.MAX_ROWS]PopupRow = undefined;
        var nested_rows: [menu_mod.MAX_ROWS]PopupRow = undefined;
        if (self.menu) |open| {
            const menu = open.menu;
            const context = open.context;
            if (menu.branch) |branch| options.submenu = .{
                .rows = menu.fill(context, .{ .branch = branch }, &submenu_rows),
                .parent_index = menu_mod.branchRowIndex(context.has_eve_stars, branch),
                .lit_row = menu.litSubmenuRow(context.targets, branch, self.state.hoveredRow(.submenu_row)),
            };
            if (menu.nested) |nested| {
                // The characters can lose their last one while they're open.
                if (menu.nestedParentRow(context.targets)) |parent_index| options.nested = .{
                    .rows = menu.fill(context, .{ .nested = nested }, &nested_rows),
                    .parent_index = parent_index,
                    .lit_row = self.state.hoveredRow(.nested_row),
                };
            }
        }
        const area = self.areas.body;
        // Offset by the gaps the grid leaves, so the results open flush with the box's right edge just below it.
        const anchor: geometry.Point = if (self.state.menu) |menu| menu.anchor else if (self.state.region_menu) |region_menu| region_menu.anchor else if (self.state.layers_menu) |layers_menu| layers_menu.anchor else .{
            .x = search_box.right + 2 * popup_look.TOOLTIP_PADDING,
            .y = search_box.bottom + look.SEARCH_RESULTS_GAP - popup_look.TOOLTIP_PADDING,
        };
        popup.draw(bitmap, fonts, area, anchor, options);
    }
};
