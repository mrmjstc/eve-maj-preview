//! What the Map Panel does with the mouse and keyboard: hover, pan and zoom, clicks, the right-click menu and the search.
const std = @import("std");
const shell = @import("../../platform/shell.zig");
const clipboard = @import("../../platform/clipboard.zig");
const clock = @import("../../platform/clock.zig");
const input_state = @import("../../platform/input_state.zig");
const vk = @import("../../platform/virtual_keys.zig");
const window_event = @import("../../platform/window_event.zig");
const window_id = @import("../../platform/window_id.zig");
const geometry = @import("../../util/geometry.zig");
const config_mod = @import("../../config.zig");
const destinations_mod = @import("destinations.zig");
const look = @import("look.zig");
const metric_segments = @import("metric_segments.zig");
const menu_mod = @import("menu.zig");
const search = @import("search.zig");
const state = @import("state.zig");
const pinned_list = @import("pinned_list.zig");
const window_mod = @import("window.zig");
const panel_host = @import("../panel_host.zig");
const popup_look = @import("../popup_look.zig");
const universe = @import("../../map/universe.zig");
const evestars = @import("../../map/evestars.zig");
const layout = @import("../../map/layout.zig");
const system_links = @import("../../map/system_links.zig");
const zkill = @import("../../map/zkill.zig");
const log = @import("../../log.zig");

const Destinations = destinations_mod.Destinations;
const Hover = state.Hover;
const MapPan = state.MapPan;
const MapPanelWindow = window_mod.MapPanelWindow;
const NodeIndex = layout.NodeIndex;
const SystemIndex = universe.SystemIndex;
const WindowEvent = window_event.WindowEvent;
const slog = log.Scoped("map_panel");

/// Each wheel notch or zoom button press.
const ZOOM_STEP: f32 = 1.25;
/// Takes a verb and a system's name, when pinning or peering fails.
const TOGGLE_FAILED_FORMAT = "Couldn't {s} {s}";
/// How long the wheel must rest at the fit before scrolling out further opens New Eden, so one flick stops at the fit.
const WHEEL_PAUSE_MS: u64 = 400;
/// How far the cursor must move before a press on empty map counts as a drag.
const PAN_START_DISTANCE: i32 = 3;

/// Whether the search gives the keyboard back to what had it, or something else already took it.
pub const SearchEnding = enum { hand_back, keyboard_gone };

/// What input reaches beyond the window.
pub const Context = struct {
    /// Borrowed for one message.
    destinations: *Destinations,
    host: panel_host.Host,
};

/// What a message leaves for the panel, which owns the redraw.
pub const Response = enum {
    none,
    redraw,
    /// For input that can come faster than the screen refreshes.
    redraw_paced,
};

/// Null for an event left to the OS.
pub fn handleEvent(window: *MapPanelWindow, context: Context, event: WindowEvent) ?Response {
    switch (event) {
        .pointer_move => |point| return if (onMouseMove(window, context, point.x, point.y)) .redraw_paced else .none,
        .pointer_leave => onMouseLeave(window),
        .left_press => |point| handleClick(window, context, point.x, point.y),
        .left_release => {
            endPan(window);
            endSelecting(window);
        },
        .capture_lost => {
            // A pan ended by the OS rather than the button keeps the view it reached.
            window.state.pan = null;
            if (window.state.search) |*open| open.is_selecting = false;
            return .none;
        },
        .wheel => |wheel| return if (onWheel(window, wheel)) .redraw_paced else .none,
        .right_press => |point| handleRightClick(window, context, point.x, point.y),
        .text_input => |character| onSearchCharacter(window, character),
        .key_press => |key| onSearchKey(window, context, key),
        .focus_lost => {
            if (window.state.search == null) return .none;
            closeSearch(window, context, .keyboard_gone);
        },
        .right_release, .timer, .set_cursor, .move_ended, .caption_double_click, .resized, .paint, .close_requested => return null,
    }
    return .redraw;
}

pub fn closeSearch(window: *MapPanelWindow, context: Context, ending: SearchEnding) void {
    if (window.state.search == null) return;
    endSelecting(window);
    window.state.search = null;
    window.state.popup.clear();
    context.host.run(.resume_hotkeys);
    switch (ending) {
        .keyboard_gone => {},
        .hand_back => if (window.search_return) |returned| {
            returned.takeForeground() catch |err| slog.debug("Failed to hand the keyboard back after the map's search: {}", .{err});
        },
    }
}

