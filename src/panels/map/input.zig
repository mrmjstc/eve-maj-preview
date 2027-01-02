//! What the Map Panel does with the mouse and keyboard: hover, pan and zoom, clicks, the right-click menu and the search.
const std = @import("std");
const clipboard = @import("../../platform/clipboard.zig");
const clock = @import("../../platform/clock.zig");
const input_state = @import("../../platform/input_state.zig");
const vk = @import("../../platform/virtual_keys.zig");
const window_event = @import("../../platform/window_event.zig");
const config = @import("../../config.zig");
const history = @import("../../notifications/history.zig");
const look = @import("look.zig");
const metric_segments = @import("metric_segments.zig");
const menu_mod = @import("menu.zig");
const search = @import("search.zig");
const state = @import("state.zig");
const pinned_list = @import("pinned_list.zig");
const window_mod = @import("window.zig");
const panel_host = @import("../panel_host.zig");
const popup_look = @import("../popup_look.zig");
const destinations_mod = @import("../destinations.zig");
const system_menu = @import("../system_menu.zig");
const system_menu_actions = @import("../system_menu_actions.zig");
const universe = @import("../../map/universe.zig");
const evestars = @import("../../map/evestars.zig");
const jump_range = @import("../../map/jump_range.zig");
const linked_names = @import("../../map/linked_names.zig");
const layout = @import("../../map/layout.zig");
const system_links = @import("../../map/system_links.zig");
const zkill = @import("../../map/zkill.zig");
const log = @import("../../log.zig");

const Actions = system_menu_actions.Actions;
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
        .left_press => |point| {
            _ = window.dropPeek();
            handleClick(window, context, point.x, point.y);
        },
        .left_release => {
            endPan(window);
            endSelecting(window);
            endScrolling(window);
        },
        .capture_lost => {
            // A pan ended by the OS rather than the button keeps the view it reached.
            window.state.pan = null;
            window.state.scroll_grip = null;
            if (window.state.search) |*open| open.is_selecting = false;
            return .none;
        },
        .wheel => |wheel| {
            const has_ended_peek = window.dropPeek();
            return if (onWheel(window, context, wheel) or has_ended_peek) .redraw_paced else .none;
        },
        .right_press => |point| {
            _ = window.dropPeek();
            handleRightClick(window, context, point.x, point.y);
        },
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
    window.pointer = .{ .x = x, .y = y };
    if (window.state.pan) |*pan| return continuePan(window, pan, x, y);
    if (window.state.scroll_grip) |grip| return continueScrolling(window, y, grip);
    if (window.state.search) |*open| {
        if (open.is_selecting) {
            open.placeCursor(window.state.search_stops.indexAt(x), .extend);
            return true;
        }
    }
    var hover = window.state.hitTest(window.currentAreas(), x, y);
    const has_ended_peek = window.followPeek(if (hover == .intel_row) listedSystemAt(window, hover) else null);
    if (has_ended_peek) hover = window.state.hitTest(window.currentAreas(), x, y);
    const is_pin_hovered = window.state.isPinHit(hover, x, y);
    if (hover.eql(window.state.hover) and is_pin_hovered == window.state.is_pin_hovered) return has_ended_peek;
    window.state.hover = hover;
    window.state.is_pin_hovered = is_pin_hovered;
    if (window.state.hoveredRow(.popup_row)) |row| {
        if (window.state.search) |*open| open.picked_index = row;
    }
    if (window.state.menu) |*menu| {
        const menu_context = window.menuContext(context.destinations, menu);
        if (window.state.hoveredRow(.popup_row)) |row| menu.followRow(menu_context, row);
        if (window.state.hoveredRow(.submenu_row)) |row| menu.followSubmenuRow(menu_context, row);
        followMenu(window);
    }
    return true;
}

