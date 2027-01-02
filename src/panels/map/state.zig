//! What the Map Panel shows and what's under the cursor, which its input changes and its painting reads; no I/O.
const std = @import("std");
const geometry = @import("../../util/geometry.zig");
const history_look = @import("../history_look.zig");
const client_pins = @import("client_pins.zig");
const look = @import("look.zig");
const metric_segments = @import("metric_segments.zig");
const marks_mod = @import("marks.zig");
const menu_mod = @import("menu.zig");
const pinned_list = @import("pinned_list.zig");
const search_mod = @import("search.zig");
const timer_list = @import("timer_list.zig");
const wormhole_list = @import("wormhole_list.zig");
const popup_menu = @import("../popup_menu.zig");
const system_menu = @import("../system_menu.zig");
const universe = @import("../../map/universe.zig");
const jump_range = @import("../../map/jump_range.zig");
const jump_tree = @import("../../map/jump_tree.zig");
const layout_mod = @import("../../map/layout.zig");
const system_map = @import("../../map/system_map.zig");
const zkill = @import("../../map/zkill.zig");
const wormholes = @import("../../map/wormholes.zig");
const overview_mod = @import("../../map/overview.zig");
const types = @import("../../config/types.zig");
const panels = @import("../../config/panels.zig");

const ExitIndex = layout_mod.ExitIndex;
const JumpTree = jump_tree.JumpTree;
const Layout = layout_mod.Layout;
const NodeIndex = layout_mod.NodeIndex;
const Point = geometry.Point;
const PortalIndex = layout_mod.PortalIndex;
const Reach = jump_range.Reach;
const Regions = layout_mod.Regions;
const RegionIndex = universe.RegionIndex;
const SystemIndex = universe.SystemIndex;
const SystemMap = system_map.SystemMap;
const TrafficSpan = types.TrafficSpan;
const View = layout_mod.View;

/// What the pointer is over; card and popup rows are indices.
pub const Hover = union(enum) {
    none,
    node: NodeIndex,
    exit: ExitIndex,
    portal: PortalIndex,
    region: RegionIndex,
    title,
    reset,
    metric: metric_segments.MetricSegment,
    span: TrafficSpan,
    toggle: look.Toggle,
    /// A card's part that does nothing, such as a bar's padding, which keeps a click off the map.
    bar,
    intel_header,
    card_tab: look.CardTab,
    intel_row: usize,
    kill_row: usize,
    intel_scrollbar,
    /// The rest of the Intel card, such as a heading over its reports.
    intel_body,
    wormhole_header,
    wormhole_tab: wormholes.Hub,
    wormhole_row: usize,
    timer_header,
    timer_row: usize,
    route_header,
    route_row: usize,
    pinned_header,
    pinned_row: usize,
    legend_header,
    popup_row: usize,
    submenu_row: usize,
    nested_row: usize,
    search_box,
    map_control: look.MapControl,

    pub const Kind = std.meta.Tag(Hover);

    pub fn eql(self: Hover, other: Hover) bool {
        return std.meta.eql(self, other);
    }
};

/// The cards in the right column that a click on the header collapses; the route card closes instead.
pub const Card = enum { intel, wormholes, sov_timers, pinned };

/// A left-button press on empty map, which a drag turns into panning.
pub const MapPan = struct {
    start_x: i32,
    start_y: i32,
    start_view: View,
    has_moved: bool = false,
};

/// A system picked from the search or a card's row, rippled once so it's easy to spot.
pub const Ping = struct {
    system: SystemIndex,
    /// In ms since boot.
    started_ms: u64,
    /// Checked once against the cards, so panning by hand during the ripple isn't undone.
    is_revealed: bool = false,
};

/// What the map shows, for a peek to go back to.
pub const Place = struct {
    regions: Regions,
    view: View,
    is_picking_region: bool,
    is_choosing_regions: bool,
    chosen_regions: ?Regions,
    focus_system: ?SystemIndex,
    reach: ?Reach,
    is_range_view: bool,
    tree: ?JumpTree,

    /// What shows in place of the regions; null while they do.
    pub fn systemMap(self: *const Place) ?SystemMap {
        if (self.tree) |tree| return .{ .tree = tree };
        if (!self.is_range_view) return null;
        return if (self.reach) |reach| .{ .range = reach } else null;
    }
};

/// The system of an intel row the pointer rests on, shown as if the pointer were on the system itself.
pub const Peek = struct {
    system: SystemIndex,
    /// What the map goes back to; null while the peek hasn't moved it.
    covered: ?Place = null,
    /// Checked once against the cards, as a ping is.
    is_revealed: bool = false,
};

/// Labels in the label font, in pixels, by place in the layout's `nodes` and `exits`.
pub const LabelWidths = struct {
    names: [layout_mod.MAX_NODES]i32 = undefined,
    securities: [layout_mod.MAX_NODES]i32 = undefined,
    exits: [layout_mod.MAX_EXITS]i32 = undefined,
    /// The widest a sov timer's text gets under a name.
    timer: i32 = 0,
};