/// Shows the regions Ctrl-clicked in New Eden once Ctrl is let go; with none, New Eden stays.
pub fn finishChoosingRegions(window: *MapPanelWindow) void {
    if (!window.state.is_choosing_regions or input_state.isCtrlDown()) return;
    window.state.is_choosing_regions = false;
    const chosen = window.state.chosen_regions orelse return;
    if (!window.state.is_picking_region or chosen.count == 0) return;
    window.chooseRegions(chosen);
}

/// Closes the menus, and ends the search as `ending` says.
pub fn closePopup(window: *MapPanelWindow, context: Context, ending: SearchEnding) void {
    window.state.menu = null;
    window.state.region_menu = null;
    window.state.layers_menu = null;
    window.state.popup.clear();
    closeSearch(window, context, ending);
}

/// Whether the hover changed, and so the panel needs a redraw.
fn onMouseMove(window: *MapPanelWindow, context: Context, x: i32, y: i32) bool {
    if (!window.is_tracking_mouse) window.is_tracking_mouse = window.panel.trackPointerLeave();
    if (window.state.pan) |*pan| return continuePan(window, pan, x, y);
    if (window.state.search) |*open| {
        if (open.is_selecting) {
            open.placeCursor(window.state.search_stops.indexAt(x), .extend);
            return true;
        }
    }
    const hover = window.state.hitTest(window.currentAreas(), x, y);
    if (hover.eql(window.state.hover)) return false;
    window.state.hover = hover;
    if (window.state.hoveredRow(.popup_row)) |row| {
        if (window.state.search) |*open| open.picked_index = row;
    }
    if (window.state.menu) |*menu| {
        const menu_context = window.menuContext(context.destinations, menu.system);
        if (window.state.hoveredRow(.popup_row)) |row| menu.followRow(menu_context, row);
        if (window.state.hoveredRow(.submenu_row)) |row| menu.followSubmenuRow(menu_context, row);
        followMenu(window);
    }
    return true;
}

fn onMouseLeave(window: *MapPanelWindow) void {
    window.is_tracking_mouse = false;
    window.state.hover = .none;
}

/// Whether the map moved.
fn continuePan(window: *MapPanelWindow, pan: *MapPan, x: i32, y: i32) bool {
    const delta_x = x - pan.start_x;
    const delta_y = y - pan.start_y;
    if (!pan.has_moved and @abs(delta_x) + @abs(delta_y) < PAN_START_DISTANCE) return false;
    pan.has_moved = true;
    const area = window.currentAreas().map;
    window.state.layout.view = pan.start_view.panned(area, @floatFromInt(delta_x), @floatFromInt(delta_y));
    return true;
}

fn beginPan(window: *MapPanelWindow, x: i32, y: i32) void {
    window.state.pan = .{ .start_x = x, .start_y = y, .start_view = window.state.layout.view };
    window.panel.capturePointer();
}

/// A press that never moved is a click on empty map, which drops the selection.
fn endPan(window: *MapPanelWindow) void {
    const pan = window.state.pan orelse return;
    window.state.pan = null;
    window.panel.releasePointer();
    if (!pan.has_moved) window.state.focus_system = null;
}

/// Whether the map zoomed, New Eden opened or closed, or a card's list scrolled.
fn onWheel(window: *MapPanelWindow, wheel: window_event.Wheel) bool {
    if (window.state.isPopupOpen()) return false;
    const point = window.panel.clientPoint(wheel.screen);
    const card_notches: i32 = @divTrunc(@as(i32, wheel.delta), window_event.WHEEL_NOTCH);
    if (window.state.wormhole_card) |*card| {
        if (card.box.containsPoint(point)) return scrollCard(card, &window.state.wormhole_scroll, card_notches, window.state.wormhole_entry_count);
    }
    if (window.state.pinned_card) |*card| {
        if (card.box.containsPoint(point)) return scrollCard(card, &window.state.pinned_scroll, card_notches, window.state.pinned_entry_count);
    }
    const area = window.currentAreas().map;
    if (point.x < area.left or point.x >= area.right or point.y >= area.bottom) return false;
    const notches = @as(f32, @floatFromInt(wheel.delta)) / window_event.WHEEL_NOTCH;
    const now_ms = clock.Ticks.now().ms;
    const rested_ms = now_ms -| window.state.last_wheel_ms;
    window.state.last_wheel_ms = now_ms;
    if (window.state.is_picking_region) {
        if (notches <= 0) return false;
        leaveNewEden(window, window.state.overview.regionAt(point.x, point.y));
        return true;
    }
    if (notches < 0 and window.state.layout.view.isFitted()) {
        if (!window.config.map_panel.wheel_opens_new_eden or rested_ms < WHEEL_PAUSE_MS) return false;
        openNewEden(window);
        return true;
    }
    window.state.layout.view = window.state.layout.view.zoomedAt(area, point.x, point.y, std.math.pow(f32, ZOOM_STEP, notches));
    return true;
}

