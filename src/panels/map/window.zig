//! The Map Panel's window: its settings, the regions it shows, and drawing each frame.
const std = @import("std");
const clock = @import("../../platform/clock.zig");
const overlay_bitmap = @import("../../platform/overlay_bitmap.zig");
const panel_window = @import("../../platform/panel_window.zig");
const text = @import("../../platform/text.zig");
const window_id = @import("../../platform/window_id.zig");
const geometry = @import("../../util/geometry.zig");
const config_mod = @import("../../config.zig");
const types = @import("../../config/types.zig");
const history = @import("../../notifications/history.zig");
const history_look = @import("../history_look.zig");
const history_rows = @import("../history_rows.zig");
const destinations_mod = @import("../destinations.zig");
const label_sprites_mod = @import("label_sprites.zig");
const look = @import("look.zig");
const metric_segments = @import("metric_segments.zig");
const paint = @import("paint.zig");
const pinned_list = @import("pinned_list.zig");
const scene_mod = @import("scene.zig");
const state_mod = @import("state.zig");
const text_mod = @import("text.zig");
const timer_list = @import("timer_list.zig");
const wormhole_list = @import("wormhole_list.zig");
const panel_chrome = @import("../panel_chrome.zig");
const panel_host = @import("../panel_host.zig");
const panel_lifecycle = @import("../panel_lifecycle.zig");
const panel_look = @import("../panel_look.zig");
const peek_wait_mod = @import("../peek_wait.zig");
const popup_menu = @import("../popup_menu.zig");
const system_menu = @import("../system_menu.zig");
const system_menu_actions = @import("../system_menu_actions.zig");
const theme_mod = @import("../theme.zig");
const title_bar_mod = @import("../title_bar.zig");
const palette = @import("../../palette.zig");
const universe = @import("../../map/universe.zig");
const layout = @import("../../map/layout.zig");
const campaigns_mod = @import("../../map/campaigns.zig");
const pilots_feed = @import("../../map/pilots_feed.zig");
const spreads_mod = @import("../../map/spreads.zig");
const wormholes = @import("../../map/wormholes.zig");
const security = @import("../../map/security.zig");
const scout = @import("../../clients/scout.zig");
const fixed_text = @import("../../util/fixed_text.zig");
const pixel_buffer = @import("../../util/pixel_buffer.zig");
const log = @import("../../log.zig");

const Point = geometry.Point;
const Rect = geometry.Rect;
const Size = geometry.Size;
const Campaigns = campaigns_mod.Campaigns;
const Destinations = destinations_mod.Destinations;
const FixedText = fixed_text.FixedText;
const LabelSprites = label_sprites_mod.LabelSprites;
const Layout = layout.Layout;
const MapColors = config_mod.MapColors;
const MapFonts = paint.MapFonts;
const Writer = panel_chrome.Writer;
const MapState = state_mod.MapState;
const OverlayBitmap = overlay_bitmap.OverlayBitmap;
const PanelWindow = panel_window.PanelWindow;
const PeekWait = peek_wait_mod.PeekWait;
const PilotsFeed = pilots_feed.PilotsFeed;
const Regions = layout.Regions;
const RegionIndex = universe.RegionIndex;
const Scene = scene_mod.Scene;
const Spreads = spreads_mod.Spreads;
const SystemIndex = universe.SystemIndex;
const Theme = theme_mod.Theme;
const TitleBar = title_bar_mod.TitleBar;
const slog = log.Scoped("map_panel");

/// Fires once the pointer has rested on an intel row; past map_panel.zig's own timer IDs.
pub const PEEK_TIMER_ID: usize = 4;
/// Granularity of ages baked into the render signature, so they don't redraw every tick.
const AGE_BUCKET_MS: u64 = 15_000;
/// When the screen's refresh rate can't be read.
const FALLBACK_REFRESH_HZ: u64 = 60;

comptime {
    std.debug.assert(config_mod.MapPanel.max_border_jumps == layout.MAX_BORDER_JUMPS);
    std.debug.assert(config_mod.MapPanel.max_peered_systems == layout.MAX_PEERED);
}

/// What the window reads from outside itself; each is kept, so must outlive it.
pub const Sources = struct {
    /// The reports the Intel card lists.
    intel_history: ?*const history.History,
    /// The settings every profile shares.
    global: ?*const config_mod.Global,
    destinations: *Destinations,
    pilots: *const PilotsFeed,
};

/// What the cards sized to their text show this render.
const ChromeShown = struct {
    /// Borrowed for the render.
    title: []const u8,
    shows_reset: bool,
    metric: types.MapMetric,
    /// Room for the span bar beside the metric bar, kept while any metric could show it.
    has_span_room: bool,
    /// The span bar itself, for Eve Stars' longer sums.
    shows_spans: bool,
    /// The legends' card's width, so the toggle bar can keep clear of it.
    legend_width: i32,
};

/// The borderless window a click-through map shows in, over where its normal window's client area was.
const Overlay = struct {
    size: Size,
    /// The settings' size it last took, so an overlay that fills the screen keeps its size until they change.
    settled_size: Size,
    /// Where the maximized window it replaced goes back to once restored; null if that window wasn't maximized.
    restored_top_left: ?Point = null,

    fn atSettingsSize(map_settings: *const config_mod.MapPanel) Overlay {
        const size = settingsSize(map_settings);
        return .{ .size = size, .settled_size = size };
    }
};