pub const MapState = struct {
    regions: Regions,
    /// The region the active client was last seen in; following acts when it changes, so a region picked by hand stays until then.
    followed_region: ?RegionIndex = null,
    layout: Layout = .{},
    /// What `layout` was built for.
    layout_signature: ?u64 = null,
    /// What `layout`'s names were placed for; null after a build, which drops them.
    labels_signature: ?u64 = null,
    /// What `layout`'s portals were set for.
    portals_signature: ?u64 = null,
    label_widths: LabelWidths = .{},
    /// What `label_widths` were measured for.
    label_widths_signature: ?u64 = null,
    hover: Hover = .none,
    /// The pointer is on the pin over `hover`'s system or region, so its tooltip names who's there.
    is_pin_hovered: bool = false,
    /// Null unless the left button is down on empty map.
    pan: ?MapPan = null,
    /// In ms since boot, of the last wheel notch over the map.
    last_wheel_ms: u64 = 0,
    /// Shows New Eden in place of the map.
    is_picking_region: bool = false,
    /// Set by a Ctrl-click in New Eden, which then closes once Ctrl is let go.
    is_choosing_regions: bool = false,
    /// What New Eden's Ctrl-clicks will show, possibly none; null until the first, and once shown.
    chosen_regions: ?Regions = null,
    /// The cards opened in New Eden, which starts with them all collapsed; means nothing outside it.
    opened_in_new_eden: std.EnumSet(Card) = .empty,
    /// Where the last render put the cards sized to their text, for hit testing.
    chrome: look.Chrome = .{},
    overview: overview_mod.Overview = .{},
    /// What `overview` was built for.
    overview_signature: ?u64 = null,
    /// The selected system, ringed; null for none.
    focus_system: ?SystemIndex = null,
    ping: ?Ping = null,
    /// Null unless the pointer rests on an intel row, here or in the Intel Panel.
    peek: ?Peek = null,
    /// The jump range showing, kept across regions as it reaches past those on screen.
    reach: ?Reach = null,
    /// Draws `reach` as Range View, in place of the regions; means nothing without one.
    is_range_view: bool = false,
    /// What Jump Tree draws in place of the regions; null while it's closed, as Range View closes it too.
    tree: ?JumpTree = null,
    /// Rebuilt each render; borrows from the roster.
    marks: marks_mod.Marks = .{},
    /// Where the last render drew the marks' pins, for hit testing too; their clients' names are only good during a render.
    pins: client_pins.Pins = .{},
    /// The Intel card's rows, from the last render; owned, freed in deinit.
    intel_rows: std.ArrayList(history_look.Row) = .empty,
    /// What the Kills tab lists, newest first, copied so a click finds the kill it showed.
    kill_rows: [look.MAX_INTEL_ROWS]zkill.Kill = undefined,
    /// The side card's tab while both can show.
    card_tab: look.CardTab = .intel,
    /// Where the last render drew the Thera and Turnur card; null while it isn't shown.
    wormhole_card: ?look.ListCard = null,
    /// What that card lists, rebuilt each render.
    wormhole_entries: [wormhole_list.MAX_ENTRIES]wormhole_list.Entry = undefined,
    wormhole_entry_count: usize = 0,
    /// The hub the wormhole card lists.
    wormhole_hub: wormholes.Hub = .thera,
    /// The first entry showing.
    wormhole_scroll: usize = 0,
    /// Where the last render drew the route card; null while no route is shown.
    route_card: ?look.ListCard = null,
    /// How many routes that card lists; set before each render measures the areas, as any route makes the cards' column show.
    route_count: usize = 0,
    /// Where the last render drew the Pinned card; null while nothing is pinned.
    pinned_card: ?look.ListCard = null,
    /// What that card lists, in the order pinned; kept current before the areas are measured, as any pin makes the cards' column show.
    pinned_entries: [pinned_list.MAX_ENTRIES]SystemIndex = undefined,
    pinned_entry_count: usize = 0,
    /// What `pinned_entries` were listed for.
    pinned_signature: ?u64 = null,
    /// The first entry showing.
    pinned_scroll: usize = 0,
    /// Where the last render drew the sov timer card; null while no system shown has a timer.
    timer_card: ?look.ListCard = null,
    /// What that card lists, soonest first.
    timer_entries: [timer_list.MAX_ENTRIES]timer_list.Entry = undefined,
    timer_entry_count: usize = 0,
    /// What `timer_entries` were listed for; null while no timers show.
    timers_signature: ?u64 = null,
    /// Where the last render drew the Intel card, and how far it's scrolled; null while it isn't shown.
    intel_card: ?look.IntelCard = null,
    /// How far down the Intel card's scrollbar thumb a drag holds it; null without one.
    scroll_grip: ?i32 = null,
    /// The reports' at the last render with nobody at the Intel card; one since then sends the card back to its top.
    followed_intel_revision: u32 = 0,
    /// Where the last render drew the legends' card; null while it isn't shown.
    legend_card: ?look.LegendCard = null,
    /// Null while it's closed.
    menu: ?system_menu.Menu = null,
    /// Null while it's closed.
    region_menu: ?menu_mod.RegionMenu = null,
    /// Null while it's closed.
    layers_menu: ?menu_mod.LayersMenu = null,
    /// Null unless the search box is open, which gives it the keyboard.
    search: ?search_mod.Search = null,
    /// From the last render that drew the search open.
    search_stops: search_mod.Stops = .{},
    /// Where the last render drew the menu or search results, for hit testing.
    popup: popup_menu.PopupMenu = .{},

    pub fn deinit(self: *MapState, allocator: std.mem.Allocator) void {
        self.intel_rows.deinit(allocator);
    }

    pub fn isPopupOpen(self: *const MapState) bool {
        return self.menu != null or self.region_menu != null or self.layers_menu != null or self.search != null;
    }

    /// The row under the pointer, if it's a `kind` row.
    pub fn hoveredRow(self: *const MapState, comptime kind: Hover.Kind) ?usize {
        return if (self.hover == kind) @field(self.hover, @tagName(kind)) else null;
    }

    pub fn isHovered(self: *const MapState, comptime kind: Hover.Kind, value: @FieldType(Hover, @tagName(kind))) bool {
        return self.hover == kind and @field(self.hover, @tagName(kind)) == value;
    }

    /// Whether New Eden shows, or is what a peek covers, so a peek doesn't collapse the card it came from.
    pub fn isInNewEden(self: *const MapState) bool {
        if (self.peek) |*peek| {
            if (peek.covered) |*covered| return covered.is_picking_region;
        }
        return self.is_picking_region;
    }

    /// As the settings say, except in New Eden, where each card starts collapsed so it doesn't cover the regions.
    pub fn isCollapsed(self: *const MapState, map_settings: *const panels.MapPanel, card: Card) bool {
        if (self.isInNewEden()) return !self.opened_in_new_eden.contains(card);
        return switch (card) {
            .intel => map_settings.intel_collapsed,
            .wormholes => map_settings.wormholes_collapsed,
            .sov_timers => map_settings.sov_timers_collapsed,
            .pinned => map_settings.pinned_collapsed,
        };
    }

    /// What Range View shows; null while it's closed.
    pub fn rangeView(self: *const MapState) ?*const Reach {
        if (!self.is_range_view) return null;
        return if (self.reach) |*reach| reach else null;
    }

    /// Whether Range View or Jump Tree shows in place of the regions.
    pub fn hasSystemMap(self: *const MapState) bool {
        return self.tree != null or self.rangeView() != null;
    }

    /// As Place.systemMap.
    pub fn systemMap(self: *const MapState) ?SystemMap {
        const shown = self.shownPlace();
        return shown.systemMap();
    }

    pub fn shownPlace(self: *const MapState) Place {
        return .{
            .regions = self.regions,
            .view = self.layout.view,
            .is_picking_region = self.is_picking_region,
            .is_choosing_regions = self.is_choosing_regions,
            .chosen_regions = self.chosen_regions,
            .focus_system = self.focus_system,
            .reach = self.reach,
            .is_range_view = self.is_range_view,
            .tree = self.tree,
        };
    }

    /// What shows, or what a peek has moved the map away from.
    pub fn homePlace(self: *const MapState) Place {
        if (self.peek) |*peek| {
            if (peek.covered) |covered| return covered;
        }
        return self.shownPlace();
    }

    /// Opens the region of `system` unless it `is_on_map`; call with no peek open.
    pub fn startPeek(self: *MapState, system: SystemIndex, is_on_map: bool) void {
        const row_hover = self.hover;
        const covered: ?Place = if (is_on_map and !self.is_picking_region) null else self.shownPlace();
        if (is_on_map) {
            self.is_picking_region = false;
        } else {
            self.showRegions(.one(universe.systemInfo(system).region));
        }
        // showRegions clears it, though the pointer is still on the row.
        if (row_hover == .intel_row) self.hover = row_hover;
        self.is_pin_hovered = false;
        self.peek = .{ .system = system, .covered = covered };
    }

    /// Pans to `view` until the peek ends; does nothing without one.
    pub fn movePeek(self: *MapState, view: View) void {
        const peek = if (self.peek) |*open| open else return;
        if (peek.covered == null) peek.covered = self.shownPlace();
        self.layout.view = view;
    }

    /// Whether the map went back to what the peek covered, which leaves `layout` to be built again.
    pub fn endPeek(self: *MapState) bool {
        const ended = self.peek orelse return false;
        self.peek = null;
        const covered = ended.covered orelse return false;
        self.regions = covered.regions;
        self.layout.view = covered.view;
        self.is_picking_region = covered.is_picking_region;
        self.is_choosing_regions = covered.is_choosing_regions;
        self.chosen_regions = covered.chosen_regions;
        self.focus_system = covered.focus_system;
        self.reach = covered.reach;
        self.is_range_view = covered.is_range_view;
        self.tree = covered.tree;
        // Any other hover is a place on the layout that's going.
        if (self.hover != .intel_row) self.hover = .none;
        return true;
    }

    /// What to light as hovered: a peek's system, which gets no tooltip, else what the pointer is on.
    pub fn shownHover(self: *const MapState) Hover {
        const peek = if (self.peek) |*open| open else return self.hover;
        return .{ .node = self.layout.nodeOf(peek.system) orelse return self.hover };
    }

    pub fn openRangeView(self: *MapState, reach: Reach) void {
        self.leaveSystemMap();
        self.reach = reach;
        self.is_range_view = true;
        self.startSystemMap(reach.origin);
    }

    /// A range marked on the regions stays, marked on the tree.
    pub fn openJumpTree(self: *MapState, tree: JumpTree) void {
        self.leaveSystemMap();
        self.tree = tree;
        self.startSystemMap(tree.origin);
    }

    /// Back to the regions, without Range View's range, which was asked for only as a circle; a range marked on the regions stays.
    pub fn leaveSystemMap(self: *MapState) void {
        if (!self.hasSystemMap()) return;
        if (self.is_range_view) self.reach = null;
        self.is_range_view = false;
        self.tree = null;
        self.layout.view = .{};
        self.hover = .none;
    }

    /// Drops any peek, without going back to what it covered.
    pub fn showRegions(self: *MapState, regions: Regions) void {
        self.peek = null;
        self.leaveSystemMap();
        self.regions = regions;
        self.layout.view = .{};
        self.focus_system = null;
        self.is_picking_region = false;
        self.is_choosing_regions = false;
        self.chosen_regions = null;
        self.hover = .none;
    }

    /// One region at its fit, with no jump range marked.
    pub fn isDefaultView(self: *const MapState) bool {
        return !self.is_picking_region and !self.hasSystemMap() and self.reach == null and self.regions.count == 1 and std.meta.eql(self.layout.view, .{});
    }

    /// The region Reset View goes back to: the active client's while following it, if that's shown, else the first picked.
    pub fn homeRegion(self: *const MapState, is_following: bool) RegionIndex {
        const first = self.regions.items[0];
        if (!is_following) return first;
        const active = self.marks.active() orelse return first;
        const region = universe.systemInfo(active.system).region;
        return if (self.regions.contains(region)) region else first;
    }

    pub fn resetView(self: *MapState, is_following: bool) void {
        self.showRegions(.one(self.homeRegion(is_following)));
        self.reach = null;
    }

    /// The regions New Eden draws a ring around: the Ctrl-clicked ones while choosing, else those shown.
    pub fn ringedRegions(self: *const MapState) *const Regions {
        return if (self.chosen_regions) |*chosen| chosen else &self.regions;
    }

    /// Takes the hover to the row now under `pointer`, as a new report moves the rows under one that stays still.
    pub fn followIntelRows(self: *MapState, pointer: Point) void {
        if (self.hover != .intel_row and self.hover != .kill_row and self.hover != .intel_body) return;
        self.hover = self.intelCardHit(pointer) orelse .none;
    }

    pub fn isIntelScrollbarLit(self: *const MapState) bool {
        return self.scroll_grip != null or self.hover == .intel_scrollbar;
    }

    /// Scrolls `card`, this render's, to where the last one was, except where it now lists something else.
    pub fn keepIntelScroll(self: *MapState, card: *look.IntelCard, intel_revision: u32) void {
        const has_new_report = self.followed_intel_revision != intel_revision;
        const is_in_use = self.isIntelCardInUse();
        if (!is_in_use) self.followed_intel_revision = intel_revision;
        const last = if (self.intel_card) |*shown| shown else return;
        if (card.tab != last.tab or card.placement.hasHeadings() != last.placement.hasHeadings()) return;
        // Back at its top, so a near report is never missed.
        if (card.tab == .intel and has_new_report and !is_in_use) return;
        card.view.scrollTo(last.view.offset);
    }

    /// While a popup is open, only it and the search box can be hit, the popup first as it can lie over the box.
    pub fn hitTest(self: *const MapState, areas: look.Areas, x: i32, y: i32) Hover {
        if (self.isPopupOpen()) {
            if (self.popup.hitAt(x, y)) |hit| return switch (hit) {
                .main => |row_index| .{ .popup_row = row_index },
                .submenu => |row_index| .{ .submenu_row = row_index },
                .nested => |row_index| .{ .nested_row = row_index },
            };
        }
        if (areas.search_box.containsPoint(.{ .x = x, .y = y })) return .search_box;
        if (self.isPopupOpen()) return .none;
        if (self.chrome.title.containsPoint(.{ .x = x, .y = y })) return .title;
        if (self.chrome.reset.containsPoint(.{ .x = x, .y = y })) return .reset;
        if (self.chrome.segmentAt(x, y)) |segment| return .{ .metric = segment };
        if (self.chrome.spanAt(x, y)) |span| return .{ .span = span };
        if (self.chrome.toggleAt(x, y)) |toggle| return .{ .toggle = toggle };
        if (self.chrome.hasBarAt(x, y)) return .bar;
        if (areas.mapControlAt(x, y)) |control| return .{ .map_control = control };
        if (self.route_card) |*card| {
            if (card.header.containsPoint(.{ .x = x, .y = y })) return .route_header;
            if (card.rowAt(x, y)) |row_index| return .{ .route_row = row_index };
            if (card.box.containsPoint(.{ .x = x, .y = y })) return .bar;
        }
        if (self.pinned_card) |*card| {
            if (card.header.containsPoint(.{ .x = x, .y = y })) return .pinned_header;
            if (card.rowAt(x, y)) |row_index| return .{ .pinned_row = row_index };
            if (card.box.containsPoint(.{ .x = x, .y = y })) return .bar;
        }
        if (self.intelCardHit(.{ .x = x, .y = y })) |hit| return hit;
        if (self.wormhole_card) |*card| {
            if (card.tabAt(x, y)) |hub| return .{ .wormhole_tab = hub };
            if (card.header.containsPoint(.{ .x = x, .y = y })) return .wormhole_header;
            if (card.rowAt(x, y)) |row_index| return .{ .wormhole_row = row_index };
            if (card.box.containsPoint(.{ .x = x, .y = y })) return .bar;
        }
        if (self.timer_card) |*card| {
            if (card.header.containsPoint(.{ .x = x, .y = y })) return .timer_header;
            if (card.rowAt(x, y)) |row_index| return .{ .timer_row = row_index };
            if (card.box.containsPoint(.{ .x = x, .y = y })) return .bar;
        }
        if (self.legend_card) |*card| {
            if (card.header.containsPoint(.{ .x = x, .y = y })) return .legend_header;
            if (card.box.containsPoint(.{ .x = x, .y = y })) return .bar;
        }
        if (self.pins.pinAt(x, y)) |pin| {
            const system = pin.place.mark.system;
            if (self.is_picking_region) return .{ .region = universe.systemInfo(system).region };
            if (self.layout.nodeOf(system)) |node| return .{ .node = node };
        }
        if (self.is_picking_region) {
            const region = self.overview.regionAt(x, y) orelse return .none;
            return .{ .region = region };
        }
        // An exit's or portal's name lies over the map, so it beats a system just behind its padding.
        if (self.layout.exitLabelAt(x, y)) |exit| return .{ .exit = exit };
        if (self.layout.portalLabelAt(x, y)) |portal| return .{ .portal = portal };
        if (self.layout.nodeAt(x, y)) |node| return .{ .node = node };
        if (self.layout.exitAt(x, y)) |exit| return .{ .exit = exit };
        if (self.layout.portalAt(x, y)) |portal| return .{ .portal = portal };
        return .none;
    }

    /// Whether `hover`, from hitTest at `x`,`y`, is on the pin there rather than on what it points at.
    pub fn isPinHit(self: *const MapState, hover: Hover, x: i32, y: i32) bool {
        return (hover == .node or hover == .region) and self.pins.pinAt(x, y) != null;
    }

    /// A jump range is showing and doesn't take in `system`; its origin counts as taken in.
    pub fn isOutOfRange(self: *const MapState, system: SystemIndex) bool {
        const reach = if (self.reach) |*shown| shown else return false;
        return !reach.covers(system);
    }

    /// The entry a wormhole card row shows; null past the list.
    pub fn wormholeEntryAt(self: *const MapState, row_index: usize) ?wormhole_list.Entry {
        const index = self.wormhole_scroll + row_index;
        if (index >= self.wormhole_entry_count) return null;
        return self.wormhole_entries[index];
    }

    /// The system a Pinned card row shows; null past the list.
    pub fn pinnedEntryAt(self: *const MapState, row_index: usize) ?SystemIndex {
        const index = self.pinned_scroll + row_index;
        if (index >= self.pinned_entry_count) return null;
        return self.pinned_entries[index];
    }

    /// The entry a sov timer card row shows; null past the list.
    pub fn timerEntryAt(self: *const MapState, row_index: usize) ?timer_list.Entry {
        if (row_index >= self.timer_entry_count) return null;
        return self.timer_entries[row_index];
    }

    /// Whether the sov timer card lists `system`, as it does every timer the map shows.
    pub fn showsTimerAt(self: *const MapState, system: SystemIndex) bool {
        for (self.timer_entries[0..self.timer_entry_count]) |entry| {
            if (entry.system == system) return true;
        }
        return false;
    }

    /// Null with nothing selected.
    pub fn focusNode(self: *const MapState) ?layout_mod.Node {
        const system = self.focus_system orelse return null;
        const index = self.layout.nodeOf(system) orelse return null;
        return self.layout.nodes[index.toInt()];
    }

    /// Has something at it, so its name stands out from the quiet ones.
    pub fn isNoteworthy(self: *const MapState, system: SystemIndex) bool {
        if (self.focus_system == system or self.marks.countAt(system) > 0) return true;
        // Everything in Range View is in range, so there it singles out nothing.
        if (self.rangeView() == null and self.reach != null and !self.isOutOfRange(system)) return true;
        const hover = self.shownHover();
        return hover == .node and self.layout.nodes[hover.node.toInt()].system == system;
    }

    /// What a render shows that the rest of the window's render signature doesn't cover.
    pub fn hash(self: *const MapState, hasher: *std.hash.Wyhash) void {
        hasher.update(std.mem.asBytes(&self.is_picking_region));
        hasher.update(std.mem.sliceAsBytes(self.ringedRegions().slice()));
        std.hash.autoHash(hasher, self.opened_in_new_eden.bits.mask);
        hasher.update(std.mem.asBytes(&self.card_tab));
        if (self.intel_card) |*card| hasher.update(std.mem.asBytes(&card.view.offset));
        hasher.update(std.mem.asBytes(&(self.scroll_grip != null)));
        hasher.update(std.mem.asBytes(&self.wormhole_scroll));
        hasher.update(std.mem.asBytes(&self.wormhole_hub));
        hasher.update(std.mem.sliceAsBytes(self.pinned_entries[0..self.pinned_entry_count]));
        hasher.update(std.mem.asBytes(&self.pinned_scroll));
        std.hash.autoHash(hasher, self.hover);
        hasher.update(std.mem.asBytes(&self.is_pin_hovered));
        if (self.focus_system) |system| hasher.update(std.mem.asBytes(&system));
        hasher.update(std.mem.asBytes(&(self.peek != null)));
        if (self.peek) |*peek| hasher.update(std.mem.asBytes(&peek.system));
        if (self.reach) |*reach| {
            hasher.update(std.mem.asBytes(&reach.origin));
            hasher.update(std.mem.asBytes(&reach.ship));
        }
        hasher.update(std.mem.asBytes(&self.is_range_view));
        if (self.tree) |*tree| {
            hasher.update(std.mem.asBytes(&tree.origin));
            hasher.update(std.mem.asBytes(&tree.jumps));
        }
        hasher.update(std.mem.asBytes(&(self.search != null)));
        if (self.search) |*open| open.hash(hasher);
        if (self.menu) |*menu| menu.hash(hasher);
        hasher.update(std.mem.asBytes(&(self.region_menu != null)));
        if (self.region_menu) |*region_menu| region_menu.hash(hasher);
        hasher.update(std.mem.asBytes(&(self.layers_menu != null)));
        if (self.layers_menu) |*layers_menu| layers_menu.hash(hasher);
        self.marks.hash(hasher);
    }

    fn startSystemMap(self: *MapState, origin: SystemIndex) void {
        self.layout.view = .{};
        self.focus_system = origin;
        self.is_picking_region = false;
        self.hover = .none;
    }

    /// Null off the Intel card.
    fn intelCardHit(self: *const MapState, point: Point) ?Hover {
        const card = if (self.intel_card) |*shown| shown else return null;
        if (card.tabAt(point.x, point.y)) |tab| return .{ .card_tab = tab };
        if (card.header.containsPoint(point)) return .intel_header;
        if (card.view.isOnScrollbar(point)) return .intel_scrollbar;
        if (card.rowAt(point.x, point.y)) |row_index| return if (card.tab == .kills) .{ .kill_row = row_index } else .{ .intel_row = row_index };
        return if (card.box.containsPoint(point)) .intel_body else null;
    }

    fn isIntelCardInUse(self: *const MapState) bool {
        if (self.scroll_grip != null or self.menu != null) return true;
        return self.hover == .intel_row or self.hover == .intel_body or self.hover == .intel_scrollbar or self.hover == .intel_header;
    }
};