/// Whether `scroll` moved.
fn scrollCard(card: *const look.ListCard, scroll: *usize, notches: i32, entry_count: usize) bool {
    const scrolled = card.scrolled(scroll.*, notches, entry_count);
    if (scrolled == scroll.*) return false;
    scroll.* = scrolled;
    return true;
}

/// Collapses the cards, which would cover the regions.
fn openNewEden(window: *MapPanelWindow) void {
    window.state.is_picking_region = true;
    window.state.is_choosing_regions = false;
    window.state.chosen_regions = null;
    window.state.is_intel_collapsed = true;
    window.state.is_wormholes_collapsed = true;
    window.state.is_timers_collapsed = true;
    window.state.is_pinned_collapsed = true;
    // A hovered system's place means nothing over New Eden.
    window.state.hover = .none;
}

/// Opens `region` when it isn't shown, else goes back to the regions shown.
fn leaveNewEden(window: *MapPanelWindow, region: ?universe.RegionIndex) void {
    if (region) |picked| {
        if (!window.state.regions.contains(picked)) return window.chooseRegion(picked);
    }
    window.state.is_picking_region = false;
    window.state.hover = .none;
}

fn handleClick(window: *MapPanelWindow, context: Context, x: i32, y: i32) void {
    const hit = window.state.hitTest(window.currentAreas(), x, y);
    switch (hit) {
        .none => {
            if (window.state.isPopupOpen()) {
                closePopup(window, context, .hand_back);
                return;
            }
            // New Eden stays until a region is picked, or its title closes it.
            if (window.state.is_picking_region) return;
            beginPan(window, x, y);
        },
        .map_control => |control| pressMapControl(window, control),
        .popup_row => |row| pressPopupRow(window, context, row),
        .submenu_row => |row| pressSubmenuRow(window, context, row),
        .nested_row => |row| pressNestedRow(window, context, row),
        .search_box => pressSearchBox(window, context, x),
        .title => if (window.state.is_picking_region) {
            window.state.is_picking_region = false;
        } else {
            openNewEden(window);
        },
        .metric => |segment| window.store.update(.{
            .map_panel = .{ .metric = metric_segments.metricAfterClick(window.config.map_panel.metric, segment) },
        }),
        .span => |span| window.store.update(.{ .map_panel = .{ .traffic_span = span } }),
        .toggle => |toggle| pressToggle(window, toggle),
        .bar => {},
        .intel_header => window.state.is_intel_collapsed = !window.state.is_intel_collapsed,
        .region => |region| {
            if (input_state.isCtrlDown()) {
                window.toggleChosenRegion(context.destinations, region);
                return;
            }
            window.chooseRegion(region);
        },
        .intel_row => |row| openIntelRow(window, row),
        .wormhole_header => window.state.is_wormholes_collapsed = !window.state.is_wormholes_collapsed,
        .wormhole_row => |row| openWormholeRow(window, row),
        .timer_header => window.state.is_timers_collapsed = !window.state.is_timers_collapsed,
        .timer_row => |row| openTimerRow(window, row),
        .pinned_header => window.state.is_pinned_collapsed = !window.state.is_pinned_collapsed,
        .pinned_row => |row| openPinnedRow(window, row),
        .route_header => context.destinations.clearRoute(),
        .route_row => |row| sendRouteRow(window, context.destinations, row),
        .wormhole_tab => |hub| {
            window.state.wormhole_hub = hub;
            window.state.wormhole_scroll = 0;
            window.state.is_wormholes_collapsed = false;
        },
        .kill_row => |row| openKillRow(window, context, row),
        .card_tab => |tab| {
            window.state.card_tab = tab;
            window.state.is_intel_collapsed = false;
        },
        .node => |node| {
            const system = window.state.layout.nodes[node.toInt()].system;
            if (input_state.isShiftDown() and window.state.layout.isBorder(node) and window.state.layout.isJustPast(system)) {
                return togglePeered(window, context.destinations, system);
            }
            window.state.focus_system = if (window.state.focus_system == system) null else system;
            for (window.state.marks.slice()) |mark| {
                if (mark.system != system) continue;
                context.host.run(.{ .activate = mark.source_window });
                return;
            }
        },
        .exit => |exit_index| {
            const exit = window.state.layout.exits[exit_index.toInt()];
            if (input_state.isShiftDown()) return togglePeered(window, context.destinations, exit.destination);
            if (input_state.isCtrlDown()) {
                if (window.toggleRegion(context.destinations, exit.region)) window.state.focus_system = exit.destination;
                return;
            }
            window.chooseRegion(exit.region);
            window.state.focus_system = exit.destination;
        },
        .portal => |portal_index| {
            const portal = window.state.layout.portals[portal_index.toInt()];
            switch (portal.target) {
                .hub => window.state.focus_system = window.state.layout.nodes[portal.from_index.toInt()].system,
                // Like an exit: the gate's far end, in its region.
                .system => |destination| {
                    const region = universe.systemInfo(destination).region;
                    if (input_state.isCtrlDown()) {
                        if (window.toggleRegion(context.destinations, region)) window.state.focus_system = destination;
                        return;
                    }
                    window.chooseRegion(region);
                    window.state.focus_system = destination;
                },
            }
        },
    }
}