pub const MapPanelWindow = struct {
    panel: PanelWindow,
    /// Null while `panel` is a normal window.
    overlay: ?Overlay,
    /// For the names on the map, smaller than the panel's own fonts so more of them fit.
    label_font: text.CachedFont = .{},
    /// The systems' names in label_font, each drawn once and blended into every frame after.
    label_sprites: LabelSprites,
    /// The Painter's mask, made the first frame that has a region divider, storm, incursion, sov timer or route, or no background; freed by hide.
    mask: ?pixel_buffer.Mask = null,
    /// For the regions' names beside each region on the map.
    title_font: text.CachedFont = .{},
    /// The cards' and controls' text, in the theme's font rather than the panel's.
    ui_font: text.CachedFont = .{},
    ui_small_font: text.CachedFont = .{},
    /// A picked segment's label and the cards' headings.
    ui_strong_font: text.CachedFont = .{},
    /// Made the first time a menu or the search's suggestions open.
    menu_fonts: popup_menu.CachedFonts = .{},
    /// The title card's heading.
    ui_heading_font: text.CachedFont = .{},
    /// Borrowed; outlives the window.
    store: *config_mod.ProfileStore,
    /// Borrowed; outlives the window.
    config: *const config_mod.Config,
    state: MapState,
    /// The maps Spread Out Systems has worked out.
    spreads: Spreads = .{},
    /// When the map began to show compact for want of its spread; null while it isn't.
    spread_wait_start_ms: ?u64 = null,
    /// The region IDs last read from the settings, so only a change to them moves the map; following a client doesn't touch them.
    settled_region_ids: [layout.MAX_REGIONS]u32,
    /// The window is waiting for the mouse to leave, to clear the hover.
    is_tracking_mouse: bool = false,
    /// For the Intel card's rows.
    peek_wait: PeekWait = .{},
    /// The reports the Intel card lists; borrowed from App's intel, outlives the window.
    intel_history: ?*const history.History,
    /// The settings every profile shares, for Eve Stars; borrowed, outlives the window.
    global: ?*const config_mod.Global,
    /// Shared with the other panels; borrowed, outlives the window.
    destinations: *Destinations,
    /// Shared with the Intel Panel, for the menus of the Intel card's rows; borrowed, outlives the window.
    pilots: *const PilotsFeed,
    /// What had the keyboard before the search, to hand it back.
    search_return: ?window_id.WindowId = null,
    /// The panel's pump timer is running.
    is_pumping: bool = false,
    /// The panel's ripple timer is running.
    is_rippling: bool = false,
    title_bar: TitleBar,
    /// The title bar's text, as the taskbar shows it too.
    title: FixedText = .{},
    /// One refresh of the screen the window is on; a moving map draws no more often, as the screen can't show it.
    frame_interval_us: u64,
    /// When the last frame started drawing.
    last_frame_us: u64 = 0,

    /// `class_name` must already be registered.
    pub fn init(context: panel_host.Context, class_name: [*:0]const u8, sources: Sources, is_click_through: bool) !MapPanelWindow {
        const map_settings = &context.store.live.map_panel;
        const panel = try initPanel(context, class_name, is_click_through);
        return .{
            .panel = panel,
            .overlay = if (is_click_through) .atSettingsSize(map_settings) else null,
            .label_sprites = .init(context.allocator),
            .title_bar = .init(),
            .store = context.store,
            .config = &context.store.live,
            .state = .{ .regions = regionsFromSettings(map_settings) },
            .settled_region_ids = savedRegionIds(map_settings),
            .intel_history = sources.intel_history,
            .global = sources.global,
            .destinations = sources.destinations,
            .pilots = sources.pilots,
            .frame_interval_us = frameIntervalOf(&panel),
        };
    }

    pub fn deinit(self: *MapPanelWindow) void {
        self.label_sprites.deinit();
        self.spreads.deinit(self.panel.panelAllocator());
        if (self.mask) |*mask| mask.deinit();
        self.label_font.deinit(self.panel.panelAllocator());
        self.title_font.deinit(self.panel.panelAllocator());
        self.ui_font.deinit(self.panel.panelAllocator());
        self.ui_small_font.deinit(self.panel.panelAllocator());
        self.ui_strong_font.deinit(self.panel.panelAllocator());
        self.menu_fonts.deinit(self.panel.panelAllocator());
        self.ui_heading_font.deinit(self.panel.panelAllocator());
        self.title_bar.deinit(self.panel.panelAllocator());
        self.panel.deinit();
    }

    pub fn hide(self: *MapPanelWindow) void {
        _ = self.dropPeek();
        self.peek_wait = .{};
        self.panel.hide();
        if (self.mask) |*mask| mask.deinit();
        self.mask = null;
    }

    /// Swaps a normal window for a click-through overlay or back, without an owner yet; the caller deinits the returned old one once the new one shows.
    pub fn replacePanel(self: *MapPanelWindow, context: panel_host.Context, class_name: [*:0]const u8, is_click_through: bool) !PanelWindow {
        const map_settings = &self.config.map_panel;
        _ = self.dropPeek();
        const top_left = self.normalTopLeft();
        // A position the settings don't remember is only known from the window it replaces.
        const is_left_elsewhere = top_left.x != map_settings.x or top_left.y != map_settings.y;
        var panel = try initPanel(context, class_name, is_click_through);
        var overlay: ?Overlay = null;
        if (is_click_through) {
            overlay = .atSettingsSize(map_settings);
            if (self.panel.isMaximized()) {
                const screen_origin = self.panel.clientPoint(.{ .x = 0, .y = 0 });
                overlay = .{ .size = self.panel.clientSize(), .settled_size = settingsSize(map_settings), .restored_top_left = top_left };
                panel.leaveAt(.{ .x = -screen_origin.x, .y = -screen_origin.y });
            } else if (is_left_elsewhere) {
                panel.leaveAt(overlayPlace(top_left));
            }
        } else if (is_left_elsewhere) {
            panel.leaveAt(top_left);
        }

        const replaced = self.panel;
        self.panel = panel;
        self.overlay = overlay;
        // The new window has none of the old one's title or pointer.
        self.title = .{};
        self.title_bar.forgetPointer();
        self.is_tracking_mouse = false;
        self.peek_wait = .{};
        self.state.hover = .none;
        self.state.pan = null;
        return replaced;
    }

    /// Where a normal window's corner goes: the settings' place once that changes, else where the user left it.
    fn normalTopLeft(self: *const MapPanelWindow) Point {
        if (!self.panel.isSettledAt(self.settingsPlace())) return .{ .x = self.config.map_panel.x, .y = self.config.map_panel.y };
        const home = self.panel.home;
        const overlay = self.overlay orelse return home;
        return overlay.restored_top_left orelse .{ .x = home.x - panel_window.frameInset(home), .y = home.y };
    }

    /// Where the settings put `panel`.
    fn settingsPlace(self: *const MapPanelWindow) Point {
        const top_left: Point = .{ .x = self.config.map_panel.x, .y = self.config.map_panel.y };
        return if (self.overlay == null) top_left else overlayPlace(top_left);
    }

    /// Maximized, or an overlay in place of a maximized window.
    pub fn fillsScreen(self: *const MapPanelWindow) bool {
        const overlay = self.overlay orelse return self.panel.isMaximized();
        return overlay.restored_top_left != null;
    }

    /// Only what's on the map is drawn, over whatever is beneath the window.
    fn isMapOnly(self: *const MapPanelWindow) bool {
        return self.overlay != null and self.config.map_panel.map_only;
    }

    /// The area the map draws.
    fn drawnSize(self: *const MapPanelWindow) Size {
        const overlay = self.overlay orelse return self.panel.clientSize();
        return overlay.size;
    }

    /// Takes the settings' size once it changes.
    fn followSize(self: *MapPanelWindow) void {
        const size = settingsSize(&self.config.map_panel);
        const overlay = if (self.overlay) |*shown| shown else return self.panel.followSize(size.width, size.height);
        if (overlay.settled_size.width == size.width and overlay.settled_size.height == size.height) return;
        overlay.* = .atSettingsSize(&self.config.map_panel);
    }

    pub fn followSettings(self: *MapPanelWindow) void {
        const map_settings = &self.config.map_panel;
        const place = self.settingsPlace();
        if (self.overlay) |*overlay| {
            // A new place ends an overlay's filling the screen.
            if (!self.panel.isSettledAt(place)) overlay.* = .atSettingsSize(map_settings);
        }
        self.panel.followPosition(place.x, place.y);
        const saved = savedRegionIds(map_settings);
        if (std.mem.eql(u32, &saved, &self.settled_region_ids)) return;
        self.settled_region_ids = saved;
        self.state.showRegions(regionsFromSettings(map_settings));
    }

    /// Once a move or resize by hand ends.
    pub fn afterSizeMove(self: *MapPanelWindow) void {
        self.saveWindowPlacement();
        // It may have moved to a screen with another refresh rate.
        self.frame_interval_us = frameIntervalOf(&self.panel);
    }

    /// A maximized window keeps the size it restores to.
    fn saveWindowPlacement(self: *MapPanelWindow) void {
        const map_settings = &self.config.map_panel;
        if (self.panel.isMaximized()) return;
        const client_size = self.panel.clientSize();
        self.store.update(.{ .map_panel = .{ .width = client_size.width, .height = client_size.height } });
        const top_left = self.panel.topLeft() orelse return;
        // False when it was only resized while shown away from its saved place, which is kept.
        if (!self.panel.noteMoved(top_left)) return;
        if (!map_settings.remember_position) return;
        self.store.update(.{ .map_panel = .{ .x = top_left.x, .y = top_left.y } });
    }

    /// Picked by the user, so it's what the panel reopens on.
    pub fn chooseRegion(self: *MapPanelWindow, region: RegionIndex) void {
        self.chooseRegions(.one(region));
    }

    /// Picked by the user, so they're what the panel reopens on.
    pub fn chooseRegions(self: *MapPanelWindow, regions: Regions) void {
        self.state.showRegions(regions);
        self.saveRegions();
    }

    /// Saves the one region left, as when it's picked.
    pub fn resetView(self: *MapPanelWindow) void {
        self.state.resetView(self.config.map_panel.follow_active);
        self.saveRegions();
    }

    /// Ctrl-clicked in New Eden: adds `region` to what it will show, or takes it out, down to none.
    pub fn toggleChosenRegion(self: *MapPanelWindow, destinations: *Destinations, region: RegionIndex) void {
        var chosen = self.state.chosen_regions orelse self.state.regions;
        switch (chosen.toggle(region)) {
            .added, .removed => {},
            .replaced => |dropped| showDropped(destinations, dropped),
            .last => chosen = .{},
        }
        self.state.chosen_regions = chosen;
        self.state.is_choosing_regions = true;
    }

    /// Adds `region` beside those shown, or takes it out; whether the map changed.
    pub fn toggleRegion(self: *MapPanelWindow, destinations: *Destinations, region: RegionIndex) bool {
        var regions = self.state.regions;
        switch (regions.toggle(region)) {
            .added, .removed => {},
            .replaced => |dropped| showDropped(destinations, dropped),
            .last => return false,
        }
        self.state.leaveSystemMap();
        self.state.regions = regions;
        self.state.layout.view = .{};
        // A hovered exit's place can be gone once the layout is rebuilt.
        self.state.hover = .none;
        if (self.state.focus_system) |system| {
            if (!regions.contains(universe.systemInfo(system).region)) self.state.focus_system = null;
        }
        self.saveRegions();
        return true;
    }

    fn saveRegions(self: *MapPanelWindow) void {
        self.settled_region_ids = regionIds(&self.state.regions);
        const ids = self.settled_region_ids;
        self.store.update(.{ .map_panel = .{ .region_id = ids[0], .extra_region_id1 = ids[1], .extra_region_id2 = ids[2], .extra_region_id3 = ids[3] } });
    }

    /// Keeps Range View, Jump Tree or the regions shown when they hold `system`.
    fn selectSystem(self: *MapPanelWindow, system: SystemIndex) void {
        const region = universe.systemInfo(system).region;
        if (self.isOnMap(system)) {
            self.state.is_picking_region = false;
        } else if (self.state.regions.contains(region)) {
            self.state.is_picking_region = false;
            self.state.leaveSystemMap();
        } else {
            self.chooseRegion(region);
        }
        self.state.focus_system = system;
    }

    /// selectSystem, then ripples it once so the eye finds it.
    pub fn pingSystem(self: *MapPanelWindow, system: SystemIndex) void {
        self.selectSystem(system);
        self.state.ping = .{ .system = system, .started_ms = clock.Ticks.now().ms };
    }

    /// `system` is the intel row's under the pointer, or null off the rows; whether a peek ended, which can move what's under the pointer.
    pub fn followPeek(self: *MapPanelWindow, system: ?SystemIndex) bool {
        switch (self.peek_wait.follow(if (self.config.intel_panel.peek_on_hover) system else null)) {
            .none => return false,
            .wait_ms => |delay_ms| {
                self.panel.startTimer(PEEK_TIMER_ID, delay_ms) catch |err| slog.warn("Failed to start the timer for peeking at an intel row's system: {}", .{err});
                return false;
            },
            .end => {
                self.panel.stopTimer(PEEK_TIMER_ID);
                return self.endPeek();
            },
        }
    }

    /// Once PEEK_TIMER_ID fires.
    pub fn finishPeekWait(self: *MapPanelWindow) void {
        self.panel.stopTimer(PEEK_TIMER_ID);
        self.peekAt(self.peek_wait.finish() orelse return);
    }

    /// Shows `system` as if the pointer were on it, with its region open if it isn't on the map, until endPeek.
    pub fn peekAt(self: *MapPanelWindow, system: SystemIndex) void {
        _ = self.endPeek();
        self.state.startPeek(system, self.isOnMap(system));
    }

    /// Whether there was one.
    pub fn endPeek(self: *MapPanelWindow) bool {
        if (self.state.peek == null) return false;
        // Built now rather than by the next render, as isOnMap and the hit test read it before then.
        if (self.state.endPeek()) self.ensureLayout(self.currentAreas());
        return true;
    }

    /// endPeek, or an end to the wait for one, for input that acts on what the peek covers.
    pub fn dropPeek(self: *MapPanelWindow) bool {
        self.panel.stopTimer(PEEK_TIMER_ID);
        self.peek_wait.settle();
        return self.endPeek();
    }

    /// In Range View or Jump Tree, or a region shown or its border systems, as last laid out.
    fn isOnMap(self: *const MapPanelWindow, system: SystemIndex) bool {
        return self.state.layout.nodeOf(system) != null;
    }

    fn isIntelInside(self: *const MapPanelWindow) bool {
        const intel_settings = &self.config.intel_panel;
        return panel_look.isWanted(intel_settings) and intel_settings.attached and self.intel_history != null;
    }

    /// The Intel card shows intel inside the map, kills, or both under tabs.
    fn hasSideCard(self: *const MapPanelWindow) bool {
        return self.isIntelInside() or self.config.map_panel.show_kills;
    }

    /// The tab picked, or the only one that can show.
    fn shownTab(self: *const MapPanelWindow) look.CardTab {
        if (!self.isIntelInside()) return .kills;
        if (!self.config.map_panel.show_kills) return .intel;
        return self.state.card_tab;
    }

    pub fn isCollapsed(self: *const MapPanelWindow, card: state_mod.Card) bool {
        return self.state.isCollapsed(&self.config.map_panel, card);
    }

    /// Whether the size changed, and so the panel needs a redraw.
    pub fn onSize(self: *MapPanelWindow, width: i32, height: i32) bool {
        // Only a render resizes an overlay, and it mustn't start another.
        if (self.overlay != null) return false;
        return self.panel.setClientSize(.{ .width = width, .height = height });
    }

    /// Empty while the Intel Panel isn't inside the map.
    fn intelEntries(self: *const MapPanelWindow, buffer: []history.Entry) []const history.Entry {
        const intel_history = self.intel_history orelse return &.{};
        return if (self.isIntelInside()) intel_history.snapshot(buffer) else &.{};
    }

    /// Fills intel_rows or kill_rows with what fits, after the chrome is measured; leaves `writer` holding the chrome's name font.
    fn placeIntelCard(self: *MapPanelWindow, writer: *Writer, areas: look.Areas, fonts: MapFonts, entries: []const history.Entry, scene: Scene) ?look.IntelCard {
        if (!self.hasSideCard()) return null;
        const header_height = look.intelHeaderHeight(areas.card_height);
        const row_height = look.intelRowHeight(fonts.chrome.name_height);
        const top = self.columnTop(areas);
        const column_bottom = self.timerColumnBottom(areas, fonts);
        // Half the column while the wormhole card shares it.
        const bottom = if (self.showsWormholeCard()) top + @divTrunc(column_bottom - top, 2) else column_bottom;
        const capacity = look.IntelCard.capacity(top, bottom, header_height, row_height);
        const tab = self.shownTab();
        const row_count = switch (tab) {
            .intel => blk: {
                self.state.intel_row_count = history_look.build(&self.state.intel_rows, entries, capacity, history_look.buildOptions(self.config.intel_panel.merge_enabled, self.config.intel_panel.merge_window_sec, null));
                break :blk self.state.intel_row_count;
            },
            .kills => self.listKills(scene, capacity),
        };
        var card: look.IntelCard = .init(areas, .{
            .top = top,
            .header_height = header_height,
            .row_height = row_height,
            .row_count = row_count,
            .is_collapsed = self.isCollapsed(.intel),
        });
        card.tab = tab;
        if (self.isIntelInside() and self.config.map_panel.show_kills) layOutTabs(look.CardTab, text_mod.cardTabName, writer, fonts, card.header, tab, &card.tabs.values);
        return card;
    }

    /// Below the Intel card or in its place, keeping the scroll inside the list; leaves `writer` holding the chrome's name font.
    fn placeWormholeCard(self: *MapPanelWindow, writer: *Writer, areas: look.Areas, fonts: MapFonts, scene: Scene) ?look.ListCard {
        if (!self.showsWormholeCard()) return null;
        const hub = self.state.wormhole_hub;
        self.state.wormhole_entry_count = if (scene.shownWormholes(self.config)) |connections| wormhole_list.build(connections, hub, &self.state.wormhole_entries).len else 0;
        const top = if (self.state.intel_card) |*intel| intel.box.bottom + look.CARD_GAP else self.columnTop(areas);
        const row_height = look.listRowHeight(fonts.chrome.name_height);
        const bottom = self.timerColumnBottom(areas, fonts);
        const probe: look.ListCard = .init(areas, .{
            .top = top,
            .header_height = look.intelHeaderHeight(areas.card_height),
            .row_height = row_height,
            .is_collapsed = true,
        }, bottom);
        self.state.wormhole_scroll = @min(self.state.wormhole_scroll, probe.maxScroll(self.state.wormhole_entry_count));
        const shown_count = self.state.wormhole_entry_count - self.state.wormhole_scroll;
        var card: look.ListCard = .init(areas, .{
            .top = top,
            .header_height = look.intelHeaderHeight(areas.card_height),
            .row_height = row_height,
            .row_count = shown_count,
            .is_collapsed = self.isCollapsed(.wormholes),
        }, bottom);
        layOutTabs(wormholes.Hub, text_mod.hubName, writer, fonts, card.header, hub, &card.tabs.values);
        return card;
    }

    /// While Thera and Turnur show and are fetched.
    fn showsWormholeCard(self: *const MapPanelWindow) bool {
        return self.config.map_panel.show_wormholes and self.config.map_panel.live_stats;
    }

    /// Whether the last render listed a running sov timer, whose scores are worth fetching live.
    pub fn listsRunningTimer(self: *const MapPanelWindow, campaigns: *const Campaigns, now_seconds: i64) bool {
        for (self.state.timer_entries[0..self.state.timer_entry_count]) |entry| {
            if (entry.index < campaigns.count and campaigns.campaigns[entry.index].hasStarted(now_seconds)) return true;
        }
        return false;
    }

    /// While a system shown has a sov timer, after ensureTimers.
    fn showsTimerCard(self: *const MapPanelWindow) bool {
        return self.state.timer_entry_count > 0;
    }

    /// Fills timer_entries with the sov timers in the regions or system map shown, none over New Eden; call before the areas are measured.
    fn ensureTimers(self: *MapPanelWindow, scene: Scene) void {
        // Not a peek's, as a shorter list moves the Intel card's rows from under the pointer.
        const home = self.state.homePlace();
        const campaigns = if (home.is_picking_region) null else scene.shownCampaigns(self.config);
        const shown = campaigns orelse {
            self.state.timer_entry_count = 0;
            self.state.timers_signature = null;
            return;
        };
        const stats = scene.stats orelse return;
        var hasher: std.hash.Wyhash = .init(8);
        hasher.update(std.mem.asBytes(&stats.fetched_ms));
        hasher.update(std.mem.asBytes(&stats.campaigns_revision));
        hashSystemsOf(&hasher, &home);
        const signature = hasher.final();
        if (self.state.timers_signature == signature) return;
        self.state.timers_signature = signature;
        const system_map = home.systemMap();
        self.state.timer_entry_count = timer_list.build(shown, home.regions, if (system_map) |*around| around else null, &self.state.timer_entries).len;
    }

    /// The lowest the cards above the sov timer card may reach; its rows get up to half the column.
    fn timerColumnBottom(self: *const MapPanelWindow, areas: look.Areas, fonts: MapFonts) i32 {
        if (!self.showsTimerCard()) return areas.sideBottom();
        const header_height = look.intelHeaderHeight(areas.card_height);
        const row_height = look.listRowHeight(fonts.chrome.name_height);
        const half_rows: usize = @intCast(@max(1, @divTrunc(@divTrunc(areas.sideBottom() - self.columnTop(areas), 2) - header_height, row_height)));
        const row_count: i32 = if (self.isCollapsed(.sov_timers)) 0 else @intCast(@min(self.state.timer_entry_count, half_rows));
        return areas.sideBottom() - header_height - row_count * row_height - look.CARD_GAP;
    }

    /// At the head of the right column, as what was asked for last; it stays until its header closes it.
    fn placeRouteCard(self: *const MapPanelWindow, areas: look.Areas, fonts: MapFonts) ?look.ListCard {
        if (self.state.route_count == 0) return null;
        return .init(areas, .{
            .top = areas.intelTop(),
            .header_height = look.intelHeaderHeight(areas.card_height),
            .row_height = look.listRowHeight(fonts.chrome.name_height),
            .row_count = self.state.route_count,
        }, areas.sideBottom());
    }

    /// Under the route card, down to half the column, keeping the scroll inside the list.
    fn placePinnedCard(self: *MapPanelWindow, areas: look.Areas, fonts: MapFonts) ?look.ListCard {
        if (!self.showsPinnedCard()) return null;
        const top = if (self.state.route_card) |*card| card.box.bottom + look.CARD_GAP else areas.intelTop();
        const bottom = top + @divTrunc(areas.sideBottom() - top, 2);
        const shape: look.CardShape = .{
            .top = top,
            .header_height = look.intelHeaderHeight(areas.card_height),
            .row_height = look.listRowHeight(fonts.chrome.name_height),
            .is_collapsed = true,
        };
        const probe: look.ListCard = .init(areas, shape, bottom);
        self.state.pinned_scroll = @min(self.state.pinned_scroll, probe.maxScroll(self.state.pinned_entry_count));
        var shown = shape;
        shown.row_count = self.state.pinned_entry_count - self.state.pinned_scroll;
        shown.is_collapsed = self.isCollapsed(.pinned);
        return .init(areas, shown, bottom);
    }

    /// While a system is pinned, after ensurePinned.
    fn showsPinnedCard(self: *const MapPanelWindow) bool {
        return self.state.pinned_entry_count > 0;
    }

    /// Fills pinned_entries with the pinned systems; call before the areas are measured.
    fn ensurePinned(self: *MapPanelWindow) void {
        const ids = self.config.map_panel.pinned_system_ids.items;
        const signature = std.hash.Wyhash.hash(9, std.mem.sliceAsBytes(ids));
        if (self.state.pinned_signature == signature) return;
        self.state.pinned_signature = signature;
        self.state.pinned_entry_count = pinned_list.build(ids, &self.state.pinned_entries).len;
    }

    /// Where the right column's other cards start: under the Pinned card or the route card, or at its top.
    fn columnTop(self: *const MapPanelWindow, areas: look.Areas) i32 {
        const card = if (self.state.pinned_card) |*pinned| pinned else if (self.state.route_card) |*route| route else return areas.intelTop();
        return card.box.bottom + look.CARD_GAP;
    }

    /// At the foot of the right column, under the other cards.
    fn placeTimerCard(self: *const MapPanelWindow, areas: look.Areas, fonts: MapFonts) ?look.ListCard {
        if (!self.showsTimerCard()) return null;
        const above = if (self.state.wormhole_card) |*card| card.box else if (self.state.intel_card) |*card| card.box else null;
        const top = if (above) |box| box.bottom + look.CARD_GAP else self.columnTop(areas);
        return .init(areas, .{
            .top = top,
            .header_height = look.intelHeaderHeight(areas.card_height),
            .row_height = look.listRowHeight(fonts.chrome.name_height),
            .row_count = self.state.timer_entry_count,
            .is_collapsed = self.isCollapsed(.sov_timers),
        }, areas.sideBottom());
    }

    /// The newest kills on the map, up to `capacity`, into kill_rows; returns how many.
    fn listKills(self: *MapPanelWindow, scene: Scene, capacity: usize) usize {
        const kills = scene.kills orelse return 0;
        var count: usize = 0;
        for (0..kills.count()) |index| {
            if (count == capacity) break;
            const kill = kills.fromNewest(index);
            if (!self.isOnMap(kill.system)) continue;
            self.state.kill_rows[count] = kill.*;
            count += 1;
        }
        return count;
    }

    pub fn currentAreas(self: *const MapPanelWindow) look.Areas {
        const client_size = self.drawnSize();
        const bounds: Rect = .{ .left = 0, .top = title_bar_mod.HEIGHT, .right = client_size.width, .bottom = client_size.height };
        return .init(bounds, palette.CONTROL_HEIGHT, self.hasSideCard() or self.showsWormholeCard() or self.showsTimerCard() or self.showsPinnedCard() or self.state.route_count > 0);
    }

    /// A new pin's or kill's ripple is playing on the map, or a ping's, which wants frames faster than the tick.
    pub fn hasRipple(self: *const MapPanelWindow, scene: Scene, now_ms: u64) bool {
        if (self.state.ping) |ping| {
            if (look.rippleAt(now_ms -| ping.started_ms) != null) return true;
        }
        for (&scene.pins.pins) |*pin| {
            if (pin.seen_ms == 0 or look.rippleAt(now_ms -| pin.seen_ms) == null) continue;
            if (self.isOnMap(pin.system)) return true;
        }
        const kills = scene.kills orelse return false;
        // Newest first, so the first too old to ripple ends the search.
        for (0..kills.count()) |index| {
            const kill = kills.fromNewest(index);
            if (look.rippleAt(now_ms -| kill.seen_ms) == null) break;
            if (self.isOnMap(kill.system)) return true;
        }
        return false;
    }

    /// While true, the panel should render more often than the tick, so the spread shows as soon as it's ready.
    pub fn isAwaitingSpread(self: *const MapPanelWindow) bool {
        return self.spread_wait_start_ms != null and self.spreads.isWaiting();
    }

    /// Null while there's no wait to show.
    fn spinnerStep(self: *const MapPanelWindow, now_ms: u64) ?usize {
        if (self.state.is_picking_region or !self.spreads.isWaiting()) return null;
        return look.spinnerStepAt(now_ms -| (self.spread_wait_start_ms orelse return null));
    }

    /// Eve Stars sums the picked metric over longer spans than ESI's hour.
    pub fn showsSpans(self: *const MapPanelWindow) bool {
        const map_settings = &self.config.map_panel;
        return self.hasEveStars() and map_settings.live_stats and metric_segments.isSpannedMetric(map_settings.metric);
    }

    pub fn hasEveStars(self: *const MapPanelWindow) bool {
        const settings = self.global orelse return false;
        return settings.hasEveStars();
    }

    /// Empty without global settings.
    pub fn evestarsToken(self: *const MapPanelWindow) []const u8 {
        const settings = self.global orelse return "";
        return settings.evestars_token;
    }

    pub fn menuContext(self: *const MapPanelWindow, destinations: *const Destinations, menu: *const system_menu.Menu) system_menu.Context {
        const system = menu.system;
        var context = system_menu_actions.menuContext(self.config, destinations, self.pilots, self.hasEveStars(), menu);
        context.colors = &self.config.map_panel.colors;
        context.has_timer = self.state.showsTimerAt(system);
        context.has_reach = self.state.reach != null and self.state.rangeView() == null;
        context.is_range_view = self.state.rangeView() != null;
        context.is_jump_tree = self.state.tree != null;
        context.is_pinned = pinned_list.isPinned(self.config.map_panel.pinned_system_ids.items, system);
        return context;
    }

    fn updateMarks(self: *MapPanelWindow, scene: Scene) void {
        const plain_color = self.shownColors().client_color;
        self.state.marks.clear();
        for (scene.clients) |*client| {
            if (scout.isGenericCharacterName(client.character_name)) continue;
            const system = client.system orelse continue;
            const is_added = self.state.marks.add(.{
                .system = system,
                .source_window = client.window,
                .character_name = client.character_name,
                .label = self.config.shownName(client.character_name),
                .color = client.character_color orelse plain_color,
                .is_active = client.window == scene.active_source,
            });
            if (!is_added) break;
        }
    }

    fn followActive(self: *MapPanelWindow) void {
        // Waits for a peek to end, which would undo it.
        if (self.state.peek != null) return;
        // Opened to plan from one system, so switching clients mustn't take it away.
        if (!self.config.map_panel.follow_active or self.state.hasSystemMap()) return;
        const active = self.state.marks.active() orelse return;
        const region = universe.systemInfo(active.system).region;
        if (self.state.followed_region == region) return;
        self.state.followed_region = region;
        if (!self.state.regions.contains(region)) self.state.showRegions(.one(region));
    }

    fn computeRenderSignature(self: *const MapPanelWindow, scene: Scene, now_ms: u64) u64 {
        var hasher: std.hash.Wyhash = .init(0);
        hasher.update(std.mem.asBytes(&self.layoutSignature()));
        panel_look.hashSettings(&hasher, self.config.map_panel);
        // An empty Intel card changes nothing else, so it would wait for the age bucket.
        hasher.update(std.mem.asBytes(&self.isIntelInside()));
        hasher.update(std.mem.asBytes(&self.hasSideCard()));
        if (scene.kills) |kills| hasher.update(std.mem.asBytes(&kills.revision));
        hasher.update(std.mem.asBytes(&self.config.accent_color));
        hasher.update(std.mem.asBytes(&self.config.panel_theme));
        self.state.hash(&hasher);
        hasher.update(std.mem.asBytes(&self.hasEveStars()));
        self.title_bar.hash(&hasher, &self.panel);
        hasher.update(std.mem.asBytes(&scene.destinations.revision));
        // Only an open menu shows ESI's answers.
        if (self.state.menu != null) hasher.update(std.mem.asBytes(&self.pilots.revision));
        hasher.update(std.mem.asBytes(&scene.traffic.revision));
        if (self.spinnerStep(now_ms)) |step| hasher.update(std.mem.asBytes(&step));
        if (scene.stats) |stats| {
            hasher.update(std.mem.asBytes(&stats.fetched_ms));
            hasher.update(std.mem.asBytes(&stats.campaigns_revision));
        }
        hasher.update(std.mem.asBytes(&scene.logo_revision));
        hasher.update(std.mem.asBytes(&scene.pins.revision));
        // Each minute while timers or kills show, for their countdowns, ages and fading.
        if (scene.shownCampaigns(self.config) != null or scene.kills != null) hasher.update(std.mem.asBytes(&@divFloor(scene.now_seconds, std.time.s_per_min)));
        const lifetime_ms = self.config.intel.shrinkMs();
        const halo_scale = look.markerScale(self.state.layout.view.zoom);
        // By whole pixels, so a shrinking halo redraws only when it can show.
        for (&scene.pins.pins) |*pin| {
            if (!pin.isLive(lifetime_ms, now_ms) or !self.isOnMap(pin.system)) continue;
            const halo_radius: i32 = @intFromFloat(paint.intelHaloRadius(&self.config.intel, pin, halo_scale, now_ms));
            hasher.update(std.mem.asBytes(&halo_radius));
            if (look.rippleAt(now_ms -| pin.seen_ms)) |ripple| hashRipple(&hasher, ripple, halo_scale);
        }
        if (self.state.ping) |ping| {
            if (look.rippleAt(now_ms -| ping.started_ms)) |ripple| hashRipple(&hasher, ripple, halo_scale);
        }
        if (scene.kills) |kills| {
            // Newest first, so the first too old to ripple ends the search.
            for (0..kills.count()) |index| {
                const kill = kills.fromNewest(index);
                const ripple = look.rippleAt(now_ms -| kill.seen_ms) orelse break;
                if (self.isOnMap(kill.system)) hashRipple(&hasher, ripple, halo_scale);
            }
        }
        if (self.intel_history) |intel_history| self.hashIntel(&hasher, intel_history);
        const age_bucket = now_ms / AGE_BUCKET_MS;
        hasher.update(std.mem.asBytes(&age_bucket));
        return hasher.final();
    }

    /// What the Intel card depends on.
    fn hashIntel(self: *const MapPanelWindow, hasher: *std.hash.Wyhash, intel_history: *const history.History) void {
        const intel_settings = &self.config.intel_panel;
        hasher.update(std.mem.asBytes(&intel_history.revision));
        panel_look.hashSettings(hasher, intel_settings.*);
        if (!self.isIntelInside()) return;
        const now: ?clock.Ticks = if (intel_settings.show_timestamp) .now() else null;
        var index: usize = 0;
        while (intel_history.entryFromNewest(index)) |entry| : (index += 1) history_rows.hashEntry(hasher, theme_mod.chosen(self.config.panel_theme), entry, &self.config.notifications, now);
    }

    /// What `layout` depends on.
    fn layoutSignature(self: *const MapPanelWindow) u64 {
        var hasher: std.hash.Wyhash = .init(1);
        self.hashShownSystems(&hasher);
        self.hashBorder(&hasher);
        hasher.update(std.mem.asBytes(&self.config.map_panel.compact_maps));
        hasher.update(std.mem.asBytes(&self.config.map_panel.spread_systems));
        hasher.update(std.mem.asBytes(&self.spreads.revision));
        hasher.update(std.mem.asBytes(&self.config.map_panel.show_region_dividers));
        hasher.update(std.mem.asBytes(&self.state.layout.view));
        self.hashAreaAndFonts(&hasher);
        return hasher.final();
    }

    fn hashShownSystems(self: *const MapPanelWindow, hasher: *std.hash.Wyhash) void {
        const shown = self.state.shownPlace();
        hashSystemsOf(hasher, &shown);
    }

    fn hashBorder(self: *const MapPanelWindow, hasher: *std.hash.Wyhash) void {
        const map_settings = &self.config.map_panel;
        hasher.update(std.mem.asBytes(&map_settings.border_jumps));
        hasher.update(std.mem.sliceAsBytes(map_settings.peered_system_ids.items));
    }

    fn hashAreaAndFonts(self: *const MapPanelWindow, hasher: *std.hash.Wyhash) void {
        const area = self.currentAreas().map;
        hasher.update(std.mem.asBytes(&area));
        self.hashFonts(hasher);
    }

    fn hashFonts(self: *const MapPanelWindow, hasher: *std.hash.Wyhash) void {
        const map_settings = &self.config.map_panel;
        // The theme can draw another face than the one set.
        hasher.update(std.mem.asBytes(&self.config.panel_theme));
        hasher.update(map_settings.font_name);
        hasher.update(std.mem.asBytes(&map_settings.font_size));
        hasher.update(std.mem.asBytes(&map_settings.font_weight));
    }

    fn labelFontSignature(self: *const MapPanelWindow) u64 {
        var hasher: std.hash.Wyhash = .init(7);
        self.hashFonts(&hasher);
        return hasher.final();
    }

    /// The label width of the node at `node_index` in `layout`, with its security once zoomed in enough; a sov timer goes on the line below.
    fn labelWidthAt(self: *const MapPanelWindow, node_index: usize, has_timer: bool) i32 {
        const widths = &self.state.label_widths;
        var width = widths.names[node_index];
        if (look.showsSecurityLabel(self.state.layout.view.zoom)) width += look.LABEL_SUFFIX_GAP + widths.securities[node_index];
        return if (has_timer) @max(width, widths.timer) else width;
    }

    /// Only when the systems or fonts change, as a pan or zoom keeps every width; with `writer` holding the label font, after `layout` is built.
    fn measureLabels(self: *MapPanelWindow, writer: *Writer) void {
        var hasher: std.hash.Wyhash = .init(4);
        self.hashShownSystems(&hasher);
        self.hashBorder(&hasher);
        self.hashFonts(&hasher);
        const signature = hasher.final();
        if (self.state.label_widths_signature == signature) return;
        self.state.label_widths_signature = signature;

        const widths = &self.state.label_widths;
        for (self.state.layout.nodes[0..self.state.layout.node_count], 0..) |node, index| {
            widths.names[index] = writer.width(universe.systemName(node.system));
            var buffer: [security.SECURITY_TEXT_MAX]u8 = undefined;
            widths.securities[index] = writer.width(security.securityText(&buffer, universe.systemInfo(node.system).security_tenths));
        }
        for (self.state.layout.exits[0..self.state.layout.exit_count], widths.exits[0..self.state.layout.exit_count]) |exit, *width| {
            width.* = writer.width(text_mod.exitLabel(exit).slice());
        }
        widths.timer = 0;
        for (text_mod.TIMER_TEXT_SAMPLES) |sample| widths.timer = @max(widths.timer, writer.width(sample));
    }

    fn ensureOverview(self: *MapPanelWindow, writer: *Writer, areas: look.Areas, fonts: ?MapFonts) void {
        var hasher: std.hash.Wyhash = .init(3);
        self.hashAreaAndFonts(&hasher);
        const signature = hasher.final();
        if (self.state.overview_signature == signature) return;
        self.state.overview_signature = signature;
        self.state.overview.build(areas.map);

        const loaded = fonts orelse return;
        writer.select(loaded.label_font);
        var widths: [universe.REGION_COUNT]i32 = undefined;
        for (&widths, 0..) |*width, index| width.* = writer.width(universe.regionName(.fromInt(index)));
        self.state.overview.placeLabels(&widths, loaded.label_height);
    }

    fn ensureLayout(self: *MapPanelWindow, areas: look.Areas) void {
        const signature = self.layoutSignature();
        if (self.state.layout_signature == signature) return;
        self.state.layout_signature = signature;
        const map_settings = &self.config.map_panel;
        const map_layout = &self.state.layout;
        map_layout.system_map = self.state.systemMap();
        map_layout.border = borderFromSettings(map_settings);
        const is_spread = map_settings.spread_systems and self.state.regions.count > 1 and map_layout.system_map == null;
        const spread_key: ?u64 = if (is_spread) Layout.spreadKey(&self.state.regions, &map_layout.border) else null;
        // Until its spread is worked out the map shows compact, which is also where the systems start from.
        map_layout.is_compact = map_settings.compact_maps or is_spread;
        map_layout.has_dividers = map_settings.show_region_dividers and !is_spread;
        map_layout.spread = if (spread_key) |key| self.spreads.find(key) else null;
        map_layout.build(self.state.regions, areas.map);
        const wanted_key = if (map_layout.spread == null) spread_key else null;
        if (wanted_key) |key| {
            if (self.spreads.want(self.panel.panelAllocator(), self.store.io, map_layout, key)) |saved| {
                map_layout.spread = saved;
                map_layout.build(self.state.regions, areas.map);
            }
        }
        const is_waiting = is_spread and map_layout.spread == null;
        self.spread_wait_start_ms = if (is_waiting) self.spread_wait_start_ms orelse clock.Ticks.now().ms else null;
        self.state.labels_signature = null;
    }

    /// Call after `layout` is built, as a build can drop them.
    fn ensureBridges(self: *MapPanelWindow, scene: Scene) void {
        const bridges = scene.shownBridges(self.config, self.hasEveStars());
        self.state.layout.setBridges(if (bridges) |shown| shown.slice() else &.{});
    }

    /// Call after `layout` is built, as a build can drop them; sets them only when they change, as setting them drops their names.
    fn ensurePortals(self: *MapPanelWindow, scene: Scene) void {
        const map_layout = &self.state.layout;
        var ends: [layout.MAX_PORTALS]layout.PortalEnd = undefined;
        var end_count: usize = 0;
        if (scene.shownWormholes(self.config)) |connections| {
            for (connections.slice()) |connection| {
                if (end_count == ends.len) break;
                if (map_layout.nodeOf(connection.system) == null) continue;
                ends[end_count] = .{ .system = connection.system, .target = .{ .hub = connection.hub } };
                end_count += 1;
            }
        }
        if (scene.shownBridges(self.config, self.hasEveStars())) |bridges| {
            for (bridges.slice()) |bridge| {
                if (end_count == ends.len) break;
                // One with both ends shown is drawn across the map instead.
                if (map_layout.nodeOf(bridge.from) == null or map_layout.nodeOf(bridge.to) != null) continue;
                ends[end_count] = .{ .system = bridge.from, .target = .{ .system = bridge.to } };
                end_count += 1;
            }
        }
        var hasher: std.hash.Wyhash = .init(6);
        hasher.update(std.mem.asBytes(&self.state.layout_signature));
        for (ends[0..end_count]) |end| {
            hasher.update(std.mem.asBytes(&end.system));
            hasher.update(std.mem.asBytes(&end.target.key()));
        }
        const signature = hasher.final();
        if (self.state.portals_signature == signature) return;
        self.state.portals_signature = signature;
        self.state.layout.setPortals(ends[0..end_count]);
        self.state.labels_signature = null;
    }

    /// After `layout` is built and the cards over it measured, as names keep clear of `covered`; timed names make room for `campaigns`.
    fn ensureLabels(self: *MapPanelWindow, writer: *Writer, areas: look.Areas, fonts: ?MapFonts, covered: []const Rect, campaigns: ?*const Campaigns) void {
        const loaded = fonts orelse return;
        const node_count = self.state.layout.node_count;
        var has_timer: [layout.MAX_NODES]bool = @splat(false);
        if (campaigns) |shown| {
            for (self.state.layout.nodes[0..node_count], has_timer[0..node_count]) |node, *is_timed| is_timed.* = shown.soonestIn(node.system) != null;
        }
        var hasher: std.hash.Wyhash = .init(5);
        hasher.update(std.mem.asBytes(&self.state.layout_signature));
        hasher.update(std.mem.sliceAsBytes(covered));
        hasher.update(std.mem.sliceAsBytes(has_timer[0..node_count]));
        const signature = hasher.final();
        if (self.state.labels_signature == signature) return;
        self.state.labels_signature = signature;

        writer.select(loaded.label_font);
        self.measureLabels(writer);
        var node_widths: [layout.MAX_NODES]i32 = undefined;
        for (node_widths[0..node_count], has_timer[0..node_count], 0..) |*width, is_timed, index| width.* = self.labelWidthAt(index, is_timed);
        var node_shapes: [layout.MAX_NODES]layout.LabelShape = @splat(.{});
        const timer_shape: layout.LabelShape = .{ .line_count = 2, .clearance = look.timerLabelClearance(self.state.layout.view.zoom) };
        for (node_shapes[0..node_count], has_timer[0..node_count]) |*shape, is_timed| {
            if (is_timed) shape.* = timer_shape;
        }
        var portal_widths: [layout.MAX_PORTALS]i32 = undefined;
        for (self.state.layout.portals[0..self.state.layout.portal_count], portal_widths[0..self.state.layout.portal_count]) |portal, *width| width.* = writer.width(text_mod.portalLabel(portal.target));
        var ring_widths: [layout.MAX_RINGS]i32 = undefined;
        const rings = self.state.layout.rings[0..self.state.layout.ring_count];
        for (rings, ring_widths[0..rings.len]) |ring, *width| width.* = writer.width(text_mod.ringLabel(ring).slice());
        writer.select(loaded.title_font);
        var jump_row_widths: [layout.MAX_JUMP_ROWS]i32 = undefined;
        const jump_rows = self.state.layout.jump_rows[0..self.state.layout.jump_row_count];
        for (jump_rows, jump_row_widths[0..jump_rows.len]) |row, *width| width.* = writer.width(text_mod.jumpRowLabel(row).slice());
        const sizes: layout.LabelSizes = .{
            .nodes = &node_widths,
            .node_shapes = node_shapes[0..node_count],
            .exits = &self.state.label_widths.exits,
            .portals = &portal_widths,
            .rings = &ring_widths,
            .jump_rows = &jump_row_widths,
            .jump_row_height = loaded.title_height,
        };
        self.state.layout.placeLabels(areas.body, covered, sizes, loaded.label_height, look.labelClearance(self.state.layout.view.zoom));

        var region_widths: [layout.MAX_GROUPS]i32 = undefined;
        const groups = self.state.layout.groupRegions();
        for (groups, region_widths[0..groups.len]) |region, *width| width.* = writer.width(universe.regionName(region));
        self.state.layout.placeRegionLabels(areas.body, covered, &region_widths, loaded.title_height);
    }

    /// The cards, bars and controls over the map, once this render has measured them; `buffer` holds what's returned.
    fn coveredBoxes(self: *const MapPanelWindow, areas: look.Areas, buffer: *[layout.MAX_COVERED]Rect) []const Rect {
        const chrome = &self.state.chrome;
        const fixed = [_]Rect{ chrome.title, chrome.reset, chrome.metric_bar, chrome.span_bar, chrome.toggle_bar, areas.search_box, areas.mapControlBox(.always_on_top), areas.zoomStack() };
        // The route card, the Pinned card, the Intel card, the wormhole card, the sov timer card and the legends' card come after these.
        comptime std.debug.assert(fixed.len + 6 <= layout.MAX_COVERED);
        @memcpy(buffer[0..fixed.len], &fixed);
        var count: usize = fixed.len;
        if (self.state.route_card) |*card| {
            buffer[count] = card.box;
            count += 1;
        }
        if (self.state.pinned_card) |*card| {
            buffer[count] = card.box;
            count += 1;
        }
        if (self.state.intel_card) |*card| {
            buffer[count] = card.box;
            count += 1;
        }
        if (self.state.wormhole_card) |*card| {
            buffer[count] = card.box;
            count += 1;
        }
        if (self.state.timer_card) |*card| {
            buffer[count] = card.box;
            count += 1;
        }
        if (self.state.legend_card) |*card| {
            buffer[count] = card.box;
            count += 1;
        }
        return buffer[0..count];
    }

    /// Null if a font couldn't be created, which leaves the panel without text.
    fn mapFonts(self: *const MapPanelWindow, writer: *Writer) ?MapFonts {
        const name_font = self.ui_font.font() orelse return null;
        const small_font = self.ui_small_font.font() orelse return null;
        const strong_font = self.ui_strong_font.font() orelse return null;
        const heading_font = self.ui_heading_font.font() orelse return null;
        const label_font = self.label_font.font() orelse return null;
        const title_font = self.title_font.font() orelse return null;
        writer.select(small_font);
        const small_height = writer.lineHeight();
        writer.select(heading_font);
        const heading_height = writer.lineHeight();
        writer.select(title_font);
        const title_height = writer.lineHeight();
        writer.select(name_font);
        const chrome: panel_chrome.Text = .{
            .name_font = name_font,
            .small_font = small_font,
            .name_height = writer.lineHeight(),
            .small_height = small_height,
        };
        writer.select(label_font);
        return .{
            .chrome = chrome,
            .strong_font = strong_font,
            .menu = if (self.state.isPopupOpen()) self.menu_fonts.loadedFonts(writer.theme) else null,
            .heading_font = heading_font,
            .heading_height = heading_height,
            .label_font = label_font,
            .label_height = writer.lineHeight(),
            .title_font = title_font,
            .title_height = title_height,
        };
    }

    fn ensureFonts(self: *MapPanelWindow, theme: *const Theme) !void {
        const map_settings = &self.config.map_panel;
        const intel_settings = &self.config.intel_panel;
        const allocator = self.panel.panelAllocator();
        const fonts = &theme.fonts;
        try panel_chrome.ensureFonts(&self.panel, theme, intel_settings.font_name, intel_settings.font_size, intel_settings.font_weight);
        const map_face = fonts.face(map_settings.font_name);
        try self.label_font.ensure(allocator, "Map Panel labels", map_face, map_settings.font_size, map_settings.font_weight);
        try self.title_font.ensure(allocator, "Map Panel title", map_face, look.TITLE_FONT_SIZE, .bold);
        try panel_chrome.ensureFont(&self.ui_font, allocator, "Map Panel text", fonts.body);
        try panel_chrome.ensureFont(&self.ui_small_font, allocator, "Map Panel small text", fonts.small);
        try panel_chrome.ensureFont(&self.ui_strong_font, allocator, "Map Panel strong text", fonts.strong);
        if (self.state.isPopupOpen()) try self.menu_fonts.ensure(allocator, theme);
        try panel_chrome.ensureFont(&self.ui_heading_font, allocator, "Map Panel heading", fonts.heading);
        try self.title_bar.ensureFont(allocator, theme);
    }

    /// The profile's, with the theme's in place of defaults.
    fn shownColors(self: *const MapPanelWindow) MapColors {
        return theme_mod.chosen(self.config.panel_theme).mapColors(&self.config.map_panel.colors);
    }

    /// Called every tick, and on the window's input and timers; redraws only when the render signature changed.
    pub fn render(self: *MapPanelWindow, scene: Scene) !void {
        const map_settings = &self.config.map_panel;
        self.followSize();
        self.panel.followTopmost(map_settings.always_on_top);
        self.panel.followAboveOverlays(map_settings.above_overlays);
        const theme = theme_mod.chosen(self.config.panel_theme);
        self.panel.followSquareFrame(if (theme.window_radius == 0) theme.colors.border else null);
        try self.ensureFonts(theme);

        self.spreads.pump(self.panel.panelAllocator());
        self.updateMarks(scene);
        self.followActive();
        self.ensureTimers(scene);
        self.ensurePinned();
        self.state.route_count = if (scene.destinations.routes) |*routes| routes.count else 0;
        const now_ms = clock.Ticks.now().ms;
        const signature = self.computeRenderSignature(scene, now_ms);
        if (self.panel.isUnchanged(signature)) return;

        var entry_buffer: [history.CAPACITY]history.Entry = undefined;
        const intel_entries = self.intelEntries(&entry_buffer);
        self.last_frame_us = clock.microsecondsNow();
        const client_size = self.drawnSize();
        const panel_width: i32 = @max(1, client_size.width);
        const panel_height: i32 = @max(1, client_size.height);
        const is_map_only = self.isMapOnly();
        const colors = self.shownColors();
        const bitmap = if (is_map_only) try self.panel.beginFrame(panel_width, panel_height) else try self.panel.beginFrameFilled(panel_width, panel_height, colors.background_color);
        var writer: Writer = .init(bitmap, theme);
        const areas = self.currentAreas();

        const fonts = self.mapFonts(&writer);
        if (self.label_font.font()) |font| self.label_sprites.useFont(font, self.labelFontSignature());
        self.ensureLayout(areas);
        self.ensureBridges(scene);
        self.ensurePortals(scene);
        if (self.state.is_picking_region) self.ensureOverview(&writer, areas, fonts);
        self.updateTitle(scene, now_ms);
        const painter: paint.Painter = .{
            .state = &self.state,
            .config = self.config,
            .colors = &colors,
            .areas = areas,
            .has_eve_stars = self.hasEveStars(),
            .is_map_only = is_map_only,
            .menu = if (self.state.menu) |*menu| .{ .menu = menu, .context = self.menuContext(scene.destinations, menu) } else null,
            .spinner_step = self.spinnerStep(now_ms),
            .label_sprites = &self.label_sprites,
            .mask = &self.mask,
        };
        const prepared = painter.prepare(scene);
        const title = paint.titleText(&self.state);
        if (fonts) |loaded| self.state.chrome = measureChrome(&writer, loaded, areas, .{
            .title = title.slice(),
            .shows_reset = !self.state.isDefaultView(),
            .metric = map_settings.metric,
            .has_span_room = self.hasEveStars() and map_settings.live_stats,
            .shows_spans = self.showsSpans(),
            .legend_width = prepared.legendCardWidth(&writer, loaded.legendFonts()),
        });
        self.state.route_card = if (fonts) |loaded| self.placeRouteCard(areas, loaded) else null;
        self.state.pinned_card = if (fonts) |loaded| self.placePinnedCard(areas, loaded) else null;
        self.state.intel_card = if (fonts) |loaded| self.placeIntelCard(&writer, areas, loaded, intel_entries, scene) else null;
        self.state.wormhole_card = if (fonts) |loaded| self.placeWormholeCard(&writer, areas, loaded, scene) else null;
        self.state.timer_card = if (fonts) |loaded| self.placeTimerCard(areas, loaded) else null;
        self.state.legend_card = if (fonts) |loaded| painter.placeLegendCard(&writer, &prepared, loaded.legendFonts()) else null;
        var covered_buffer: [layout.MAX_COVERED]Rect = undefined;
        const covered = if (is_map_only) &.{} else self.coveredBoxes(areas, &covered_buffer);
        if (self.revealPing(areas, covered, now_ms) or self.revealPeek(areas, covered)) {
            self.ensureLayout(areas);
            self.ensurePortals(scene);
        }
        self.ensureLabels(&writer, areas, fonts, covered, scene.shownCampaigns(self.config));
        self.state.pins = painter.clientPins(&prepared.paint);
        painter.draw(self.panel.panelAllocator(), bitmap, &writer, scene, &prepared, fonts, intel_entries, now_ms, .{ .popup = &self.state.popup, .search_stops = &self.state.search_stops });
        if (!is_map_only) self.drawFrame(bitmap, &writer);

        self.panel.present(map_settings.opacity, signature);
    }

    /// The title bar and the window's edge; last, over any name the map lets overhang its top.
    fn drawFrame(self: *const MapPanelWindow, bitmap: *const OverlayBitmap, writer: *Writer) void {
        self.title_bar.draw(bitmap, writer, &self.panel, self.title.slice());
        // Rounded like the other panels where the OS draws no frame; filling the screen, it stays square.
        if ((!panel_window.HAS_NATIVE_FRAME or self.overlay != null) and !self.fillsScreen()) panel_chrome.finish(bitmap.canvas(), writer.theme);
    }

    /// Pans a new ping out from under the cards, restarting its ripple there; whether the view moved.
    fn revealPing(self: *MapPanelWindow, areas: look.Areas, covered: []const Rect, now_ms: u64) bool {
        const ping = if (self.state.ping) |*active| active else return false;
        if (ping.is_revealed) return false;
        ping.is_revealed = true;
        const node_index = self.state.layout.nodeOf(ping.system) orelse return false;
        const node = self.state.layout.nodes[node_index.toInt()];
        self.state.layout.view = look.revealedView(self.state.layout.view, areas, covered, node.x, node.y) orelse return false;
        ping.started_ms = now_ms;
        return true;
    }

    /// Pans a new peek's system out from under the cards, until the peek ends; whether the view moved.
    fn revealPeek(self: *MapPanelWindow, areas: look.Areas, covered: []const Rect) bool {
        const peek = if (self.state.peek) |*open| open else return false;
        if (peek.is_revealed) return false;
        peek.is_revealed = true;
        const node_index = self.state.layout.nodeOf(peek.system) orelse return false;
        const node = self.state.layout.nodes[node_index.toInt()];
        self.state.movePeek(look.revealedView(self.state.layout.view, areas, covered, node.x, node.y) orelse return false);
        return true;
    }

    fn updateTitle(self: *MapPanelWindow, scene: Scene, now_ms: u64) void {
        var age_buffer: [panel_look.TIME_TEXT_MAX]u8 = undefined;
        const system_map = self.state.systemMap();
        const shown = if (system_map) |*around| text_mod.systemMapTitle(around) else text_mod.regionsTitle(self.state.regions.slice());
        // The regions' own, as the title names only them, or those around the system map's origin.
        const system_count = if (system_map) |*around| around.count() else self.state.layout.border_start;
        const new_title: FixedText = if (scene.stats) |stats|
            .print("{s} - {d} systems - Stats {s}", .{ shown.slice(), system_count, panel_look.relativeTime(&age_buffer, now_ms -| stats.fetched_ms) })
        else
            .print("{s} - {d} systems", .{ shown.slice(), system_count });
        if (std.mem.eql(u8, new_title.slice(), self.title.slice())) return;
        self.title = new_title;
        var title_buffer: [panel_chrome.MAX_TEXT_LENGTH:0]u8 = undefined;
        @memcpy(title_buffer[0..new_title.length], new_title.slice());
        title_buffer[new_title.length] = 0;
        self.panel.setTitle(title_buffer[0..new_title.length :0]);
    }
};