const testing = std.testing;
const intel_groups = @import("../intel_groups.zig");

/// A panel with no title bar, its body at the corner.
const TEST_BOUNDS: geometry.Rect = .{ .left = 0, .top = 0, .right = 800, .bottom = 600 };
const TEST_AREAS: look.Areas = .init(TEST_BOUNDS, 30, false);

fn forgeState() MapState {
    var state: MapState = .{ .regions = .one(universe.systemInfo(universe.findSystem("Jita").?).region) };
    state.layout.build(state.regions, TEST_AREAS.map);
    return state;
}

fn jitaNode(state: *const MapState) layout_mod.Node {
    return state.layout.nodes[state.layout.nodeOf(universe.findSystem("Jita").?).?.toInt()];
}

/// As the window does, which lays the map out again after each move.
fn peekAt(state: *MapState, system: SystemIndex) void {
    state.startPeek(system, state.layout.nodeOf(system) != null);
    state.layout.system_map = state.systemMap();
    state.layout.build(state.regions, TEST_AREAS.map);
}

/// Its rows 40 px tall, in the right column with no other card.
fn intelCardOf(areas: look.Areas, row_count: usize) look.IntelCard {
    return .init(areas, .{ .top = areas.intelTop(), .header_height = look.intelHeaderHeight(areas.card_height), .row_height = 40 }, .inOrder(row_count, .{ .row_height = 40 }), areas.sideBottom());
}