/// Zooming out past the fit opens New Eden, and zooming in leaves it.
fn pressMapControl(window: *MapPanelWindow, control: look.MapControl) void {
    const area = window.currentAreas().map;
    const center = area.center();
    const is_zoomable = !window.state.is_picking_region;
    switch (control) {
        .zoom_in => {
            if (!is_zoomable) return leaveNewEden(window, null);
            window.state.layout.view = window.state.layout.view.zoomedAt(area, center.x, center.y, ZOOM_STEP);
        },
        .zoom_out => {
            if (!is_zoomable) return;
            if (window.state.layout.view.isFitted()) return openNewEden(window);
            window.state.layout.view = window.state.layout.view.zoomedAt(area, center.x, center.y, 1 / ZOOM_STEP);
        },
        .fit => if (is_zoomable) {
            window.state.layout.view = .{};
        },
        .always_on_top => window.store.update(.{ .map_panel = .{ .always_on_top = !window.config.map_panel.always_on_top } }),
    }
}

fn pressToggle(window: *MapPanelWindow, toggle: look.Toggle) void {
    const map_settings = &window.config.map_panel;
    switch (toggle) {
        // Above the button, as the bar sits along the bottom; a press while it's open lands outside it and closes it.
        .layers => {
            const box = window.state.chrome.toggles[@backingInt(look.Toggle.layers)];
            window.state.layers_menu = .{ .anchor = .{ .x = box.left - 2 * popup_look.TOOLTIP_PADDING, .y = box.top - popup_look.TOOLTIP_PADDING } };
            window.state.hover = .none;
        },
        .follow => {
            window.store.update(.{ .map_panel = .{ .follow_active = !map_settings.follow_active } });
            window.state.followed_region = null;
        },
    }
}

fn openIntelRow(window: *MapPanelWindow, row_index: usize) void {
    const intel_history = window.intel_history orelse return;
    const entry = intel_history.entryFromNewest(window.state.intel_rows[row_index].first_index) orelse return;
    if (entry.system) |system| window.pingSystem(system);
}

fn openWormholeRow(window: *MapPanelWindow, row_index: usize) void {
    const entry = window.state.wormholeEntryAt(row_index) orelse return;
    window.pingSystem(entry.system);
}

fn openPinnedRow(window: *MapPanelWindow, row_index: usize) void {
    window.pingSystem(window.state.pinnedEntryAt(row_index) orelse return);
}

fn openTimerRow(window: *MapPanelWindow, row_index: usize) void {
    const entry = window.state.timerEntryAt(row_index) orelse return;
    window.pingSystem(entry.system);
}

/// Pings the kill's system, or with Ctrl opens the kill on zKillboard.
fn openKillRow(window: *MapPanelWindow, context: Context, row_index: usize) void {
    const kill = window.state.kill_rows[row_index];
    if (!input_state.isCtrlDown()) {
        window.pingSystem(kill.system);
        return;
    }
    const url: evestars.Text = .print(zkill.KILL_URL_FORMAT, .{kill.id});
    openUrl(context.destinations, .zkillboard, url);
}