/// At the settings' place and size.
fn initPanel(context: panel_host.Context, class_name: [*:0]const u8, is_click_through: bool) !PanelWindow {
    const map_settings = &context.store.live.map_panel;
    const rect = panel_lifecycle.windowRect(map_settings);
    if (!is_click_through) {
        var panel: PanelWindow = try .initNative(context.allocator, context.instance, class_name, "EVE Map", rect, map_settings.always_on_top);
        panel.setMinimumSize(config_mod.MapPanel.min_width, config_mod.MapPanel.min_height);
        return panel;
    }
    const place = overlayPlace(rect.topLeft());
    const panel: PanelWindow = try .init(context.allocator, context.instance, class_name, "EVE Map", .fromSized(.{ .left = place.x, .top = place.y, .width = rect.width(), .height = rect.height() }), map_settings.always_on_top);
    panel.setClickThrough(true);
    return panel;
}

/// Over the client area of a normal window at `top_left`, which is what the settings hold.
fn overlayPlace(top_left: Point) Point {
    return .{ .x = top_left.x + panel_window.frameInset(top_left), .y = top_left.y };
}

fn settingsSize(map_settings: *const config_mod.MapPanel) Size {
    return .{ .width = map_settings.width, .height = map_settings.height };
}

/// Which systems `place` shows, apart from any past the regions' borders.
fn hashSystemsOf(hasher: *std.hash.Wyhash, place: *const state_mod.Place) void {
    hasher.update(std.mem.sliceAsBytes(place.regions.slice()));
    const system_map = place.systemMap() orelse return;
    system_map.hash(hasher);
}