/// How far a card with `tab` and `placement` starts once it takes over from the one `state` shows.
fn keptOffset(state: *MapState, tab: look.CardTab, placement: intel_groups.Placement, intel_revision: u32) i32 {
    var card = state.intel_card.?;
    card.tab = tab;
    card.placement = placement;
    card.view.offset = 0;
    state.keepIntelScroll(&card, intel_revision);
    return card.view.offset;
}

test "a system's marker takes the hover" {
    const state = forgeState();
    const jita = jitaNode(&state);
    const hover = state.hitTest(TEST_AREAS, jita.x, jita.y);
    try testing.expectEqual(universe.findSystem("Jita").?, state.layout.nodes[hover.node.toInt()].system);
}

test "a client's pin takes the hover for its system, apart from the system's own marker" {
    var state = forgeState();
    const jita = jitaNode(&state);
    state.pins = .init(&.{.{
        .mark = .{ .system = jita.system, .source_window = .fromInt(1), .character_name = "", .label = "", .color = 0, .is_active = true },
        .client_count = 1,
        .x = jita.x,
        .y = jita.y,
        .reach = 5,
    }}, .{});
    const on_marker = state.hitTest(TEST_AREAS, jita.x, jita.y);
    try testing.expect(!state.isPinHit(on_marker, jita.x, jita.y));
    const head = state.pins.slice()[0].headPoint();
    const on_pin = state.hitTest(TEST_AREAS, head.x, head.y);
    try testing.expect(on_pin.eql(on_marker));
    try testing.expect(state.isPinHit(on_pin, head.x, head.y));
}