fn handleRightClick(window: *MapPanelWindow, context: Context, x: i32, y: i32) void {
    const hit = window.state.hitTest(window.currentAreas(), x, y);
    if (window.state.isPopupOpen()) {
        closePopup(window, context, .hand_back);
        return;
    }
    // A listed system may be off the map, so its menu opens at the cursor.
    if (listedSystemAt(window, hit)) |system| {
        openSystemMenu(window, context, system, .{ .x = x, .y = y });
        return;
    }
    const node_index = nodeWithMenuAt(window, hit, x, y) orelse {
        if (regionWithMenuAt(window, hit, x, y)) |region| openRegionMenu(window, region, x, y);
        return;
    };
    const node = window.state.layout.nodes[node_index.toInt()];
    openSystemMenu(window, context, node.system, .{ .x = node.x, .y = node.y });
}

/// The system a card row under `hit` lists; null off the rows.
fn listedSystemAt(window: *const MapPanelWindow, hit: Hover) ?SystemIndex {
    if (hit == .wormhole_row) return (window.state.wormholeEntryAt(hit.wormhole_row) orelse return null).system;
    if (hit == .timer_row) return (window.state.timerEntryAt(hit.timer_row) orelse return null).system;
    if (hit == .pinned_row) return window.state.pinnedEntryAt(hit.pinned_row);
    return null;
}

/// Selects `system` and opens its right-click menu beside `anchor`.
fn openSystemMenu(window: *MapPanelWindow, context: Context, system: SystemIndex, anchor: geometry.Point) void {
    window.state.focus_system = system;
    window.state.menu = .{ .system = system, .anchor = anchor };
    window.state.hover = .none;
    if (!window.hasEveStars()) return;
    const now_ms = clock.Ticks.now().ms;
    context.destinations.refreshTargets(window.panel.panelAllocator(), window.evestarsToken(), 0, now_ms);
    context.destinations.refreshAvoid(window.panel.panelAllocator(), window.evestarsToken(), destinations_mod.AVOID_MENU_STALE_MS, now_ms);
}

/// A system's name counts as well as its marker, though only the marker takes a hover.
fn nodeWithMenuAt(window: *const MapPanelWindow, hit: Hover, x: i32, y: i32) ?NodeIndex {
    if (hit == .node) return hit.node;
    if (hit != .none or window.state.is_picking_region) return null;
    return window.state.layout.labelAt(x, y);
}

/// A region in New Eden, or on the map a region's name or empty space, which counts as the region of the nearest system.
fn regionWithMenuAt(window: *const MapPanelWindow, hit: Hover, x: i32, y: i32) ?universe.RegionIndex {
    if (hit == .region) return hit.region;
    if (hit != .none or window.state.is_picking_region) return null;
    return window.state.layout.regionNear(x, y);
}

fn openRegionMenu(window: *MapPanelWindow, region: universe.RegionIndex, x: i32, y: i32) void {
    window.state.region_menu = .{ .region = region, .anchor = .{ .x = x, .y = y } };
    window.state.hover = .none;
}

/// Drops the popup's boxes for the submenus the menu has closed.
fn followMenu(window: *MapPanelWindow) void {
    const menu = window.state.menu orelse return;
    if (menu.branch == null) window.state.popup.submenu = null;
    if (menu.nested == null) window.state.popup.nested = null;
}

fn pressPopupRow(window: *MapPanelWindow, context: Context, row_index: usize) void {
    if (window.state.region_menu) |region_menu| return pressRegionRow(window, context, region_menu, row_index);
    if (window.state.layers_menu) |*layers_menu| return toggleLayer(window, layers_menu.layerAt(row_index) orelse return);
    const menu = if (window.state.menu) |*open| open else return pickHit(window, context, row_index);
    const action = menu.pressRow(window.menuContext(context.destinations, menu.system), row_index);
    followMenu(window);
    runMenuAction(window, context, action);
}

fn toggleLayer(window: *MapPanelWindow, layer: look.Layer) void {
    const is_shown = !look.isLayerShown(&window.config.map_panel, layer);
    switch (layer) {
        .storms => window.store.update(.{ .map_panel = .{ .show_storms = is_shown } }),
        .incursions => window.store.update(.{ .map_panel = .{ .show_incursions = is_shown } }),
        .sov_timers => window.store.update(.{ .map_panel = .{ .show_sov_timers = is_shown } }),
        .wormholes => window.store.update(.{ .map_panel = .{ .show_wormholes = is_shown } }),
        .ansiblex => window.store.update(.{ .map_panel = .{ .show_ansiblex = is_shown } }),
        .kills => window.store.update(.{ .map_panel = .{ .show_kills = is_shown } }),
        .intel => window.store.update(.{ .map_panel = .{ .show_intel = is_shown } }),
        .names => window.store.update(.{ .map_panel = .{ .show_character_names = is_shown } }),
    }
}