fn onMouseLeave(window: *MapPanelWindow) void {
    window.is_tracking_mouse = false;
    _ = window.followPeek(null);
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
fn onWheel(window: *MapPanelWindow, context: Context, wheel: window_event.Wheel) bool {
    if (window.state.isPopupOpen()) return false;
    const point = window.panel.clientPoint(wheel.screen);
    if (window.state.intel_card) |*card| {
        if (card.box.containsPoint(point)) {
            const offset = card.view.offset;
            card.view.turnWheel(wheel.delta);
            if (card.view.offset == offset) return false;
            // The row that lands under the pointer takes the hover.
            _ = onMouseMove(window, context, point.x, point.y);
            return true;
        }
    }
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

/// Drags the Intel card's scrollbar until the button is let go.
fn beginScrolling(window: *MapPanelWindow, y: i32) void {
    const card = if (window.state.intel_card) |*shown| shown else return;
    window.state.scroll_grip = card.view.grabThumb(y);
    window.panel.capturePointer();
}

/// Whether the Intel card scrolled; `grip` is state.scroll_grip.
fn continueScrolling(window: *MapPanelWindow, y: i32, grip: i32) bool {
    const card = if (window.state.intel_card) |*shown| shown else return false;
    const offset = card.view.offset;
    card.view.dragThumb(y, grip);
    return card.view.offset != offset;
}

fn endScrolling(window: *MapPanelWindow) void {
    if (window.state.scroll_grip == null) return;
    window.state.scroll_grip = null;
    window.panel.releasePointer();
}

fn openNewEden(window: *MapPanelWindow) void {
    window.state.is_picking_region = true;
    window.state.is_choosing_regions = false;
    window.state.chosen_regions = null;
    window.state.opened_in_new_eden = .empty;
    // A hovered system's place means nothing over New Eden.
    window.state.hover = .none;
}

/// Shows `region`, opening it if it isn't among those shown; null goes back to the map as it was.
fn leaveNewEden(window: *MapPanelWindow, region: ?universe.RegionIndex) void {
    if (region) |picked| {
        if (!window.state.regions.contains(picked)) return window.chooseRegion(picked);
        window.state.leaveSystemMap();
    }
    window.state.is_picking_region = false;
    window.state.hover = .none;
}

fn toggleCollapsed(window: *MapPanelWindow, card: state.Card) void {
    setCollapsed(window, card, !window.isCollapsed(card));
}

/// Saves the change, except in New Eden, where it lasts until New Eden closes.
fn setCollapsed(window: *MapPanelWindow, card: state.Card, is_collapsed: bool) void {
    if (window.isCollapsed(card) == is_collapsed) return;
    if (window.state.isInNewEden()) return window.state.opened_in_new_eden.setPresent(card, !is_collapsed);
    switch (card) {
        .intel => window.store.update(.{ .map_panel = .{ .intel_collapsed = is_collapsed } }),
        .wormholes => window.store.update(.{ .map_panel = .{ .wormholes_collapsed = is_collapsed } }),
        .sov_timers => window.store.update(.{ .map_panel = .{ .sov_timers_collapsed = is_collapsed } }),
        .pinned => window.store.update(.{ .map_panel = .{ .pinned_collapsed = is_collapsed } }),
    }
}

fn handleClick(window: *MapPanelWindow, context: Context, x: i32, y: i32) void {
    const hit = window.state.hitTest(window.currentAreas(), x, y);
    switch (hit) {
        .none => {
            if (window.state.isPopupOpen()) {
                closePopup(window, context, .hand_back);
                return;
            }
            // A click beside its regions leaves New Eden open.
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
        } else if (window.state.hasSystemMap()) {
            window.state.leaveSystemMap();
        } else {
            openNewEden(window);
        },
        .reset => window.resetView(),
        .metric => |segment| window.store.update(.{
            .map_panel = .{ .metric = metric_segments.metricAfterClick(window.config.map_panel.metric, segment) },
        }),
        .span => |span| window.store.update(.{ .map_panel = .{ .traffic_span = span } }),
        .toggle => |toggle| pressToggle(window, toggle),
        .bar, .intel_body => {},
        .intel_scrollbar => beginScrolling(window, y),
        .intel_header => toggleCollapsed(window, .intel),
        .region => |region| {
            if (input_state.isCtrlDown()) {
                window.toggleChosenRegion(context.destinations, region);
                return;
            }
            window.chooseRegion(region);
        },
        .intel_row => |row| openIntelRow(window, row),
        .wormhole_header => toggleCollapsed(window, .wormholes),
        .wormhole_row => |row| openWormholeRow(window, row),
        .timer_header => toggleCollapsed(window, .sov_timers),
        .timer_row => |row| openTimerRow(window, row),
        .pinned_header => toggleCollapsed(window, .pinned),
        .pinned_row => |row| openPinnedRow(window, row),
        .legend_header => window.store.update(.{ .map_panel = .{ .legend_collapsed = !window.config.map_panel.legend_collapsed } }),
        .route_header => context.destinations.clearRoute(),
        .route_row => |row| sendRouteRow(window, context.destinations, row),
        .wormhole_tab => |hub| {
            window.state.wormhole_hub = hub;
            window.state.wormhole_scroll = 0;
            setCollapsed(window, .wormholes, false);
        },
        .kill_row => |row| openKillRow(window, context, row),
        .card_tab => |tab| {
            window.state.card_tab = tab;
            setCollapsed(window, .intel, false);
        },
        .node => |node| {
            const system = window.state.layout.nodes[node.toInt()].system;
            if (input_state.isShiftDown() and window.state.layout.isBorder(node) and window.state.layout.regions.isJustPast(system)) {
                return togglePeered(window, context.destinations, system);
            }
            window.state.focus_system = if (window.state.focus_system == system) null else system;
            // The one listed first when its pin is hovered.
            if (window.state.marks.leadOf(system)) |lead| context.host.run(.{ .activate = lead.source_window });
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
            const box = window.state.chrome.toggles.get(.layers);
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
    const entry = intelEntryAt(window, row_index) orelse return;
    if (entry.system) |system| window.pingSystem(system);
}

/// The newest report a row of the Intel card lists; borrows from the history until its next report.
fn intelEntryAt(window: *const MapPanelWindow, row_index: usize) ?*const history.Entry {
    const entries = (window.intel_history orelse return null).entries.items;
    const rows = window.state.intel_rows.items;
    // Either may have been emptied since the render that showed the row.
    if (row_index >= rows.len or rows[row_index].first_index >= entries.len) return null;
    return &entries[rows[row_index].first_index];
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
    system_menu_actions.openUrl(context.destinations, .zkillboard, url, clock.Ticks.now().ms);
}

fn handleRightClick(window: *MapPanelWindow, context: Context, x: i32, y: i32) void {
    const hit = window.state.hitTest(window.currentAreas(), x, y);
    if (window.state.isPopupOpen()) {
        closePopup(window, context, .hand_back);
        return;
    }
    // A listed system may be off the map, so its menu opens at the cursor.
    if (listedSystemAt(window, hit)) |system| {
        openSystemMenu(window, context, .{ .system = system, .anchor = .{ .x = x, .y = y }, .linked_names = reportNamesAt(window, hit) });
        return;
    }
    const node_index = nodeWithMenuAt(window, hit, x, y) orelse {
        if (regionWithMenuAt(window, hit, x, y)) |region| openRegionMenu(window, region, x, y);
        return;
    };
    const node = window.state.layout.nodes[node_index.toInt()];
    openSystemMenu(window, context, .{ .system = node.system, .anchor = .{ .x = node.x, .y = node.y } });
}

/// The system a card row under `hit` lists; null off the rows.
fn listedSystemAt(window: *const MapPanelWindow, hit: Hover) ?SystemIndex {
    if (hit == .wormhole_row) return (window.state.wormholeEntryAt(hit.wormhole_row) orelse return null).system;
    if (hit == .timer_row) return (window.state.timerEntryAt(hit.timer_row) orelse return null).system;
    if (hit == .pinned_row) return window.state.pinnedEntryAt(hit.pinned_row);
    if (hit == .intel_row) return (intelEntryAt(window, hit.intel_row) orelse return null).system;
    return null;
}

/// The names a report under `hit` may give pilots by; none off the Intel card.
fn reportNamesAt(window: *const MapPanelWindow, hit: Hover) linked_names.LinkedNames {
    if (hit != .intel_row) return .{};
    const entry = intelEntryAt(window, hit.intel_row) orelse return .{};
    const facts = if (entry.intel) |*intel| intel else return .{};
    return system_menu_actions.menuNames(window.config, window.pilots, &facts.linked_names);
}

/// Selects the menu's system too.
fn openSystemMenu(window: *MapPanelWindow, context: Context, menu: system_menu.Menu) void {
    window.state.focus_system = menu.system;
    window.state.menu = menu;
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
    const action = menu.pressRow(window.menuContext(context.destinations, menu), row_index);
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
        .region_dividers => window.store.update(.{ .map_panel = .{ .show_region_dividers = is_shown } }),
    }
}

fn pressRegionRow(window: *MapPanelWindow, context: Context, region_menu: menu_mod.RegionMenu, row_index: usize) void {
    const site = region_menu.siteAt(row_index) orelse return;
    closePopup(window, context, .hand_back);
    system_menu_actions.openUrl(context.destinations, site, system_links.regionUrl(site, region_menu.region), clock.Ticks.now().ms);
}

fn pressSubmenuRow(window: *MapPanelWindow, context: Context, row_index: usize) void {
    const menu = if (window.state.menu) |*open| open else return;
    const action = menu.pressSubmenuRow(window.menuContext(context.destinations, menu), row_index);
    followMenu(window);
    runMenuAction(window, context, action);
}

fn pressNestedRow(window: *MapPanelWindow, context: Context, row_index: usize) void {
    const menu = window.state.menu orelse return;
    runMenuAction(window, context, menu.pressNestedRow(&context.destinations.targets, row_index));
}

fn runMenuAction(window: *MapPanelWindow, context: Context, action: system_menu.Action) void {
    const menu = window.state.menu orelse return;
    if (action.closesMenu()) closePopup(window, context, .hand_back);
    const actions = menuActions(window, context.destinations);
    const panel_action = actions.run(action, menu.system) orelse return;
    switch (panel_action) {
        .show_route => planRoute(window, &actions, menu.system),
        .toggle_pin => togglePin(window, &actions, menu.system),
        // Only the Intel Panel's menu has it.
        .show_on_map => {},
        .show_range => |ship| showRange(window, menu.system, ship),
        .open_range_view => |ship| if (ship) |shown| window.state.openRangeView(.measure(menu.system, shown)) else window.state.leaveSystemMap(),
        .open_jump_tree => |jumps| if (jumps) |shown| window.state.openJumpTree(.measure(menu.system, shown)) else window.state.leaveSystemMap(),
    }
}

/// Marks what's in reach of `system` among the regions, or in Jump Tree; null clears the marks.
fn showRange(window: *MapPanelWindow, system: SystemIndex, ship: ?jump_range.Ship) void {
    // Range View has nothing out of range to tell the marks from.
    if (window.state.rangeView() != null) {
        const region = universe.systemInfo(system).region;
        // The system can lie outside the regions this goes back to.
        if (!window.state.regions.contains(region)) window.chooseRegion(region);
        window.state.leaveSystemMap();
    }
    window.state.focus_system = system;
    window.state.reach = if (ship) |shown| .measure(system, shown) else null;
}

fn menuActions(window: *const MapPanelWindow, destinations: *Destinations) Actions {
    return .{
        .allocator = window.panel.panelAllocator(),
        .store = window.store,
        .token = window.evestarsToken(),
        .destinations = destinations,
        .character_name = if (window.state.marks.routed()) |routed| routed.character_name else "",
        .now_ms = clock.Ticks.now().ms,
    };
}

/// From the system of Marks.routed's client, which is where a route sent to it would start.
fn planRoute(window: *const MapPanelWindow, actions: *const Actions, system: SystemIndex) void {
    const routed = window.state.marks.routed() orelse {
        actions.destinations.showFailureText(.print("Switch to a client to plan from where it is", .{}), actions.now_ms);
        return;
    };
    const options = system_menu_actions.routeOptions(window.config);
    actions.destinations.planRoute(actions.routeRequest(&options), routed.system, system);
}

/// Sets the route for Marks.routed's character, which may have changed since the route was planned.
fn sendRouteRow(window: *const MapPanelWindow, destinations: *Destinations, row_index: usize) void {
    const actions = menuActions(window, destinations);
    if (actions.character_name.len == 0) {
        destinations.showFailureText(.print("Switch to a client to send it the route", .{}), actions.now_ms);
        return;
    }
    const options = system_menu_actions.routeOptions(window.config);
    destinations.sendRoute(actions.routeRequest(&options), row_index);
}

/// Opens the Pinned card on a pin, so the system shows there.
fn togglePin(window: *MapPanelWindow, actions: *const Actions, system: SystemIndex) void {
    const name = universe.systemName(system);
    const pinned = window.config.map_panel.pinned_system_ids.items;
    const is_pinning = !pinned_list.isPinned(pinned, system);
    const verb = if (is_pinning) "pin" else "unpin";
    if (is_pinning and pinned.len >= pinned_list.MAX_ENTRIES) {
        actions.destinations.showFailureText(.print("The Pinned card holds {d} systems at most", .{pinned_list.MAX_ENTRIES}), actions.now_ms);
        return;
    }
    const is_pinned = window.store.toggleMapSystem(.pinned_system_ids, universe.systemInfo(system).id) catch |err| {
        slog.err("Failed to {s} '{s}': {}", .{ verb, name, err });
        actions.destinations.showFailureText(.print(TOGGLE_FAILED_FORMAT, .{ verb, name }), actions.now_ms);
        return;
    };
    if (is_pinned) setCollapsed(window, .pinned, false);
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
    if (std.mem.findScalar(u32, peered, id) == null and peered.len >= config.MapPanel.max_peered_systems) {
        _ = try window.store.toggleMapSystem(.peered_system_ids, peered[0]);
    }
    _ = try window.store.toggleMapSystem(.peered_system_ids, id);
}

/// The hotkeys stay suspended until the search closes.
fn openSearch(window: *MapPanelWindow, context: Context) void {
    if (window.state.search != null) return;
    _ = window.dropPeek();
    window.state.menu = null;
    window.state.region_menu = null;
    window.state.layers_menu = null;
    window.state.popup.clear();
    window.state.search = .{};
    window.search_return = .foreground();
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
    open.typeCharacter(character);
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
        vk.VK_DELETE => open.deleteForward(),
        // Letter keys' codes are their capitals; the control characters typed for these are ignored.
        'A' => if (is_ctrl_down) open.selectAll(),
        'C' => if (is_ctrl_down) {
            _ = copySelection(open);
        },
        'X' => if (is_ctrl_down and copySelection(open)) open.deleteForward(),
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
    open.insert(std.mem.trim(u8, text, " \t\r\n"));
}