/// By whole pixels, so a ripple redraws only when it can show.
fn hashRipple(hasher: *std.hash.Wyhash, ripple: look.Ripple, scale: f32) void {
    const ripple_radius: i32 = @intFromFloat(ripple.radius * scale);
    hasher.update(std.mem.asBytes(&ripple_radius));
    hasher.update(std.mem.asBytes(&ripple.alpha));
}

/// Leaves `writer` holding the chrome's name font.
fn measureChrome(writer: *Writer, fonts: MapFonts, areas: look.Areas, shown: ChromeShown) look.Chrome {
    var measured: look.ChromeText = undefined;
    measured.legend_width = shown.legend_width;
    writer.select(fonts.heading_font);
    measured.title_width = writer.width(shown.title);
    measured.title_height = fonts.heading_height;
    measured.shows_reset = shown.shows_reset;
    // The picked segment's font, never the narrower of the two, so picking a segment doesn't resize the bar.
    writer.select(fonts.strong_font);
    for (metric_segments.SEGMENT_ORDER, &measured.metric_widths) |segment, *width| width.* = writer.width(text_mod.metricLabel(metric_segments.shownMetric(segment, shown.metric)));
    measured.span_widths = null;
    measured.shows_spans = shown.shows_spans;
    if (shown.has_span_room) {
        var span_widths: [look.SPAN_ORDER.len]i32 = undefined;
        for (look.SPAN_ORDER, &span_widths) |span, *width| width.* = writer.width(text_mod.spanLabel(span));
        measured.span_widths = span_widths;
    }
    writer.select(fonts.chrome.name_font);
    for (look.TOGGLE_ORDER, &measured.toggle_widths) |toggle, *width| width.* = writer.width(text_mod.toggleLabel(toggle));
    return .init(areas, measured);
}