fn pressRegionRow(window: *MapPanelWindow, context: Context, region_menu: menu_mod.RegionMenu, row_index: usize) void {
    const site = region_menu.siteAt(row_index) orelse return;
    closePopup(window, context, .hand_back);
    openUrl(context.destinations, site, system_links.regionUrl(site, region_menu.region));
}

fn pressSubmenuRow(window: *MapPanelWindow, context: Context, row_index: usize) void {
    const menu = if (window.state.menu) |*open| open else return;
    const action = menu.pressSubmenuRow(window.menuContext(context.destinations, menu.system), row_index);
    followMenu(window);
    runMenuAction(window, context, action);
}

fn pressNestedRow(window: *MapPanelWindow, context: Context, row_index: usize) void {
    const menu = window.state.menu orelse return;
    runMenuAction(window, context, menu.pressNestedRow(&context.destinations.targets, row_index));
}

fn runMenuAction(window: *MapPanelWindow, context: Context, action: menu_mod.Action) void {
    const menu = window.state.menu orelse return;
    if (action.closesMenu()) closePopup(window, context, .hand_back);
    const destinations = context.destinations;
    const map_settings = &window.config.map_panel;
    const now_ms = clock.Ticks.now().ms;
    switch (action) {
        .none => {},
        .show_route => planRoute(window, destinations, menu.system, now_ms),
        .toggle_pin => togglePin(window, destinations, menu.system, now_ms),
        .avoid_system => destinations.toggleAvoid(window.panel.panelAllocator(), window.evestarsToken(), menu.system, now_ms),
        .copy_name => copySystemName(destinations, menu.system),
        .open_site => |site| openUrl(destinations, site, system_links.siteUrl(site, menu.system)),
        .show_range => |ship| window.state.reach = if (ship) |shown| .measure(menu.system, shown) else null,
        .cycle_preference => window.store.update(.{ .map_panel = .{ .route_preference = menu_mod.nextPreference(map_settings.route_preference) } }),
        .toggle_ansiblex => window.store.update(.{ .map_panel = .{ .route_ansiblex = !map_settings.route_ansiblex } }),
        .toggle_zone => |zone| toggleZone(window, zone),
        .toggle_waypoints => window.store.update(.{ .map_panel = .{ .route_every_waypoint = !map_settings.route_every_waypoint } }),
        .send_to_all => {
            const options = routeOptions(window.config);
            destinations.sendToAll(routeRequest(window, &options, now_ms), menu.system);
        },
        .send => |index| {
            const options = routeOptions(window.config);
            destinations.send(routeRequest(window, &options, now_ms), &destinations.targets.slice()[index], menu.system);
        },
        .spread_to_all => {
            const options = routeOptions(window.config);
            destinations.spreadToAll(routeRequest(window, &options, now_ms), menu.system);
        },
        .spread => |index| {
            const options = routeOptions(window.config);
            destinations.spreadGroup(routeRequest(window, &options, now_ms), &destinations.targets.slice()[index], menu.system);
        },
    }
}

/// `zone` counts from 0, nearest the capital.
fn toggleZone(window: *MapPanelWindow, zone: usize) void {
    const map_settings = &window.config.map_panel;
    switch (zone) {
        0 => window.store.update(.{ .map_panel = .{ .route_avoid_zone1 = !map_settings.route_avoid_zone1 } }),
        1 => window.store.update(.{ .map_panel = .{ .route_avoid_zone2 = !map_settings.route_avoid_zone2 } }),
        2 => window.store.update(.{ .map_panel = .{ .route_avoid_zone3 = !map_settings.route_avoid_zone3 } }),
        3 => window.store.update(.{ .map_panel = .{ .route_avoid_zone4 = !map_settings.route_avoid_zone4 } }),
        4 => window.store.update(.{ .map_panel = .{ .route_avoid_zone5 = !map_settings.route_avoid_zone5 } }),
        else => {},
    }
}