test "a map control lies over the map" {
    const state = forgeState();
    const box = TEST_AREAS.mapControlBox(.fit);
    const hover = state.hitTest(TEST_AREAS, box.left + 1, box.top + 1);
    try testing.expect(hover.eql(.{ .map_control = look.MapControl.fit }));
}

test "the bars find their buttons, and their padding keeps a click off the map" {
    var state = forgeState();
    state.chrome = .init(TEST_AREAS, .{ .title_width = 80, .title_height = 20, .shows_reset = true, .metric_widths = @splat(40), .toggle_widths = @splat(50) });
    const kills = state.chrome.metrics.get(.kills);
    try testing.expect(state.hitTest(TEST_AREAS, kills.left, kills.top).eql(.{ .metric = metric_segments.MetricSegment.kills }));
    const follow = state.chrome.toggles.get(.follow);
    try testing.expect(state.hitTest(TEST_AREAS, follow.left, follow.top).eql(.{ .toggle = look.Toggle.follow }));
    const bar = state.chrome.toggle_bar;
    try testing.expectEqual(Hover.Kind.bar, std.meta.activeTag(state.hitTest(TEST_AREAS, bar.left, bar.top)));
    const title = state.chrome.title;
    try testing.expectEqual(Hover.Kind.title, std.meta.activeTag(state.hitTest(TEST_AREAS, title.left, title.top)));
    const reset = state.chrome.reset;
    try testing.expectEqual(Hover.Kind.reset, std.meta.activeTag(state.hitTest(TEST_AREAS, reset.left, reset.top)));
}