/// Each of `Tab`'s names in a row across `header`, `selected` in the strong font; leaves `writer` holding the chrome's name font.
fn layOutTabs(comptime Tab: type, comptime name_of: fn (Tab) []const u8, writer: *Writer, fonts: MapFonts, header: Rect, selected: Tab, boxes: []Rect) void {
    var left = header.left + look.INTEL_PADDING_X;
    for (std.enums.values(Tab), boxes) |each, *box| {
        writer.select(if (each == selected) fonts.strong_font else fonts.chrome.name_font);
        const width = writer.width(name_of(each));
        box.* = .fromSized(.{ .left = left, .top = header.top, .width = width, .height = header.height() });
        left += width + look.CARD_TAB_GAP;
    }
    writer.select(fonts.chrome.name_font);
}

fn regionFromSettings(region_id: u32) RegionIndex {
    return universe.findRegionById(region_id) orelse universe.findRegionById(config_mod.MapPanel.default_region_id) orelse .fromInt(0);
}

/// A saved region the map no longer has is left out, and a lost first one becomes The Forge.
fn regionsFromSettings(map_settings: *const config_mod.MapPanel) Regions {
    const ids = savedRegionIds(map_settings);
    var regions: Regions = .one(regionFromSettings(ids[0]));
    for (ids[1..]) |id| {
        const region = universe.findRegionById(id) orelse continue;
        // A duplicate is dropped.
        _ = regions.add(region);
    }
    return regions;
}