/// From the active client's system, which is where a route sent to it would start.
fn planRoute(window: *const MapPanelWindow, destinations: *Destinations, system: SystemIndex, now_ms: u64) void {
    const active = window.state.marks.active() orelse {
        destinations.showFailureText(.print("Switch to a client to plan from where it is", .{}), now_ms);
        return;
    };
    const options = routeOptions(window.config);
    destinations.planRoute(routeRequest(window, &options, now_ms), active.system, system);
}

/// Sets the route for the active client's character, who it was planned from.
fn sendRouteRow(window: *const MapPanelWindow, destinations: *Destinations, row_index: usize) void {
    const now_ms = clock.Ticks.now().ms;
    const active = window.state.marks.active() orelse {
        destinations.showFailureText(.print("Switch to a client to send it the route", .{}), now_ms);
        return;
    };
    const options = routeOptions(window.config);
    destinations.sendRoute(routeRequest(window, &options, now_ms), row_index, active.character_name);
}

/// Opens the Pinned card on a pin, so the system shows there.
fn togglePin(window: *MapPanelWindow, destinations: *Destinations, system: SystemIndex, now_ms: u64) void {
    const name = universe.systemName(system);
    const pinned = window.config.map_panel.pinned_system_ids.items;
    const is_pinning = !pinned_list.isPinned(pinned, system);
    const verb = if (is_pinning) "pin" else "unpin";
    if (is_pinning and pinned.len >= pinned_list.MAX_ENTRIES) {
        destinations.showFailureText(.print("The Pinned card holds {d} systems at most", .{pinned_list.MAX_ENTRIES}), now_ms);
        return;
    }
    const is_pinned = window.store.toggleMapSystem(.pinned_system_ids, universe.systemInfo(system).id) catch |err| {
        slog.err("Failed to {s} '{s}': {}", .{ verb, name, err });
        destinations.showFailureText(.print(TOGGLE_FAILED_FORMAT, .{ verb, name }), now_ms);
        return;
    };
    if (is_pinned) window.state.is_pinned_collapsed = false;
}

/// Shows the systems up to MAX_BORDER_JUMPS past the regions through `system`, or stops.
fn togglePeered(window: *MapPanelWindow, destinations: *Destinations, system: SystemIndex) void {
    const name = universe.systemName(system);
    const id = universe.systemInfo(system).id;
    const verb = if (std.mem.findScalar(u32, window.config.map_panel.peered_system_ids.items, id) == null) "peer past" else "stop peering past";
    togglePeeredId(window, id) catch |err| {
        slog.err("Failed to {s} '{s}': {}", .{ verb, name, err });
        destinations.showFailureText(.print(TOGGLE_FAILED_FORMAT, .{ verb, name }), clock.Ticks.now().ms);
        return;
    };
    // The map grows or shrinks to fit, and a hovered exit can be gone once it's rebuilt.
    window.state.layout.view = .{};
    window.state.hover = .none;
}

/// A full list drops its earliest to make room.
fn togglePeeredId(window: *MapPanelWindow, id: u32) !void {
    const peered = window.config.map_panel.peered_system_ids.items;
    if (std.mem.findScalar(u32, peered, id) == null and peered.len >= config_mod.MapPanel.MAX_PEERED_SYSTEMS) {
        _ = try window.store.toggleMapSystem(.peered_system_ids, peered[0]);
    }
    _ = try window.store.toggleMapSystem(.peered_system_ids, id);
}

fn copySystemName(destinations: *Destinations, system: SystemIndex) void {
    const name = universe.systemName(system);
    const now_ms = clock.Ticks.now().ms;
    if (clipboard.setText(name)) {
        destinations.showInfo(.print("Copied {s}", .{name}), now_ms);
        return;
    }
    slog.warn("Failed to copy '{s}' to the clipboard", .{name});
    destinations.showFailureText(.print("Couldn't copy {s}", .{name}), now_ms);
}

fn openUrl(destinations: *Destinations, site: system_links.Site, url: evestars.Text) void {
    shell.openUrl(url.slice()) catch |err| {
        slog.warn("Failed to open '{s}': {}", .{ url.slice(), err });
        destinations.showFailureText(.print("Couldn't open {s}", .{system_links.siteName(site)}), clock.Ticks.now().ms);
        return;
    };
}

/// `options` must outlive the request.
fn routeRequest(window: *const MapPanelWindow, options: *const evestars.RouteOptions, now_ms: u64) destinations_mod.RouteRequest {
    return .{ .allocator = window.panel.panelAllocator(), .token = window.evestarsToken(), .options = options, .now_ms = now_ms };
}