test "while a popup is open the map takes no hover, though the search box still does" {
    var state = forgeState();
    state.search = .{};
    const jita = jitaNode(&state);
    try testing.expectEqual(Hover.Kind.none, std.meta.activeTag(state.hitTest(TEST_AREAS, jita.x, jita.y)));
    const box = TEST_AREAS.search_box;
    try testing.expectEqual(Hover.Kind.search_box, std.meta.activeTag(state.hitTest(TEST_AREAS, box.left + 1, box.top + 1)));
}

test "the Intel card's header and rows take the hover, and the rest of it keeps a click off the map" {
    var state = forgeState();
    const areas: look.Areas = .init(TEST_BOUNDS, 30, true);
    const card = intelCardOf(areas, 0);
    state.intel_card = card;
    try testing.expect(state.hitTest(areas, card.header.left, card.header.top).eql(.intel_header));
    try testing.expect(state.hitTest(areas, card.box.left, card.box.bottom - 1).eql(.intel_body));
    state.intel_card = intelCardOf(areas, 2);
    try testing.expect(state.hitTest(areas, card.box.left, card.header.bottom + 40).eql(.{ .intel_row = 1 }));
}

test "a scrolled Intel card's rows and scrollbar take the hover, and the row that moves under the pointer takes it over" {
    var state = forgeState();
    const areas: look.Areas = .init(TEST_BOUNDS, 30, true);
    state.intel_card = intelCardOf(areas, 20);
    const view = &state.intel_card.?.view;
    const pointer: Point = .{ .x = state.intel_card.?.box.left, .y = view.top };
    state.hover = state.hitTest(areas, pointer.x, pointer.y);
    try testing.expect(state.hover.eql(.{ .intel_row = 0 }));
    view.scrollTo(2 * 40);
    state.followIntelRows(pointer);
    try testing.expect(state.hover.eql(.{ .intel_row = 2 }));
    try testing.expect(state.hitTest(areas, view.right - 1, view.top).eql(.intel_scrollbar));
}

test "a new report takes the Intel card back to its top, once the pointer is off it" {
    var state = forgeState();
    state.intel_card = intelCardOf(.init(TEST_BOUNDS, 30, true), 20);
    state.intel_card.?.view.scrollTo(80);
    const placement = state.intel_card.?.placement;
    try testing.expectEqual(80, keptOffset(&state, .intel, placement, 0));
    state.hover = .{ .intel_row = 3 };
    try testing.expectEqual(80, keptOffset(&state, .intel, placement, 1));
    state.hover = .none;
    try testing.expectEqual(0, keptOffset(&state, .intel, placement, 1));
}

test "the Intel card starts at its top on another tab and once its reports are grouped, but intel leaves a list of kills where it was" {
    var state = forgeState();
    state.intel_card = intelCardOf(.init(TEST_BOUNDS, 30, true), 20);
    state.intel_card.?.view.scrollTo(80);
    const placement = state.intel_card.?.placement;
    try testing.expectEqual(0, keptOffset(&state, .kills, placement, 0));
    try testing.expectEqual(0, keptOffset(&state, .intel, .grouped(.initDefault(0, .{ .within_one = 20 }), placement.shape), 0));
    state.intel_card.?.tab = .kills;
    try testing.expectEqual(80, keptOffset(&state, .kills, placement, 1));
}

test "the side card's tabs take the hover before its header, and the Kills tab's rows are kill rows" {
    var state = forgeState();
    const areas: look.Areas = .init(TEST_BOUNDS, 30, true);
    var card = intelCardOf(areas, 2);
    card.tab = .kills;
    card.tabs.set(.kills, .{
        .left = card.header.left + 60,
        .top = card.header.top,
        .right = card.header.left + 100,
        .bottom = card.header.bottom,
    });
    state.intel_card = card;
    try testing.expect(state.hitTest(areas, card.header.left + 61, card.header.top).eql(.{ .card_tab = look.CardTab.kills }));
    try testing.expect(state.hitTest(areas, card.box.left, card.view.top).eql(.{ .kill_row = 0 }));
}

test "the route card's header and rows take the hover, before the Intel card under it" {
    var state = forgeState();
    const areas: look.Areas = .init(TEST_BOUNDS, 30, true);
    const card: look.ListCard = .init(areas, .{
        .top = areas.intelTop(),
        .header_height = look.intelHeaderHeight(areas.card_height),
        .row_height = 20,
        .row_count = 2,
    }, areas.sideBottom());
    state.route_card = card;
    state.intel_card = intelCardOf(areas, 2);
    try testing.expectEqual(Hover.Kind.route_header, std.meta.activeTag(state.hitTest(areas, card.header.left, card.header.top)));
    try testing.expect(state.hitTest(areas, card.rows[1].left, card.rows[1].top).eql(.{ .route_row = 1 }));
}

test "the Pinned card's header and rows take the hover, and a row finds its system past the scroll" {
    var state = forgeState();
    const areas: look.Areas = .init(TEST_BOUNDS, 30, true);
    const card: look.ListCard = .init(areas, .{
        .top = areas.intelTop(),
        .header_height = look.intelHeaderHeight(areas.card_height),
        .row_height = 20,
        .row_count = 2,
    }, areas.sideBottom());
    state.pinned_card = card;
    const amarr = universe.findSystem("Amarr").?;
    state.pinned_entries[0] = universe.findSystem("Jita").?;
    state.pinned_entries[1] = amarr;
    state.pinned_entry_count = 2;
    try testing.expectEqual(Hover.Kind.pinned_header, std.meta.activeTag(state.hitTest(areas, card.header.left, card.header.top)));
    try testing.expect(state.hitTest(areas, card.rows[1].left, card.rows[1].top).eql(.{ .pinned_row = 1 }));
    state.pinned_scroll = 1;
    try testing.expectEqual(amarr, state.pinnedEntryAt(0));
    try testing.expectEqual(null, state.pinnedEntryAt(1));
}