/// A peered system the map no longer has is left out.
fn borderFromSettings(map_settings: *const config_mod.MapPanel) layout.Border {
    var border: layout.Border = .{ .jumps = @intCast(std.math.clamp(map_settings.border_jumps, 0, layout.MAX_BORDER_JUMPS)) };
    for (map_settings.peered_system_ids.items) |id| border.addPeered(universe.findSystemById(id) orelse continue);
    return border;
}

fn savedRegionIds(map_settings: *const config_mod.MapPanel) [layout.MAX_REGIONS]u32 {
    comptime std.debug.assert(layout.MAX_REGIONS == 4);
    return .{ map_settings.region_id, map_settings.extra_region_id1, map_settings.extra_region_id2, map_settings.extra_region_id3 };
}

fn showDropped(destinations: *Destinations, dropped: RegionIndex) void {
    destinations.showInfo(.print("Dropped {s}: the map shows {d} regions at most", .{ universe.regionName(dropped), layout.MAX_REGIONS }), clock.Ticks.now().ms);
}

/// Padded with 0 past the regions shown, as the settings save it.
fn regionIds(regions: *const Regions) [layout.MAX_REGIONS]u32 {
    var ids: [layout.MAX_REGIONS]u32 = @splat(0);
    for (regions.slice(), ids[0..regions.count]) |region, *id| id.* = universe.regionId(region);
    return ids;
}

/// In microseconds: one refresh of the screen `panel` is on, or of FALLBACK_REFRESH_HZ where that can't be read.
fn frameIntervalOf(panel: *const PanelWindow) u64 {
    const refresh_hz: u64 = panel.refreshHz() orelse FALLBACK_REFRESH_HZ;
    return std.time.us_per_s / refresh_hz;
}