fn routeOptions(config: *const config_mod.Config) evestars.RouteOptions {
    const map_settings = &config.map_panel;
    return .{
        .preference = map_settings.route_preference,
        .uses_ansiblex = map_settings.route_ansiblex,
        .sets_every_waypoint = map_settings.route_every_waypoint,
        .avoids_zone = map_settings.avoidedZones(),
    };
}

/// Takes the keyboard on top of the activation the click gave; the hotkeys are suspended meanwhile.
fn openSearch(window: *MapPanelWindow, context: Context) void {
    if (window.state.search != null) return;
    window.state.menu = null;
    window.state.region_menu = null;
    window.state.layers_menu = null;
    window.state.popup.clear();
    window.state.search = .{};
    window.search_return = window_id.WindowId.foreground();
    context.host.run(.suspend_hotkeys);
    window.panel.takeKeyboard() catch |err| slog.warn("Failed to take the keyboard for the map's search: {}", .{err});
}

/// Opens the search, or places its cursor and starts a selection once it's open.
fn pressSearchBox(window: *MapPanelWindow, context: Context, x: i32) void {
    const open = if (window.state.search) |*shown| shown else return openSearch(window, context);
    open.placeCursor(window.state.search_stops.indexAt(x), if (input_state.isShiftDown()) .extend else .move);
    open.is_selecting = true;
    // So the drag carries on past the box's edge.
    window.panel.capturePointer();
}

fn endSelecting(window: *MapPanelWindow) void {
    const open = if (window.state.search) |*shown| shown else return;
    if (!open.is_selecting) return;
    open.is_selecting = false;
    window.panel.releasePointer();
}

/// Shows the hit on the map; a hit list that has since shrunk picks nothing.
fn pickHit(window: *MapPanelWindow, context: Context, hit_index: usize) void {
    const open = window.state.search orelse return;
    const hit = open.hitAt(hit_index) orelse return;
    closePopup(window, context, .hand_back);
    switch (hit) {
        .system => |system| window.pingSystem(system),
        .region => |region| window.chooseRegion(region),
    }
}

fn onSearchCharacter(window: *MapPanelWindow, character: u16) void {
    const open = if (window.state.search) |*shown| shown else return;
    _ = open.typeCharacter(character);
}

/// Ctrl+F opens the search while it's closed.
fn onSearchKey(window: *MapPanelWindow, context: Context, key: u32) void {
    const open = if (window.state.search) |*shown| shown else {
        if (key == 'F' and input_state.isCtrlDown()) openSearch(window, context);
        return;
    };
    const is_ctrl_down = input_state.isCtrlDown();
    const extent: search.Extent = if (input_state.isShiftDown()) .extend else .move;
    switch (key) {
        vk.VK_ESCAPE => closePopup(window, context, .hand_back),
        vk.VK_RETURN => pickHit(window, context, open.picked_index),
        vk.VK_UP => open.pickPrevious(),
        vk.VK_DOWN => open.pickNext(),
        vk.VK_LEFT => open.move(if (is_ctrl_down) .word_left else .left, extent),
        vk.VK_RIGHT => open.move(if (is_ctrl_down) .word_right else .right, extent),
        vk.VK_HOME => open.move(.home, extent),
        vk.VK_END => open.move(.end, extent),
        vk.VK_DELETE => _ = open.deleteForward(),
        // Letter keys' codes are their capitals; the control characters typed for these are ignored.
        'A' => if (is_ctrl_down) open.selectAll(),
        'C' => if (is_ctrl_down) {
            _ = copySelection(open);
        },
        'X' => if (is_ctrl_down and copySelection(open)) {
            _ = open.deleteForward();
        },
        'V' => if (is_ctrl_down) paste(window, open),
        else => {},
    }
}

/// Whether there was a selection and it reached the clipboard.
fn copySelection(open: *const search.Search) bool {
    const selected = open.selectedText();
    if (selected.len == 0) return false;
    if (clipboard.setText(selected)) return true;
    slog.warn("Failed to copy '{s}' from the map's search to the clipboard", .{selected});
    return false;
}

fn paste(window: *const MapPanelWindow, open: *search.Search) void {
    const allocator = window.panel.panelAllocator();
    const text = clipboard.readText(allocator) orelse {
        slog.debug("The clipboard held no text to paste into the map's search", .{});
        return;
    };
    defer allocator.free(text);
    // A name copied from chat or a list often ends in a space or line break.
    _ = open.insert(std.mem.trim(u8, text, " \t\r\n"));
}