test "the legend card's header takes the hover, and the rest of it keeps a click off the map" {
    var state = forgeState();
    const bars: geometry.Rect = .{ .left = 400, .top = 540, .right = 600, .bottom = 588 };
    const card = look.LegendCard.init(TEST_AREAS, .{ .width = 200, .header_height = 26, .sections_height = 90, .is_collapsed = false }, bars).?;
    state.legend_card = card;
    try testing.expectEqual(Hover.Kind.legend_header, std.meta.activeTag(state.hitTest(TEST_AREAS, card.header.left, card.header.top)));
    try testing.expectEqual(Hover.Kind.bar, std.meta.activeTag(state.hitTest(TEST_AREAS, card.box.left, card.box.bottom - 1)));
}

test "each card is collapsed as saved, except in New Eden, where all are until one is opened there" {
    var state = forgeState();
    const map_settings: panels.MapPanel = .{ .intel_collapsed = false, .wormholes_collapsed = true, .sov_timers_collapsed = false, .pinned_collapsed = true };
    try testing.expect(!state.isCollapsed(&map_settings, .intel));
    try testing.expect(state.isCollapsed(&map_settings, .wormholes));
    try testing.expect(!state.isCollapsed(&map_settings, .sov_timers));
    try testing.expect(state.isCollapsed(&map_settings, .pinned));
    state.is_picking_region = true;
    for (std.enums.values(Card)) |card| try testing.expect(state.isCollapsed(&map_settings, card));
    state.opened_in_new_eden.insert(.wormholes);
    try testing.expect(!state.isCollapsed(&map_settings, .wormholes));
    state.is_picking_region = false;
    try testing.expect(state.isCollapsed(&map_settings, .wormholes));
}

test "a card opened over New Eden stays open while a row in it peeks at another region" {
    var state = forgeState();
    const map_settings: panels.MapPanel = .{ .intel_collapsed = true };
    state.is_picking_region = true;
    state.opened_in_new_eden.insert(.intel);
    peekAt(&state, universe.findSystem("Amarr").?);
    try testing.expect(!state.is_picking_region);
    try testing.expect(!state.isCollapsed(&map_settings, .intel));
    try testing.expect(state.endPeek());
    try testing.expect(!state.isCollapsed(&map_settings, .intel));
}

test "picking a region hits its bubble rather than the map behind" {
    var state = forgeState();
    state.is_picking_region = true;
    state.overview.build(TEST_AREAS.map);
    const region = universe.systemInfo(universe.findSystem("Amarr").?).region;
    const bubble = state.overview.bubbles[region.toInt()];
    try testing.expect(state.hitTest(TEST_AREAS, bubble.x, bubble.y).eql(.{ .region = region }));
}

test "showing other regions drops the selection, the pick and the zoom" {
    var state = forgeState();
    state.focus_system = universe.findSystem("Jita").?;
    state.is_picking_region = true;
    state.layout.view.zoom = 3;
    state.showRegions(.one(universe.systemInfo(universe.findSystem("Amarr").?).region));
    try testing.expectEqual(null, state.focus_system);
    try testing.expect(!state.is_picking_region);
    try testing.expect(state.layout.view.isFitted());
}

test "Range View opens on its middle, and leaving it drops its range and zoom" {
    var state = forgeState();
    const jita = universe.findSystem("Jita").?;
    try testing.expectEqual(null, state.rangeView());
    state.is_picking_region = true;
    state.openRangeView(.measure(jita, .titan));
    try testing.expectEqual(jita, state.rangeView().?.origin);
    try testing.expectEqual(jita, state.focus_system);
    try testing.expect(!state.is_picking_region);
    state.layout.view.zoom = 3;
    state.leaveSystemMap();
    try testing.expectEqual(null, state.rangeView());
    try testing.expectEqual(null, state.reach);
    try testing.expect(state.layout.view.isFitted());
}

test "Jump Tree opens on its origin over a marked range, which stays marked once it's left" {
    var state = forgeState();
    const jita = universe.findSystem("Jita").?;
    state.reach = .measure(jita, .titan);
    state.is_picking_region = true;
    state.openJumpTree(.measure(jita, 2));
    try testing.expect(state.hasSystemMap());
    try testing.expectEqual(2, state.systemMap().?.tree.jumps);
    try testing.expectEqual(jita, state.focus_system);
    try testing.expect(!state.is_picking_region);
    state.layout.view.zoom = 3;
    state.leaveSystemMap();
    try testing.expectEqual(null, state.systemMap());
    try testing.expect(state.reach != null);
    try testing.expect(state.layout.view.isFitted());
}

test "Range View and Jump Tree each close the other" {
    var state = forgeState();
    const jita = universe.findSystem("Jita").?;
    state.openJumpTree(.measure(jita, 2));
    state.openRangeView(.measure(jita, .titan));
    try testing.expectEqual(null, state.tree);
    try testing.expect(state.systemMap().? == .range);
    state.openJumpTree(.measure(jita, 2));
    try testing.expectEqual(null, state.rangeView());
    try testing.expectEqual(null, state.reach);
    try testing.expect(state.systemMap().? == .tree);
}

test "a peek at a system on the map only lights it, leaving the map and its selection as they were" {
    var state = forgeState();
    const jita = universe.findSystem("Jita").?;
    const perimeter = universe.findSystem("Perimeter").?;
    state.focus_system = perimeter;
    state.layout.view.zoom = 3;
    state.hover = .{ .intel_row = 1 };
    peekAt(&state, jita);
    try testing.expectEqual(state.layout.nodeOf(jita).?, state.shownHover().node);
    try testing.expect(state.isNoteworthy(jita));
    try testing.expect(state.hover.eql(.{ .intel_row = 1 }));
    try testing.expectEqual(perimeter, state.focus_system);
    try testing.expectEqual(3, state.layout.view.zoom);
    try testing.expect(!state.endPeek());
    try testing.expect(state.shownHover().eql(.{ .intel_row = 1 }));
}

test "a peek elsewhere opens that region alone, then goes back to several regions, their zoom and selection" {
    var state = forgeState();
    const jita = universe.findSystem("Jita").?;
    const amarr = universe.findSystem("Amarr").?;
    try testing.expect(state.regions.add(universe.systemInfo(universe.findSystem("Rens").?).region));
    const regions = state.regions;
    state.focus_system = jita;
    state.layout.view = .{ .zoom = 3, .pan_x = 5 };
    state.hover = .{ .intel_row = 0 };
    peekAt(&state, amarr);
    try testing.expectEqualSlices(RegionIndex, &.{universe.systemInfo(amarr).region}, state.regions.slice());
    try testing.expect(state.layout.view.isFitted());
    try testing.expectEqual(null, state.focus_system);
    try testing.expectEqual(state.layout.nodeOf(amarr).?, state.shownHover().node);
    try testing.expect(state.hover.eql(.{ .intel_row = 0 }));
    try testing.expectEqualSlices(RegionIndex, regions.slice(), state.homePlace().regions.slice());
    try testing.expect(state.endPeek());
    try testing.expectEqualSlices(RegionIndex, regions.slice(), state.regions.slice());
    try testing.expectEqual(layout_mod.View{ .zoom = 3, .pan_x = 5 }, state.layout.view);
    try testing.expectEqual(jita, state.focus_system);
    try testing.expectEqual(null, state.peek);
}

test "a peek from New Eden, Range View or Jump Tree goes back to it" {
    const jita = universe.findSystem("Jita").?;
    const amarr = universe.findSystem("Amarr").?;
    for ([_]SystemIndex{ jita, amarr }) |system| {
        var state = forgeState();
        state.is_picking_region = true;
        peekAt(&state, system);
        try testing.expect(!state.is_picking_region);
        try testing.expect(state.endPeek());
        try testing.expect(state.is_picking_region);
    }
    const far = universe.findSystem("1DQ1-A").?;
    var ranged = forgeState();
    ranged.openRangeView(.measure(far, .titan));
    peekAt(&ranged, amarr);
    try testing.expectEqual(null, ranged.systemMap());
    try testing.expect(ranged.endPeek());
    try testing.expectEqual(far, ranged.rangeView().?.origin);
    var treed = forgeState();
    treed.openJumpTree(.measure(far, 2));
    peekAt(&treed, amarr);
    try testing.expectEqual(null, treed.systemMap());
    try testing.expect(treed.endPeek());
    try testing.expectEqual(far, treed.systemMap().?.origin());
}

test "a peek that pans to its system pans back, and one replaced by other regions doesn't go back" {
    var state = forgeState();
    peekAt(&state, universe.findSystem("Jita").?);
    state.movePeek(.{ .pan_x = 40 });
    try testing.expectEqual(40, state.layout.view.pan_x);
    try testing.expect(state.endPeek());
    try testing.expect(state.isDefaultView());
    const amarr = universe.findSystem("Amarr").?;
    peekAt(&state, universe.findSystem("Rens").?);
    state.showRegions(.one(universe.systemInfo(amarr).region));
    try testing.expect(!state.endPeek());
    try testing.expect(state.regions.contains(universe.systemInfo(amarr).region));
}

test "picking a region leaves Range View, but keeps a range marked on the regions" {
    var state = forgeState();
    const reach: Reach = .measure(universe.findSystem("Jita").?, .titan);
    state.openRangeView(reach);
    state.showRegions(state.regions);
    try testing.expectEqual(null, state.reach);
    state.reach = reach;
    state.layout.view.zoom = 3;
    state.leaveSystemMap();
    try testing.expectEqual(3, state.layout.view.zoom);
    state.showRegions(state.regions);
    try testing.expect(state.reach != null);
}

test "Reset View goes back to the first region at its fit, from New Eden, Range View, Jump Tree and a marked range alike" {
    var state = forgeState();
    try testing.expect(state.isDefaultView());
    const forge = state.regions.items[0];
    const amarr = universe.findSystem("Amarr").?;
    try testing.expect(state.regions.add(universe.systemInfo(amarr).region));
    try testing.expect(!state.isDefaultView());
    state.resetView(false);
    try testing.expect(state.isDefaultView());
    try testing.expectEqualSlices(RegionIndex, &.{forge}, state.regions.slice());

    state.is_picking_region = true;
    try testing.expect(!state.isDefaultView());
    state.resetView(false);
    try testing.expect(state.isDefaultView());

    state.openRangeView(.measure(amarr, .titan));
    try testing.expect(!state.isDefaultView());
    state.resetView(false);
    try testing.expect(state.isDefaultView());

    state.openJumpTree(.measure(amarr, 2));
    try testing.expect(!state.isDefaultView());
    state.resetView(false);
    try testing.expect(state.isDefaultView());

    state.reach = .measure(amarr, .titan);
    state.layout.view.pan_x = 5;
    state.resetView(false);
    try testing.expect(state.isDefaultView());
}

test "Reset View keeps the followed client's region, if it's shown" {
    var state = forgeState();
    const forge = state.regions.items[0];
    const amarr = universe.findSystem("Amarr").?;
    const domain = universe.systemInfo(amarr).region;
    try testing.expect(state.marks.add(.{ .system = amarr, .source_window = .fromInt(1), .character_name = "", .label = "", .color = 0, .is_active = true }));
    try testing.expectEqual(forge, state.homeRegion(true));
    try testing.expect(state.regions.add(domain));
    try testing.expectEqual(domain, state.homeRegion(true));
    try testing.expectEqual(forge, state.homeRegion(false));
}

test "a system in range stands out among the regions, but not in Range View" {
    var state = forgeState();
    const reach: Reach = .measure(universe.findSystem("1DQ1-A").?, .titan);
    const near = universe.findSystem("8WA-Z6").?;
    state.reach = reach;
    try testing.expect(state.isNoteworthy(near));
    state.openRangeView(reach);
    try testing.expect(!state.isNoteworthy(near));
}

test "showsTimerAt finds only the systems the sov timer card lists" {
    var state = forgeState();
    const jita = universe.findSystem("Jita").?;
    state.timer_entries[0] = .{ .index = 0, .system = jita };
    state.timer_entry_count = 1;
    try testing.expect(state.showsTimerAt(jita));
    try testing.expect(!state.showsTimerAt(universe.findSystem("Amarr").?));
}
