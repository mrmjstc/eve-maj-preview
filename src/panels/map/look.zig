//! The Map Panel's look: its sizes, colours, cards, buttons and map markers, and where its parts sit; no I/O.
const std = @import("std");
const geometry = @import("../../util/geometry.zig");
const types = @import("../../config/types.zig");
const panels = @import("../../config/panels.zig");
const map_colors = @import("../../config/map_colors.zig");
const palette = @import("../../palette.zig");
const intel_groups = @import("../intel_groups.zig");
const popup_look = @import("../popup_look.zig");
const scroll_mod = @import("../scroll.zig");
const segmented = @import("../segmented.zig");
const theme_mod = @import("../theme.zig");
const glyphs = @import("../glyphs.zig");
const client_pins = @import("client_pins.zig");
const metric_segments = @import("metric_segments.zig");
const storms = @import("../../map/storms.zig");
const layout = @import("../../map/layout.zig");
const holder_colors = @import("../../map/holder_colors.zig");
const faction_warfare = @import("../../map/faction_warfare.zig");
const sov_hubs = @import("../../map/sov_hubs.zig");
const wormholes = @import("../../map/wormholes.zig");
const security = @import("../../map/security.zig");
const markers = @import("../../map/markers.zig");
const color = @import("../../util/color.zig");
const pixel_buffer = @import("../../util/pixel_buffer.zig");

const MapColors = map_colors.MapColors;
const Rect = geometry.Rect;
const Faction = faction_warfare.Faction;
const MetricSegment = metric_segments.MetricSegment;
const Placement = intel_groups.Placement;
const Theme = theme_mod.Theme;
const TrafficSpan = types.TrafficSpan;

/// The search box, and the cards under it.
const SIDE_COLUMN_WIDTH: i32 = 210;
/// As wide as the column, so the results don't resize as names come and go.
pub const SEARCH_WIDTH: i32 = SIDE_COLUMN_WIDTH;
pub const SEARCH_RESULTS_GAP: i32 = 4;
/// From the search box's left edge to its text, past the magnifier.
pub const SEARCH_TEXT_INSET: i32 = 30;
/// From the search box's left edge to its magnifier's middle, halfway to its text.
const SEARCH_GLYPH_X: i32 = SEARCH_TEXT_INSET / 2;
pub const TITLE_FONT_SIZE: i32 = 16;
/// Between the window's edges and the cards floating over the map.
pub const CARD_MARGIN: i32 = 12;
/// Between two cards side by side, and below a stack.
pub const CARD_GAP: i32 = 6;
const CARD_BORDER_WIDTH: i32 = 1;
/// The border's share of the pixels across a cut corner's diagonal, from the inside out, as EVE draws its own.
const CUT_EDGE_COVERAGE = [_]u8{ 48, 238, 215, 20 };
const TOGGLE_GAP: i32 = 2;
pub const TOGGLE_PADDING_X: i32 = 10;
/// Room for a toggle's icon, and the gap before its name.
pub const TOGGLE_MARK_ROOM: i32 = 13 + 7;
/// The divider before Follow, with a margin either side.
const TOGGLE_DIVIDER_ROOM: i32 = 5;
/// From a toggle's padding to its mark's middle, about half the mark's 13 px.
const TOGGLE_MARK_X: i32 = 6;
/// How much shorter the divider before Follow is than the bar's inside, at each end.
const TOGGLE_DIVIDER_INSET: i32 = 4;
pub const TITLE_PADDING_X: i32 = 12;
const TITLE_PADDING_TOP: i32 = 7;
const TITLE_PADDING_BOTTOM: i32 = 8;
pub const TITLE_LINE_GAP: i32 = 2;
/// Above and below the rule under a detailed tooltip's title.
pub const TOOLTIP_HEADER_GAP: i32 = 6;
pub const TOOLTIP_ROW_GAP: i32 = 3;
/// After a tooltip's widest label.
pub const TOOLTIP_LABEL_GAP: i32 = 12;
/// Between a tooltip's title and its accent.
pub const TOOLTIP_PART_GAP: i32 = 8;
/// The least room between a tooltip's title and its aside.
pub const TOOLTIP_ASIDE_GAP: i32 = 16;
/// From the title's end to its chevron's middle.
pub const CHEVRON_OFFSET: i32 = 12;
const CHEVRON_SIZE: i32 = 4;
pub const LEGEND_PADDING_X: i32 = 12;
/// Above and below each of the legend card's sections.
pub const LEGEND_PADDING_Y: i32 = 8;
pub const LEGEND_HEADING_GAP: i32 = 4;
pub const LEGEND_ROW_GAP: i32 = 5;
/// Between a row's swatch and name, and a ramp's ends and its colours.
pub const LEGEND_SWATCH_GAP: i32 = 8;
/// The least between a row's name and its value.
pub const LEGEND_VALUE_GAP: i32 = 16;
/// Between a heading's letters, so the small capitals read as a label.
pub const LEGEND_HEADING_SPACING: i32 = 1;
/// From a card's sides to its row dividers and a lit row's edges, as on the dialog's cards.
const ROW_INSET: i32 = 6;
/// The most rows the Intel card shows at once; it scrolls through the rest.
pub const MAX_INTEL_ROWS = 6;
/// The most rows a list card holds, more than the tallest window fits.
pub const MAX_LIST_ROWS = 32;
/// Rows a wheel notch scrolls a list card.
const LIST_SCROLL_STEP = 3;
/// Above and below a list card row's one line.
const LIST_ROW_PADDING_Y: i32 = 4;
/// Taller than a bar, as it heads a card.
const INTEL_HEADER_EXTRA: i32 = 4;
pub const INTEL_PADDING_X: i32 = palette.PADDING_X;
/// What a card header's chevron or cross takes from its right, which its title keeps clear of.
pub const HEADER_GLYPH_ROOM: i32 = CHEVRON_SIZE + @divTrunc(glyphs.SIZE, 2) + INTEL_PADDING_X;
pub const INTEL_PADDING_Y: i32 = 8;
/// The dark edge that lifts a marker off the gates running into it.
const MARKER_RIM: f32 = 1.5;
/// How far the dark edge under a gate's line reaches either side of its middle.
pub const LINE_EDGE_RADIUS: f32 = 1.5;
const LINE_EDGE_ALPHA: u8 = 200;
/// Half the width of a line between regions; wider than a gate's, as it's fainter.
const REGION_DIVIDER_RADIUS: f32 = 0.75;
/// How far from the canvas's edge a line between regions starts to fade, in pixels.
const REGION_DIVIDER_EDGE_FADE: f32 = 80;
/// The dark edge's width either side of an intel pin's ring.
const PIN_EDGE: f32 = 1;
/// Markers grow more slowly than the map, and stop at this.
const MAX_MARKER_SCALE: f32 = 1.8;
/// From a system in jump range to its diamond's points, before the marker scale; clear of a hover's ring.
const RANGE_MARK_SIZE: f32 = 9;
/// From a system with a sov timer to its square's sides, before the marker scale; smaller than the jump range diamond, as a square looks larger.
const TIMER_MARK_SIZE: f32 = 7;
/// Between a sov timer's square and its system's name.
const TIMER_LABEL_GAP = 3;
/// Each corner of an upcoming timer's square.
const TIMER_CORNER_LENGTH: f32 = 3;
/// How far a storm's or incursion's area spreads around its systems and gates, before the marker scale.
const AREA_RADIUS: f32 = 18;
const AREA_ALPHA: u8 = 30;
/// Added over an area, so a storm's core or an incursion's staging system reads stronger.
const AREA_CORE_ALPHA: u8 = 46;
const AREA_RIM_ALPHA: u8 = 170;
const AREA_RIM_THICKNESS = 2;
/// Round a sov timer zone's systems and gates, before the marker scale; wider than an area's, so it encloses them.
const ZONE_RADIUS: f32 = 26;
/// Between a zone's stripes, which set it apart from an area's flat tint.
const ZONE_HATCH_SPACING = 8;
const ZONE_HATCH_WIDTH = 2;
const ZONE_HATCH_ALPHA: u8 = 45;
const ZONE_RUNNING_HATCH_ALPHA: u8 = 75;
/// The zone of the timer hovered, in its card or on the map.
const ZONE_LIT_HATCH_ALPHA: u8 = 120;
const ZONE_RIM_ALPHA: u8 = 150;
const ZONE_RUNNING_RIM_ALPHA: u8 = 210;
const ZONE_LIT_RIM_ALPHA: u8 = 255;
const ZONE_RIM_THICKNESS = 1.5;
/// How far a planned route's band spreads either side of its gates, before the marker scale.
const ROUTE_RADIUS: f32 = 5;
const ROUTE_ALPHA: u8 = 55;
/// The route hovered in the card, or else the fastest, over the others.
const ROUTE_LIT_ALPHA: u8 = 150;
/// How much of a storm's colour its periphery's gates keep, over a plain gate's.
const STORM_PERIPHERY_PERCENT = 45;
const GRID_SPACING: i32 = 36;
/// From this zoom there's room to show a system's security beside its name.
const SECURITY_LABEL_ZOOM: f32 = 1.5;
/// Before what follows a system's name.
pub const LABEL_SUFFIX_GAP: i32 = 4;
pub const LEGEND_RAMP_WIDTH: i32 = 120;
const LEGEND_RAMP_HEIGHT: i32 = 6;
pub const LEGEND_SWATCH_SIZE: i32 = 10;
/// How much of an area swatch's colour tints its fill inside the rim.
const LEGEND_AREA_TINT_PERCENT = 25;
/// The same whatever the map's and clients' colours, so a pin always stands out.
const CLIENT_PIN_COLOR: u32 = 0xFFFFFFFF;
/// Of a client pin's count, hole and edge.
pub const CLIENT_PIN_INK: u32 = 0xFF000000;
/// The dark edge that keeps a client's pin apart from what's under it.
const PIN_OUTLINE: f32 = 1;
/// The hole in the head of a pin over one client, by the head's radius; more show their count.
const PIN_HOLE_SHARE: f32 = 0.36;
/// How much bigger the busiest system's marker is than a quiet one's; kept small so a selected ring stays off its name.
const HEAT_RADIUS_GROWTH: f32 = 1.5;
/// How long a ripple's one ring takes to spread and fade, for a new pin, a kill or a ping.
const RIPPLE_MS: u64 = 600;
/// Before the marker scale; the ring starts inside the new halo and ends well past it.
const RIPPLE_START_RADIUS: f32 = 10;
const RIPPLE_END_RADIUS: f32 = 52;
const RIPPLE_THICKNESS: f32 = 2;
/// How long a wait goes on before its spinner shows, so a short one doesn't flash it.
const SPINNER_DELAY_MS: u64 = 200;
/// How long each of the spinner's dots leads.
const SPINNER_STEP_MS: u64 = 100;
const SPINNER_DOT_COUNT = 8;
const SPINNER_DOT_RADIUS: f32 = 1.5;
/// How much alpha each dot loses to the one ahead of it.
const SPINNER_FADE = 30;
/// Between a spinner and its text.
pub const SPINNER_GAP: i32 = 8;
/// The selected system's ring, and a picked region's in New Eden; heavier than a hover's so they read apart.
pub const FOCUS_RING_THICKNESS: f32 = 2.5;
/// Around the selected system's ring.
pub const FOCUS_OUTLINE_THICKNESS: f32 = 3;
/// From a system to the middle of its kill mark, up and to the right, before the marker scale.
const KILL_MARK_OFFSET: f32 = 8;
/// Half the kill mark's height, before the marker scale.
const KILL_MARK_SIZE: f32 = 3.5;
/// A kill mark's alpha just before it leaves the map, against 255 when new.
const KILL_MIN_ALPHA = 70;
/// Between the tabs' names in the side card's header.
pub const CARD_TAB_GAP: i32 = 14;
/// Dashes along a wormhole's stub, with a gap between each two.
const PORTAL_DASHES = 3;
const PORTAL_RING_RADIUS: f32 = 3;
/// How large the dots of the lines between Jump Tree's rows are.
const ROW_DOT_SIZE = 2;
/// From one of those dots' left edge to the next's.
const ROW_DOT_SPACING = 6;
/// Half the width of the cross over an avoided system.
const AVOID_MARK_SIZE: i32 = 5;

/// Behind the search's selected text; 0xAARRGGBB, not premultiplied.
pub const SEARCH_SELECTION: u32 = 0xFF34507A;
/// Finer than the gates' curves, as an arc can cross the whole map.
const BRIDGE_SAMPLES = 64;
/// From -1.0 up to 1.0, in tenths.
const SECURITY_RAMP_STEPS = 21;
/// The most shades a legend's scale has.
pub const MAX_RAMP_STEPS = SECURITY_RAMP_STEPS;
/// How much of its occupier's colour a warzone system keeps with nothing contested; the rest comes in as it's contested.
const WARFARE_CALM_PERCENT = 35;

const NO_BOX: Rect = .{ .left = 0, .top = 0, .right = 0, .bottom = 0 };

pub const TOGGLE_ORDER = std.enums.values(Toggle);

pub const LAYER_ORDER = std.enums.values(Layer);

/// Beside the metric bar, left to right.
pub const SPAN_ORDER = std.enums.values(TrafficSpan);

/// In the bar along the map's bottom, left to right; Follow sits past a divider, as it moves the map rather than showing more on it.
pub const Toggle = enum { layers, follow };
/// What the Layers menu turns on and off, top to bottom.
pub const Layer = enum { storms, incursions, sov_timers, wormholes, ansiblex, kills, intel, region_dividers };

/// What the side card lists: the Intel Panel's reports, or zKillboard's kills.
pub const CardTab = enum { intel, kills };

/// A ripple's ring at one moment.
pub const Ripple = struct {
    /// Before the marker scale.
    radius: f32,
    alpha: u8,
};

/// How a sov timer's constellation zone is drawn.
pub const Zone = struct {
    /// True once any of its timers has.
    has_started: bool,
    /// Its timer is hovered, in the card or on the map.
    is_lit: bool,
};

/// The zoom controls stack in the bottom right, top to bottom, with the always on top pin alone above them.
pub const MapControl = enum { zoom_in, zoom_out, fit, always_on_top };

/// Where the panel's parts sit, in its client area.
pub const Areas = struct {
    /// The client area below the title bar.
    body: Rect,
    /// What the map fits itself to, clear of the cards along the top and bottom; centred across the panel, so the right column's cards float over it.
    map: Rect,
    search_box: Rect,
    /// The height of a bar, the search box and each map control.
    card_height: i32,
    /// The right column's cards, as wide as the search box they sit under; 0 while none is shown.
    right_column_width: i32,

    /// `bounds` is what the panel draws in; an upside-down one is taken as empty.
    pub fn init(bounds: Rect, card_height: i32, has_right_column: bool) Areas {
        const body: Rect = .{ .left = bounds.left, .top = bounds.top, .right = bounds.right, .bottom = @max(bounds.top, bounds.bottom) };
        const search_box = searchBox(body, card_height);
        const right_column_width = if (has_right_column) body.right - CARD_MARGIN - search_box.left else 0;
        // About as tall as the title card.
        const top = @min(body.bottom, body.top + CARD_MARGIN + card_height + CARD_GAP);
        const left = @min(body.right, body.left + 2 * CARD_MARGIN);
        const map: Rect = .{
            .left = left,
            .top = top,
            .right = @max(left, body.right - 2 * CARD_MARGIN),
            // Above the toggle bar stacked on the metric bar.
            .bottom = @max(top, body.bottom - CARD_MARGIN - 2 * card_height - 2 * CARD_GAP),
        };
        return .{ .body = body, .map = map, .search_box = search_box, .card_height = card_height, .right_column_width = right_column_width };
    }

    /// The title card around a title of this size, before it's narrowed for what shares its row.
    pub fn titleBox(self: Areas, title_width: i32, title_height: i32) Rect {
        return .fromSized(.{
            .left = self.body.left + CARD_MARGIN,
            .top = self.body.top + CARD_MARGIN,
            .width = title_width + CHEVRON_OFFSET + CHEVRON_SIZE + 2 * TITLE_PADDING_X,
            .height = TITLE_PADDING_TOP + title_height + TITLE_PADDING_BOTTOM,
        });
    }

    pub fn mapControlBox(self: Areas, control: MapControl) Rect {
        const right = self.body.right - CARD_MARGIN;
        const size = self.card_height;
        const from_bottom: i32 = switch (control) {
            .fit => 1,
            .zoom_out => 2,
            .zoom_in => 3,
            .always_on_top => 4,
        };
        const gap = if (control == .always_on_top) CARD_GAP else 0;
        const top = self.body.bottom - CARD_MARGIN - from_bottom * size - gap;
        return .{ .left = right - size, .top = top, .right = right, .bottom = top + size };
    }

    /// Below the search box.
    pub fn intelTop(self: Areas) i32 {
        return self.search_box.bottom + CARD_MARGIN;
    }

    /// Where the cards in the right column must end, clear of the map controls.
    pub fn sideBottom(self: Areas) i32 {
        return self.mapControlBox(.always_on_top).top - CARD_GAP;
    }

    pub fn zoomStack(self: Areas) Rect {
        const first = self.mapControlBox(.zoom_in);
        return .{ .left = first.left, .top = first.top, .right = first.right, .bottom = self.mapControlBox(.fit).bottom };
    }

    pub fn mapControlAt(self: Areas, x: i32, y: i32) ?MapControl {
        for (std.enums.values(MapControl)) |control| {
            if (self.mapControlBox(control).containsPoint(.{ .x = x, .y = y })) return control;
        }
        return null;
    }
};

/// What drawing a card's frame needs, from any card with a header.
const CardFrame = struct {
    box: Rect,
    header: Rect,
    /// Borrows from the card; empty for the legends' card, whose rows never light, and the Intel card, which lights its own.
    rows: []const Rect,
    is_collapsed: bool,
};

/// Where a card in the right column starts, and its rows.
pub const CardShape = struct {
    top: i32,
    header_height: i32,
    row_height: i32,
    /// The entries there are to show.
    row_count: usize = 0,
    /// Shows the header alone.
    is_collapsed: bool = false,

    /// Fills `rows` under the header.
    fn layOut(self: CardShape, areas: Areas, rows: []Rect) CardOutline {
        const laid_out = self.outline(areas, @as(i32, @intCast(rows.len)) * self.row_height);
        const header = laid_out.header;
        for (rows, 0..) |*row, index| {
            const row_top = header.bottom + @as(i32, @intCast(index)) * self.row_height;
            row.* = .{ .left = header.left, .top = row_top, .right = header.right, .bottom = row_top + self.row_height };
        }
        return laid_out;
    }

    /// The box keeps one row's room while the list is empty.
    fn outline(self: CardShape, areas: Areas, list_height: i32) CardOutline {
        const right = areas.body.right - CARD_MARGIN;
        const left = right - areas.right_column_width;
        const header: Rect = .{ .left = left, .top = self.top, .right = right, .bottom = self.top + self.header_height };
        const shown_height = if (self.is_collapsed) 0 else @max(self.row_height, list_height);
        return .{
            .header = header,
            .box = .{ .left = left, .top = self.top, .right = right, .bottom = header.bottom + shown_height },
        };
    }
};

const CardOutline = struct {
    box: Rect,
    header: Rect,
};

/// The Intel card, below the search box and clear of the map controls.
pub const IntelCard = struct {
    box: Rect,
    /// Pressing it collapses the card to just this, or opens it again.
    header: Rect,
    /// Its rows are by place in the map state's intel_rows or kill_rows, as `tab` says; none while collapsed.
    placement: Placement,
    /// Which part of the list shows.
    view: scroll_mod.View,
    is_collapsed: bool,
    tab: CardTab = .intel,
    /// Each tab's name in the header while both can show; empty boxes otherwise.
    tabs: std.EnumArray(CardTab, Rect) = .initFill(NO_BOX),

    /// At the top of its list, as tall as the whole rows that end above `bottom`, but always one.
    pub fn init(areas: Areas, shape: CardShape, placement: Placement, bottom: i32) IntelCard {
        const listed: Placement = if (shape.is_collapsed) .empty else placement;
        const list_height = listed.fittedHeight(bottom - shape.top - shape.header_height, MAX_INTEL_ROWS);
        const outline = shape.outline(areas, list_height);
        return .{
            .box = outline.box,
            .header = outline.header,
            .placement = listed,
            .view = .{ .top = outline.header.bottom, .bottom = outline.header.bottom + list_height, .right = outline.box.right, .content_height = listed.bottom },
            .is_collapsed = shape.is_collapsed,
        };
    }

    /// The part of `canvas` the list shows on, inside the card's border, which clips rows that only partly show.
    pub fn listCanvas(self: *const IntelCard, canvas: pixel_buffer.Canvas) pixel_buffer.Canvas {
        return canvas.band(self.view.top, self.view.bottom - CARD_BORDER_WIDTH);
    }

    /// Where a row is on listCanvas; null while it's scrolled away.
    pub fn rowInList(self: *const IntelCard, row_index: usize) ?Rect {
        const row_height = self.placement.shape.row_height;
        const top = self.view.shownTop(self.placement.rowTop(row_index), row_height) orelse return null;
        return .{ .left = self.box.left, .top = top, .right = self.box.right, .bottom = top + row_height };
    }

    pub fn tabAt(self: *const IntelCard, x: i32, y: i32) ?CardTab {
        for (std.enums.values(CardTab), self.tabs.values) |tab, box| {
            if (box.containsPoint(.{ .x = x, .y = y })) return tab;
        }
        return null;
    }

    pub fn hasTabs(self: *const IntelCard) bool {
        return self.tabs.get(.intel).width() > 0;
    }

    /// Null on a heading and off the part of the list that shows.
    pub fn rowAt(self: *const IntelCard, x: i32, y: i32) ?usize {
        if (x < self.box.left or x >= self.box.right) return null;
        return self.placement.rowAt(self.view.contentY(y) orelse return null);
    }

    fn frame(self: *const IntelCard) CardFrame {
        return .{ .box = self.box, .header = self.header, .rows = &.{}, .is_collapsed = self.is_collapsed };
    }
};

/// A list in the right column, clear of the map controls; the pinned systems and Thera and Turnur scroll past what fits.
pub const ListCard = struct {
    box: Rect,
    /// Pressing it collapses the card to just this, or opens it again; on the route card it closes the card.
    header: Rect,
    /// The rows showing, from the list's scroll on; only the first row_count are set.
    rows: [MAX_LIST_ROWS]Rect = @splat(NO_BOX),
    row_count: usize = 0,
    /// How many rows fit, which limits how far the list scrolls.
    visible_count: usize = 0,
    is_collapsed: bool,
    /// Each hub's name in the header; empty boxes on the other cards.
    tabs: std.EnumArray(wormholes.Hub, Rect) = .initFill(NO_BOX),

    /// Shows as many rows as fit above `bottom`, keeping one row's room when the list is empty.
    pub fn init(areas: Areas, shape: CardShape, bottom: i32) ListCard {
        var card: ListCard = .{ .box = undefined, .header = undefined, .is_collapsed = shape.is_collapsed };
        const rows_top = shape.top + shape.header_height;
        const fitting: usize = @intCast(std.math.clamp(@divTrunc(@max(0, bottom - rows_top), shape.row_height), 1, MAX_LIST_ROWS));
        card.visible_count = fitting;
        card.row_count = if (shape.is_collapsed) 0 else @min(shape.row_count, fitting);
        const outline = shape.layOut(areas, card.rows[0..card.row_count]);
        card.box = outline.box;
        card.header = outline.header;
        return card;
    }

    pub fn tabAt(self: *const ListCard, x: i32, y: i32) ?wormholes.Hub {
        for (std.enums.values(wormholes.Hub), self.tabs.values) |hub, box| {
            if (box.containsPoint(.{ .x = x, .y = y })) return hub;
        }
        return null;
    }

    pub fn rowAt(self: *const ListCard, x: i32, y: i32) ?usize {
        for (self.rows[0..self.row_count], 0..) |row, index| {
            if (row.containsPoint(.{ .x = x, .y = y })) return index;
        }
        return null;
    }

    /// The furthest a list of `entry_count` scrolls.
    pub fn maxScroll(self: *const ListCard, entry_count: usize) usize {
        return entry_count -| self.visible_count;
    }

    /// `scroll` moved by `notches`, up for positive, kept inside the list.
    pub fn scrolled(self: *const ListCard, scroll: usize, notches: i32, entry_count: usize) usize {
        const step: i64 = @as(i64, notches) * LIST_SCROLL_STEP;
        const moved = @as(i64, @intCast(scroll)) - step;
        return @intCast(std.math.clamp(moved, 0, @as(i64, @intCast(self.maxScroll(entry_count)))));
    }

    fn frame(self: *const ListCard) CardFrame {
        return .{ .box = self.box, .header = self.header, .rows = self.rows[0..self.row_count], .is_collapsed = self.is_collapsed };
    }
};

/// What the legends' card is sized to, in pixels.
pub const LegendShape = struct {
    /// The same collapsed or open, so collapsing the card doesn't narrow it.
    width: i32,
    header_height: i32,
    /// Every legend's section, under the header.
    sections_height: i32,
    /// Shows the header alone.
    is_collapsed: bool,
};

/// The legends, in the map's bottom left under one header.
pub const LegendCard = struct {
    box: Rect,
    /// Pressing it collapses the card to just this, or opens it again.
    header: Rect,
    is_collapsed: bool,

    /// Above `avoid` where they'd meet; null without room, or once `avoid` takes the bottom left itself.
    pub fn init(areas: Areas, shape: LegendShape, avoid: Rect) ?LegendCard {
        const area = areas.body;
        const left = area.left + CARD_MARGIN;
        // A narrow window's toggle bar takes the corner, and stacking the legends above it would cover the map.
        if (avoid.left <= left) return null;
        const height = shape.header_height + if (shape.is_collapsed) 0 else shape.sections_height;
        var top = area.bottom - CARD_MARGIN - height;
        if (left + shape.width > avoid.left and top + height > avoid.top) top = @min(top, avoid.top - CARD_GAP - height);
        if (top < area.top or left + shape.width > area.right) return null;
        return .{
            .box = .fromSized(.{ .left = left, .top = top, .width = shape.width, .height = height }),
            .header = .fromSized(.{ .left = left, .top = top, .width = shape.width, .height = shape.header_height }),
            .is_collapsed = shape.is_collapsed,
        };
    }

    fn frame(self: *const LegendCard) CardFrame {
        return .{ .box = self.box, .header = self.header, .rows = &.{}, .is_collapsed = self.is_collapsed };
    }
};

/// What the cards sized to their text need measured, in pixels, each in the font it's drawn in.
pub const ChromeText = struct {
    title_width: i32,
    title_height: i32,
    shows_reset: bool = false,
    /// Each segment's shown label.
    metric_widths: [metric_segments.SEGMENT_ORDER.len]i32,
    toggle_widths: [TOGGLE_ORDER.len]i32,
    /// Each span's label; null while no metric could take the span bar, so the bars keep its room as the metric changes.
    span_widths: ?[SPAN_ORDER.len]i32 = null,
    shows_spans: bool = false,
    /// The legends' card, which a centred toggle bar keeps clear of; 0 without one.
    legend_width: i32 = 0,
};

/// Where the cards sized to their text sit; empty until a render measures them.
pub const Chrome = struct {
    title: Rect = NO_BOX,
    /// The Reset View button, right of the title; empty while hidden.
    reset: Rect = NO_BOX,
    metric_bar: Rect = NO_BOX,
    metrics: std.EnumArray(MetricSegment, Rect) = .initFill(NO_BOX),
    toggle_bar: Rect = NO_BOX,
    toggles: std.EnumArray(Toggle, Rect) = .initFill(NO_BOX),
    /// Right of the metric bar; empty while hidden.
    span_bar: Rect = NO_BOX,
    spans: std.EnumArray(TrafficSpan, Rect) = .initFill(NO_BOX),

    /// Both bottom bars centred, or kept left together where centring would meet the legends or crowd the zoom controls.
    pub fn init(areas: Areas, text: ChromeText) Chrome {
        var chrome: Chrome = .{};
        const body = areas.body;
        const left = body.left + CARD_MARGIN;
        const top = body.top + CARD_MARGIN;
        chrome.title = areas.titleBox(text.title_width, text.title_height);
        const title_height = chrome.title.height();
        // The button is square, so as wide as the title is tall.
        const reset_room = if (text.shows_reset) CARD_GAP + title_height else 0;
        chrome.title.right = @max(left, @min(chrome.title.right, areas.search_box.left - CARD_GAP - reset_room));
        if (text.shows_reset) chrome.reset = .fromSized(.{ .left = chrome.title.right + CARD_GAP, .top = top, .width = title_height, .height = title_height });

        var metric_widths: [metric_segments.SEGMENT_ORDER.len]i32 = undefined;
        for (&metric_widths, text.metric_widths) |*width, text_width| width.* = segmented.buttonWidth(text_width);
        var span_widths: [SPAN_ORDER.len]i32 = @splat(0);
        if (text.span_widths) |widths| {
            for (&span_widths, widths) |*width, text_width| width.* = segmented.buttonWidth(text_width);
        }
        const span_room = if (text.span_widths != null) CARD_GAP + segmented.barWidth(&span_widths, segmented.GAP, 0) else 0;
        const metric_width = segmented.barWidth(&metric_widths, segmented.GAP, 0);
        var toggle_widths: [TOGGLE_ORDER.len]i32 = undefined;
        for (&toggle_widths, text.toggle_widths) |*width, text_width| width.* = text_width + TOGGLE_MARK_ROOM + 2 * TOGGLE_PADDING_X;
        const toggle_width = segmented.barWidth(&toggle_widths, TOGGLE_GAP, TOGGLE_DIVIDER_ROOM);

        // Centred alone, the span bar hanging off its right, so showing it moves neither bar.
        const metric_centered = body.left + @divTrunc(body.width() - metric_width, 2);
        const toggle_centered = body.left + @divTrunc(body.width() - toggle_width, 2);
        const legend_right = if (text.legend_width > 0) left + text.legend_width + CARD_GAP else left;
        // Moved left rather than pushing the legends up a row; a control's width stays free before the zoom controls, as bars close to them look misplaced.
        const right_limit = areas.zoomStack().left - CARD_GAP - areas.card_height;
        const is_centered = @min(metric_centered, toggle_centered) >= legend_right and @max(metric_centered + metric_width + span_room, toggle_centered + toggle_width) <= right_limit;
        const metric_left = if (is_centered) metric_centered else left;
        const toggle_left = if (is_centered) toggle_centered else left;

        const metric_bottom = body.bottom - CARD_MARGIN;
        chrome.metric_bar = .{
            .left = metric_left,
            .top = metric_bottom - areas.card_height,
            .right = metric_left + metric_width,
            .bottom = metric_bottom,
        };
        segmented.placeButtons(chrome.metric_bar, &metric_widths, segmented.GAP, null, 0, &chrome.metrics.values);
        if (span_room > 0 and text.shows_spans) {
            const span_left = chrome.metric_bar.right + CARD_GAP;
            chrome.span_bar = .{
                .left = span_left,
                .top = chrome.metric_bar.top,
                .right = chrome.metric_bar.right + span_room,
                .bottom = metric_bottom,
            };
            segmented.placeButtons(chrome.span_bar, &span_widths, segmented.GAP, null, 0, &chrome.spans.values);
        }
        const toggle_bottom = chrome.metric_bar.top - CARD_GAP;
        chrome.toggle_bar = .{
            .left = toggle_left,
            .top = toggle_bottom - areas.card_height,
            .right = toggle_left + toggle_width,
            .bottom = toggle_bottom,
        };
        segmented.placeButtons(chrome.toggle_bar, &toggle_widths, TOGGLE_GAP, @backingInt(Toggle.follow), TOGGLE_DIVIDER_ROOM, &chrome.toggles.values);
        return chrome;
    }

    /// Around both bars along the bottom, which the legends keep clear of.
    pub fn bottomBars(self: *const Chrome) Rect {
        return .{
            .left = @min(self.metric_bar.left, self.toggle_bar.left),
            .top = self.toggle_bar.top,
            .right = @max(@max(self.metric_bar.right, self.span_bar.right), self.toggle_bar.right),
            .bottom = self.metric_bar.bottom,
        };
    }

    pub fn spanAt(self: *const Chrome, x: i32, y: i32) ?TrafficSpan {
        for (SPAN_ORDER, self.spans.values) |span, box| {
            if (box.containsPoint(.{ .x = x, .y = y })) return span;
        }
        return null;
    }

    pub fn segmentAt(self: *const Chrome, x: i32, y: i32) ?MetricSegment {
        for (metric_segments.SEGMENT_ORDER, self.metrics.values) |segment, box| {
            if (box.containsPoint(.{ .x = x, .y = y })) return segment;
        }
        return null;
    }

    pub fn toggleAt(self: *const Chrome, x: i32, y: i32) ?Toggle {
        for (TOGGLE_ORDER, self.toggles.values) |toggle, box| {
            if (box.containsPoint(.{ .x = x, .y = y })) return toggle;
        }
        return null;
    }

    /// Over a bar's padding, which takes clicks so they don't fall through to the map.
    pub fn hasBarAt(self: *const Chrome, x: i32, y: i32) bool {
        return self.metric_bar.containsPoint(.{ .x = x, .y = y }) or self.span_bar.containsPoint(.{ .x = x, .y = y }) or self.toggle_bar.containsPoint(.{ .x = x, .y = y });
    }

    /// Halfway between Follow and the toggle before it.
    pub fn toggleDividerX(self: *const Chrome) i32 {
        return @divTrunc(self.toggles.get(.layers).right + self.toggles.get(.follow).left, 2);
    }
};

pub fn intelHeaderHeight(card_height: i32) i32 {
    return card_height + INTEL_HEADER_EXTRA;
}

/// Two lines, the system over the message.
pub fn intelRowHeight(line_height: i32) i32 {
    return 2 * INTEL_PADDING_Y + 2 * line_height + TITLE_LINE_GAP;
}

/// The card, its header's chevron, and dividers under the header and between rows, set in like the dialog's; a hovered row or header lit.
pub fn drawIntelCard(canvas: pixel_buffer.Canvas, theme: *const Theme, card: *const IntelCard, hovered_row: ?usize, is_header_hovered: bool) void {
    drawCardFrame(canvas, theme, card.frame(), null, is_header_hovered);
    const list_canvas = card.listCanvas(canvas);
    const inner_left = card.box.left + ROW_INSET;
    const inner_right = card.box.right - ROW_INSET;
    for (0..card.placement.row_count) |index| {
        const row = card.rowInList(index) orelse continue;
        if (hovered_row == index) segmented.fillButton(list_canvas, theme, rowHighlight(row, inner_left, inner_right), theme.segments.hover);
        if (card.placement.hasRowBelow(index)) drawDivider(list_canvas, theme, inner_left, inner_right, row.bottom - 1);
    }
    drawChevron(canvas, theme, card.header.right - INTEL_PADDING_X - CHEVRON_SIZE, card.header.center().y, !card.is_collapsed);
}

pub fn listRowHeight(line_height: i32) i32 {
    return line_height + 2 * LIST_ROW_PADDING_Y;
}

/// The top of a line `height` tall, centred in `box`.
pub fn centeredTop(box: Rect, height: i32) i32 {
    return box.top + @divTrunc(box.height() - height, 2);
}

/// The card, its header's chevron and the divider under the header; a hovered row or header lit.
pub fn drawListCard(canvas: pixel_buffer.Canvas, theme: *const Theme, card: *const ListCard, hovered_row: ?usize, is_header_hovered: bool) void {
    drawCardFrame(canvas, theme, card.frame(), hovered_row, is_header_hovered);
    drawChevron(canvas, theme, card.header.right - INTEL_PADDING_X - CHEVRON_SIZE, card.header.center().y, !card.is_collapsed);
}

/// The card, its header's chevron and the divider under the header; a hovered header lit.
pub fn drawLegendCard(canvas: pixel_buffer.Canvas, theme: *const Theme, card: *const LegendCard, is_header_hovered: bool) void {
    drawCardFrame(canvas, theme, card.frame(), null, is_header_hovered);
    drawChevron(canvas, theme, card.header.right - INTEL_PADDING_X - CHEVRON_SIZE, card.header.center().y, !card.is_collapsed);
}

/// A list card whose header closes it, with a cross where the others have their chevron.
pub fn drawClosableCard(canvas: pixel_buffer.Canvas, theme: *const Theme, card: *const ListCard, hovered_row: ?usize, is_header_hovered: bool) void {
    drawCardFrame(canvas, theme, card.frame(), hovered_row, is_header_hovered);
    drawGlyphAt(canvas, theme.glyphs.dismiss, card.header.right - INTEL_PADDING_X - CHEVRON_SIZE, card.header.center().y, if (is_header_hovered) theme.segments.text else theme.colors.muted);
}

pub fn isLayerShown(map_settings: *const panels.MapPanel, layer: Layer) bool {
    return switch (layer) {
        .storms => map_settings.show_storms,
        .incursions => map_settings.show_incursions,
        .sov_timers => map_settings.show_sov_timers,
        .wormholes => map_settings.show_wormholes,
        .ansiblex => map_settings.show_ansiblex,
        .kills => map_settings.show_kills,
        .intel => map_settings.show_intel,
        .region_dividers => map_settings.show_region_dividers,
    };
}

pub fn stormColor(colors: *const MapColors, kind: storms.Kind) u32 {
    return switch (kind) {
        .electric => colors.electric_storm_color,
        .exotic => colors.exotic_storm_color,
        .gamma => colors.gamma_storm_color,
        .plasma => colors.plasma_storm_color,
    };
}

pub fn stormEdgeColor(colors: *const MapColors, mark: storms.EdgeMark) u32 {
    const shade = stormColor(colors, mark.kind);
    return if (mark.is_core) shade else color.mix(shade, colors.local_gate_color, STORM_PERIPHERY_PERCENT);
}

/// Its occupier's colour, the stronger the further it's contested; quiet outside a warzone.
pub fn warfareColor(colors: *const MapColors, system: faction_warfare.System) u32 {
    const shade = factionColorOf(system.occupier orelse return colors.quiet_color);
    return color.mix(shade, colors.quiet_color, warfarePercent(system.contested_percent));
}

pub fn factionColorOf(faction: Faction) u32 {
    return holder_colors.factionColor(@backingInt(faction)) orelse palette.MUTED;
}

/// How much bigger a zoom makes a marker.
pub fn markerScale(zoom: f32) f32 {
    return @min(MAX_MARKER_SCALE, @sqrt(zoom));
}

/// How far a system's name sits from it, moving out as the marker grows so selecting a system never needs to move it.
pub fn labelClearance(zoom: f32) i32 {
    return layout.NODE_CLEARANCE + @as(i32, @intFromFloat(@ceil(markers.NODE_RADIUS * (markerScale(zoom) - 1))));
}

/// From a system with a sov timer to where its name may start, past the timer's square.
pub fn timerLabelClearance(zoom: f32) i32 {
    return @as(i32, @intFromFloat(@ceil(TIMER_MARK_SIZE * markerScale(zoom)))) + TIMER_LABEL_GAP;
}

pub fn showsSecurityLabel(zoom: f32) bool {
    return zoom >= SECURITY_LABEL_ZOOM;
}

/// The dark gap makes crossing gates read as passing behind.
pub fn drawMarker(canvas: pixel_buffer.Canvas, x: i32, y: i32, radius: f32, marker_color: u32, rim_color: u32) void {
    pixel_buffer.fillCircle(canvas, x, y, radius + MARKER_RIM, rim_color);
    pixel_buffer.fillCircle(canvas, x, y, radius, marker_color);
}

/// A diamond, to tell it from the map's round marks; drawn twice over, one pixel in, as a single line is too thin to find.
pub fn drawRangeMark(canvas: pixel_buffer.Canvas, x: i32, y: i32, scale: f32, mark_color: u32) void {
    const size: i32 = @intFromFloat(RANGE_MARK_SIZE * scale);
    for ([_]i32{ size, size - 1 }) |reach| {
        pixel_buffer.drawLine(canvas, x - reach, y, x, y - reach, mark_color);
        pixel_buffer.drawLine(canvas, x, y - reach, x + reach, y, mark_color);
        pixel_buffer.drawLine(canvas, x + reach, y, x, y + reach, mark_color);
        pixel_buffer.drawLine(canvas, x, y + reach, x - reach, y, mark_color);
    }
}

pub fn areaRadius(scale: f32) f32 {
    return AREA_RADIUS * scale;
}

pub fn routeRadius(scale: f32) f32 {
    return ROUTE_RADIUS * scale;
}

pub fn drawRoute(canvas: pixel_buffer.Canvas, mask: *const pixel_buffer.Mask, is_lit: bool, route_color: u32) void {
    pixel_buffer.fillMask(canvas, mask, color.withAlpha(route_color, if (is_lit) ROUTE_LIT_ALPHA else ROUTE_ALPHA));
}

/// Drawn under the gates' lines when the map has no background, so they show over a bright view; `mask` holds them LINE_EDGE_RADIUS wide.
pub fn drawLineEdges(canvas: pixel_buffer.Canvas, mask: *const pixel_buffer.Mask, edge_color: u32) void {
    pixel_buffer.fillMask(canvas, mask, color.withAlpha(edge_color, LINE_EDGE_ALPHA));
}

/// Under an intel pin's ring at `radius`, as drawLineEdges is under a line.
pub fn drawPinEdge(canvas: pixel_buffer.Canvas, x: i32, y: i32, radius: f32, edge_color: u32) void {
    pixel_buffer.drawRing(canvas, x, y, radius + PIN_EDGE, markers.RING_THICKNESS + 2 * PIN_EDGE, color.withAlpha(edge_color, LINE_EDGE_ALPHA));
}

/// A flat tint with a hard rim, so a storm or incursion reads as one front rather than as Sov's soft patches.
pub fn drawArea(canvas: pixel_buffer.Canvas, mask: *const pixel_buffer.Mask, shade: u32) void {
    pixel_buffer.fillMask(canvas, mask, color.withAlpha(shade, AREA_ALPHA));
    pixel_buffer.outlineMask(canvas, mask, AREA_RIM_THICKNESS, color.withAlpha(shade, AREA_RIM_ALPHA));
}

pub fn drawAreaCore(canvas: pixel_buffer.Canvas, mask: *const pixel_buffer.Mask, shade: u32) void {
    pixel_buffer.fillMask(canvas, mask, color.withAlpha(shade, AREA_CORE_ALPHA));
}

pub fn zoneRadius(scale: f32) f32 {
    return ZONE_RADIUS * scale;
}

/// Striped inside a solid rim; `origin` is where the map's pan puts its corner, so the stripes move with it.
pub fn drawZone(canvas: pixel_buffer.Canvas, mask: *const pixel_buffer.Mask, zone: Zone, origin: geometry.Point, zone_color: u32) void {
    const hatch_alpha = if (zone.is_lit) ZONE_LIT_HATCH_ALPHA else if (zone.has_started) ZONE_RUNNING_HATCH_ALPHA else ZONE_HATCH_ALPHA;
    const rim_alpha = if (zone.is_lit) ZONE_LIT_RIM_ALPHA else if (zone.has_started) ZONE_RUNNING_RIM_ALPHA else ZONE_RIM_ALPHA;
    pixel_buffer.hatchMask(canvas, mask, ZONE_HATCH_SPACING, ZONE_HATCH_WIDTH, origin, color.withAlpha(zone_color, hatch_alpha));
    pixel_buffer.outlineMask(canvas, mask, ZONE_RIM_THICKNESS, color.withAlpha(zone_color, rim_alpha));
}

/// Dots that move with the map, so a drag shows even over an empty stretch.
pub fn drawGrid(canvas: pixel_buffer.Canvas, area: Rect, view: layout.View, dot_color: u32) void {
    const start_x = area.left + @mod(@as(i32, @intFromFloat(view.pan_x)), GRID_SPACING);
    const start_y = area.top + @mod(@as(i32, @intFromFloat(view.pan_y)), GRID_SPACING);
    var y = start_y;
    while (y < area.bottom) : (y += GRID_SPACING) {
        var x = start_x;
        while (x < area.right) : (x += GRID_SPACING) {
            pixel_buffer.fillBox(canvas, .fromSized(.{ .left = x, .top = y, .width = 1, .height = 1 }), dot_color);
        }
    }
}

/// Behind the selected system's marker.
pub fn drawFocusMark(canvas: pixel_buffer.Canvas, x: i32, y: i32, radius: f32, disc_color: u32) void {
    pixel_buffer.fillCircle(canvas, x, y, radius, disc_color);
}

/// A one-pixel line across a card at `y`, between its rows or under a heading.
pub fn drawDivider(canvas: pixel_buffer.Canvas, theme: *const Theme, left: i32, right: i32, y: i32) void {
    pixel_buffer.fillBox(canvas, .{ .left = left, .top = y, .right = right, .bottom = y + 1 }, theme.controls.divider);
}

/// The title, like the dialog's profile menu button; `accent` is set while it's hovered or New Eden is open.
pub fn drawTitleCard(canvas: pixel_buffer.Canvas, theme: *const Theme, box: Rect, accent: ?u32) void {
    drawCutControl(canvas, theme, box, theme.controls.fill, accent orelse theme.controls.border);
}

/// The search box, like the dialog's text fields; `accent` is set while it's hovered or has the keyboard.
pub fn drawSearchCard(canvas: pixel_buffer.Canvas, theme: *const Theme, box: Rect, is_open: bool, accent: ?u32) void {
    popup_look.drawBorderedBox(canvas, box, theme.radius, theme.controls.fill, accent orelse theme.controls.field_border);
    const y = box.center().y;
    drawGlyphAt(canvas, .search, box.left + SEARCH_GLYPH_X, y, if (is_open) theme.segments.text else theme.colors.muted);
}

/// The always on top pin, like the dialog's icon buttons; `on_accent` is set while it's on and `hover_accent` while it's hovered.
pub fn drawPinButton(canvas: pixel_buffer.Canvas, theme: *const Theme, box: Rect, on_accent: ?u32, hover_accent: ?u32) void {
    drawIconButton(canvas, theme, box, hover_accent);
    drawMapControlGlyph(canvas, theme, box, .always_on_top, on_accent orelse theme.colors.muted);
}

/// Reset View, beside the title; `accent` is set while it's hovered.
pub fn drawResetButton(canvas: pixel_buffer.Canvas, theme: *const Theme, box: Rect, accent: ?u32) void {
    drawIconButton(canvas, theme, box, accent);
    const center = box.center();
    drawGlyphAt(canvas, .reset, center.x, center.y, theme.controls.button_glyph);
}

/// Layers gets two stacked sheets, lit while its menu is open; Follow a crosshair in the active client's colour, grey while it's off.
pub fn drawToggleMark(canvas: pixel_buffer.Canvas, theme: *const Theme, box: Rect, toggle: Toggle, is_on: bool, active_color: u32) void {
    const x = box.left + TOGGLE_PADDING_X + TOGGLE_MARK_X;
    const y = box.center().y;
    switch (toggle) {
        .follow => drawGlyphAt(canvas, .crosshair, x, y, if (is_on) active_color else theme.colors.muted),
        .layers => drawGlyphAt(canvas, .layers, x, y, if (is_on) theme.colors.text else theme.colors.muted),
    }
}

/// Between Follow and the toggle before it.
pub fn drawToggleDivider(canvas: pixel_buffer.Canvas, theme: *const Theme, bar: Rect, x: i32) void {
    const inset = segmented.BAR_INSET + TOGGLE_DIVIDER_INSET;
    pixel_buffer.fillBox(canvas, .{ .left = x, .top = bar.top + inset, .right = x + 1, .bottom = bar.bottom - inset }, theme.controls.divider);
}

/// Points down while what it heads is closed, or up while it's open.
pub fn drawChevron(canvas: pixel_buffer.Canvas, theme: *const Theme, x: i32, y: i32, is_open: bool) void {
    drawGlyphAt(canvas, if (is_open) theme.glyphs.card_open else theme.glyphs.card_closed, x, y, theme.controls.arrow);
}

/// The zoom controls as one control, with dividers between them and the hovered one lit like a bar's segment.
pub fn drawZoomStack(canvas: pixel_buffer.Canvas, theme: *const Theme, areas: Areas, hovered: ?MapControl) void {
    const controls = &theme.controls;
    popup_look.drawBorderedBox(canvas, areas.zoomStack(), theme.radius, controls.button_fill, controls.button_border);
    for ([_]MapControl{ .zoom_in, .zoom_out, .fit }) |control| {
        const box = areas.mapControlBox(control);
        const inner = box.inset(CARD_BORDER_WIDTH);
        if (hovered == control) segmented.fillButton(canvas, theme, box.inset(segmented.BAR_INSET), controls.stack_hover);
        if (control != .fit) drawDivider(canvas, theme, inner.left, inner.right, box.bottom - 1);
        drawMapControlGlyph(canvas, theme, box, control, controls.button_glyph);
    }
}

/// A legend row's swatch, `line_height` tall around its middle: solid like a marker, or tinted inside a rim like an area.
pub fn drawLegendSwatch(canvas: pixel_buffer.Canvas, theme: *const Theme, left: i32, top: i32, line_height: i32, shade: u32, is_area: bool) void {
    const swatch_top = top + @divTrunc(line_height - LEGEND_SWATCH_SIZE, 2);
    const swatch: Rect = .fromSized(.{ .left = left, .top = swatch_top, .width = LEGEND_SWATCH_SIZE, .height = LEGEND_SWATCH_SIZE });
    if (is_area) {
        popup_look.drawBorderedBox(canvas, swatch, theme.small_radius, color.mix(shade, theme.controls.fill, LEGEND_AREA_TINT_PERCENT), shade);
    } else {
        pixel_buffer.fillRoundedBox(canvas, swatch, theme.small_radius, shade);
    }
}

/// Between the legend card's sections, at `y`, set in like the Intel card's.
pub fn drawLegendDivider(canvas: pixel_buffer.Canvas, theme: *const Theme, card: Rect, y: i32) void {
    drawDivider(canvas, theme, card.left + ROW_INSET, card.right - ROW_INSET, y);
}

/// The scale's colours side by side, `line_height` tall around their middle.
pub fn drawRamp(canvas: pixel_buffer.Canvas, left: i32, top: i32, line_height: i32, ramp: []const u32) void {
    const count: i32 = @intCast(ramp.len);
    const y = top + @divTrunc(line_height - LEGEND_RAMP_HEIGHT, 2);
    for (ramp, 0..) |shade, index| {
        const signed_index: i32 = @intCast(index);
        const from = left + @divTrunc(LEGEND_RAMP_WIDTH * signed_index, count);
        const to = left + @divTrunc(LEGEND_RAMP_WIDTH * (signed_index + 1), count);
        pixel_buffer.fillBox(canvas, .{ .left = from, .top = y, .right = to, .bottom = y + LEGEND_RAMP_HEIGHT }, shade);
    }
}

/// `shows_hole` is for a head with no count in it.
pub fn drawClientPin(canvas: pixel_buffer.Canvas, pin: *const client_pins.Pin, shows_hole: bool) void {
    pixel_buffer.fillTeardrop(canvas, pin.head, pin.radius, pin.tip, PIN_OUTLINE, CLIENT_PIN_INK);
    pixel_buffer.fillTeardrop(canvas, pin.head, pin.radius, pin.tip, 0, CLIENT_PIN_COLOR);
    const head = pin.headPoint();
    if (shows_hole) pixel_buffer.fillCircle(canvas, head.x, head.y, pin.radius * PIN_HOLE_SHARE, CLIENT_PIN_INK);
}

/// How warm `value` looks beside the busiest system shown, `peak`; a square root, so a quiet system isn't lost next to Jita.
pub fn heatColor(colors: *const MapColors, value: u32, peak: u32) u32 {
    if (value == 0 or peak == 0) return colors.quiet_color;
    const percent: u32 = @intFromFloat(heatShare(value, peak) * 100);
    return color.mix(colors.high_activity_color, colors.low_activity_color, percent);
}

/// Warm where NPC kills rose on the hour, cool where they fell, by the largest change shown, `peak`.
pub fn deltaColor(colors: *const MapColors, delta: i32, peak: u32) u32 {
    if (delta == 0 or peak == 0) return colors.quiet_color;
    if (delta > 0) return heatColor(colors, @intCast(delta), peak);
    const percent: u32 = @intFromFloat(heatShare(@abs(delta), peak) * 100);
    return color.mix(colors.large_drop_color, colors.small_drop_color, percent);
}

/// From the weakest sov hub's colour to the strongest's; quiet for null, a system or region without a hub.
pub fn admColor(colors: *const MapColors, adm_tenths: ?u8) u32 {
    const tenths = adm_tenths orelse return colors.quiet_color;
    const percent = @as(u32, tenths - sov_hubs.MIN_ADM_TENTHS) * 100 / (sov_hubs.MAX_ADM_TENTHS - sov_hubs.MIN_ADM_TENTHS);
    return color.mix(colors.high_adm_color, colors.low_adm_color, percent);
}

/// From -1.0 up to 1.0.
pub fn securityRamp(colors: *const MapColors) [SECURITY_RAMP_STEPS]u32 {
    var ramp: [SECURITY_RAMP_STEPS]u32 = undefined;
    for (&ramp, 0..) |*shade, index| {
        const tenths: i8 = @as(i8, @intCast(index)) - SECURITY_RAMP_STEPS / 2;
        shade.* = security.securityColor(colors, tenths);
    }
    return ramp;
}

pub fn heatRamp(colors: *const MapColors) [4]u32 {
    return blendRamp(colors.low_activity_color, colors.high_activity_color);
}

/// From the weakest sov hub to the strongest.
pub fn admRamp(colors: *const MapColors) [4]u32 {
    return blendRamp(colors.low_adm_color, colors.high_adm_color);
}

/// From the steepest fall to the steepest rise.
pub fn deltaRamp(colors: *const MapColors) [5]u32 {
    return .{ colors.large_drop_color, colors.small_drop_color, colors.quiet_color, colors.low_activity_color, colors.high_activity_color };
}

/// From a calm warzone system to a fully contested one, in a neutral colour as each faction has its own.
pub fn warfareRamp(colors: *const MapColors) [3]u32 {
    const quiet = colors.quiet_color;
    return .{ color.mix(palette.TEXT, quiet, warfarePercent(0)), color.mix(palette.TEXT, quiet, warfarePercent(50)), palette.TEXT };
}

pub fn markerRadius(value: u32, peak: u32) f32 {
    if (value == 0 or peak == 0) return markers.NODE_RADIUS;
    return markers.NODE_RADIUS + heatShare(value, peak) * HEAT_RADIUS_GROWTH;
}

/// Null once `age_ms` reaches RIPPLE_MS; eased out, so the ring slows as it fades.
pub fn rippleAt(age_ms: u64) ?Ripple {
    if (age_ms >= RIPPLE_MS) return null;
    const progress = @as(f32, @floatFromInt(age_ms)) / @as(f32, @floatFromInt(RIPPLE_MS));
    const eased = 1 - (1 - progress) * (1 - progress);
    return .{
        .radius = RIPPLE_START_RADIUS + (RIPPLE_END_RADIUS - RIPPLE_START_RADIUS) * eased,
        .alpha = @intFromFloat(255 * (1 - progress)),
    };
}

/// Which dot leads the spinner; null until `waited_ms` reaches SPINNER_DELAY_MS.
pub fn spinnerStepAt(waited_ms: u64) ?usize {
    if (waited_ms < SPINNER_DELAY_MS) return null;
    return @intCast((waited_ms - SPINNER_DELAY_MS) / SPINNER_STEP_MS % SPINNER_DOT_COUNT);
}

/// The view panned to bring the system at `x`,`y` to the middle of the map left of the cards; null if its marker already shows.
pub fn revealedView(view: layout.View, areas: Areas, covered: []const Rect, x: i32, y: i32) ?layout.View {
    const reach: i32 = @intFromFloat(@ceil(markers.NODE_RADIUS * markerScale(view.zoom)));
    const marker: Rect = .{ .left = x - reach, .top = y - reach, .right = x + reach, .bottom = y + reach };
    if (!marker.overlapsAny(covered) and areas.body.contains(marker)) return null;
    const free_right = if (areas.right_column_width > 0) @max(areas.map.left, areas.search_box.left - CARD_GAP) else areas.map.right;
    const target_x = @divTrunc(areas.map.left + free_right, 2);
    const target_y = areas.map.center().y;
    return view.panned(areas.map, @floatFromInt(target_x - x), @floatFromInt(target_y - y));
}

pub fn drawRipple(canvas: pixel_buffer.Canvas, x: i32, y: i32, ripple: Ripple, scale: f32, ring_color: u32) void {
    pixel_buffer.drawRing(canvas, x, y, ripple.radius * scale, RIPPLE_THICKNESS, color.withAlpha(ring_color, ripple.alpha));
}

/// A ring of dots `size` across; `step` is spinnerStepAt's.
pub fn drawSpinner(canvas: pixel_buffer.Canvas, center: geometry.Point, size: i32, step: usize, dot_color: u32) void {
    const radius = @as(f32, @floatFromInt(size)) / 2 - SPINNER_DOT_RADIUS;
    for (0..SPINNER_DOT_COUNT) |index| {
        const angle = std.math.tau * @as(f32, @floatFromInt(index)) / SPINNER_DOT_COUNT;
        const x = center.x + @as(i32, @intFromFloat(@round(radius * @sin(angle))));
        const y = center.y - @as(i32, @intFromFloat(@round(radius * @cos(angle))));
        pixel_buffer.fillCircle(canvas, x, y, SPINNER_DOT_RADIUS, color.withAlpha(dot_color, spinnerAlpha(index, step)));
    }
}

/// Ends in a ring for the far side, which isn't on the map; dashed to a wormhole, so it doesn't read as an exit.
pub fn drawPortal(canvas: pixel_buffer.Canvas, node: layout.Node, portal: layout.Portal, portal_color: u32) void {
    switch (portal.target) {
        .hub => {
            const delta_x: f32 = @floatFromInt(portal.x - node.x);
            const delta_y: f32 = @floatFromInt(portal.y - node.y);
            const dash = @sqrt(delta_x * delta_x + delta_y * delta_y) / (2 * PORTAL_DASHES - 1);
            pixel_buffer.drawDashedLine(canvas, &.{ .{ .x = node.x, .y = node.y }, .{ .x = portal.x, .y = portal.y } }, .{ .length = dash, .gap = dash }, portal_color);
        },
        .system => pixel_buffer.drawLine(canvas, node.x, node.y, portal.x, portal.y, portal_color),
    }
    pixel_buffer.drawRing(canvas, portal.x, portal.y, PORTAL_RING_RADIUS, markers.RING_THICKNESS, portal_color);
}

/// The lines between regions; `mask` is empty and the canvas's size, and is left holding them.
/// `fades_out`: they end just past the regions, or at the canvas's edge if that's nearer, rather than running off it.
pub fn drawRegionDividers(canvas: pixel_buffer.Canvas, mask: *pixel_buffer.Mask, map_layout: *const layout.Layout, divider_color: u32, fades_out: bool) void {
    var pieces = map_layout.dividerPieces();
    while (pieces.next()) |piece| {
        const presence = if (fades_out) @min(piece.presence, edgePresence(canvas, piece.from)) else 1;
        if (presence == 0) continue;
        mask.addBandExact(piece.from[0], piece.from[1], piece.to[0], piece.to[1], REGION_DIVIDER_RADIUS, presence);
    }
    pixel_buffer.fillMask(canvas, mask, divider_color);
}

/// Dotted lines across `area` around each of Jump Tree's rows.
pub fn drawJumpRows(canvas: pixel_buffer.Canvas, area: Rect, rows: []const layout.JumpRow, dot_color: u32) void {
    if (rows.len == 0) return;
    drawRowLine(canvas, area, rows[0].top, dot_color);
    for (rows) |row| drawRowLine(canvas, area, row.bottom, dot_color);
}

pub fn drawBridge(canvas: pixel_buffer.Canvas, map_layout: *const layout.Layout, bridge: layout.Bridge, bridge_color: u32) void {
    var points: [BRIDGE_SAMPLES + 1][2]f32 = undefined;
    for (&points, 0..) |*point, step| point.* = map_layout.bridgePlace(bridge, @as(f32, @floatFromInt(step)) / BRIDGE_SAMPLES);
    for (points[0..BRIDGE_SAMPLES], points[1..]) |from, to| pixel_buffer.drawLineExact(canvas, from[0], from[1], to[0], to[1], bridge_color);
}

/// A small triangle up and to the right of the system, pointing at it, fading as `freshness_percent` falls.
pub fn drawKillMark(canvas: pixel_buffer.Canvas, x: i32, y: i32, scale: f32, freshness_percent: u8, kill_color: u32) void {
    const alpha: u8 = @intCast(KILL_MIN_ALPHA + (255 - KILL_MIN_ALPHA) * @as(u32, @min(freshness_percent, 100)) / 100);
    const shade = color.withAlpha(kill_color, alpha);
    const offset: i32 = @intFromFloat(KILL_MARK_OFFSET * scale);
    const size: i32 = @intFromFloat(@max(2, KILL_MARK_SIZE * scale));
    const middle_x = x + offset;
    const middle_y = y - offset;
    var row: i32 = -size;
    while (row <= size) : (row += 1) {
        const half = @divTrunc(size - row, 2);
        pixel_buffer.drawLine(canvas, middle_x - half, middle_y + row, middle_x + half, middle_y + row, shade);
    }
}

/// A cross, which reads through whatever colour the marker under it has.
pub fn drawAvoidMark(canvas: pixel_buffer.Canvas, x: i32, y: i32, cross_color: u32) void {
    pixel_buffer.drawLine(canvas, x - AVOID_MARK_SIZE, y - AVOID_MARK_SIZE, x + AVOID_MARK_SIZE, y + AVOID_MARK_SIZE, cross_color);
    pixel_buffer.drawLine(canvas, x - AVOID_MARK_SIZE, y + AVOID_MARK_SIZE, x + AVOID_MARK_SIZE, y - AVOID_MARK_SIZE, cross_color);
}

/// Corners only until the timer starts; drawn twice over, one pixel in, as a single line is too thin to find.
pub fn drawTimerMark(canvas: pixel_buffer.Canvas, x: i32, y: i32, scale: f32, has_started: bool, timer_color: u32) void {
    const size: i32 = @intFromFloat(TIMER_MARK_SIZE * scale);
    const corner: i32 = if (has_started) size else @intFromFloat(TIMER_CORNER_LENGTH * scale);
    for ([_]i32{ size, size - 1 }) |reach| {
        for ([_]i32{ -1, 1 }) |side_x| {
            for ([_]i32{ -1, 1 }) |side_y| {
                const corner_x = x + side_x * reach;
                const corner_y = y + side_y * reach;
                pixel_buffer.drawLine(canvas, corner_x, corner_y, corner_x - side_x * corner, corner_y, timer_color);
                pixel_buffer.drawLine(canvas, corner_x, corner_y, corner_x, corner_y - side_y * corner, timer_color);
            }
        }
    }
}

pub fn regionRangeColor(colors: *const MapColors, systems_in_range: u16) u32 {
    return if (systems_in_range > 0) colors.jump_range_color else colors.out_of_range_color;
}

/// The card, a hovered row or header lit, and the divider under the header; drawn like the bars, so the map's controls match.
fn drawCardFrame(canvas: pixel_buffer.Canvas, theme: *const Theme, card: CardFrame, hovered_row: ?usize, is_header_hovered: bool) void {
    popup_look.drawBorderedBox(canvas, card.box, theme.radius, theme.controls.fill, theme.controls.border);
    const inner_left = card.box.left + ROW_INSET;
    const inner_right = card.box.right - ROW_INSET;
    if (is_header_hovered) segmented.fillButton(canvas, theme, rowHighlight(card.header, inner_left, inner_right), theme.segments.hover);
    if (hovered_row) |index| {
        if (index < card.rows.len) segmented.fillButton(canvas, theme, rowHighlight(card.rows[index], inner_left, inner_right), theme.segments.hover);
    }
    if (!card.is_collapsed) drawDivider(canvas, theme, inner_left, inner_right, card.header.bottom - 1);
}

fn drawMapControlGlyph(canvas: pixel_buffer.Canvas, theme: *const Theme, box: Rect, control: MapControl, glyph_color: u32) void {
    const glyph: glyphs.Glyph = switch (control) {
        .zoom_in => theme.glyphs.zoom_in,
        .zoom_out => theme.glyphs.zoom_out,
        .fit => .fit,
        .always_on_top => .pin,
    };
    const center = box.center();
    drawGlyphAt(canvas, glyph, center.x, center.y, glyph_color);
}

/// Top right, narrowing with the map's `body` so the map keeps room.
fn searchBox(body: Rect, card_height: i32) Rect {
    const width = @min(SIDE_COLUMN_WIDTH, @divTrunc(body.width(), 3));
    const right = body.right - CARD_MARGIN;
    const top = body.top + CARD_MARGIN;
    return .{ .left = right - width, .top = top, .right = right, .bottom = top + card_height };
}

/// A lit row's fill: between `left` and `right`, and clear of the dividers above and below.
fn rowHighlight(row: Rect, left: i32, right: i32) Rect {
    return .{ .left = left, .top = row.top + 2, .right = right, .bottom = row.bottom - 3 };
}

/// A button of its own; its border takes `accent` while it's hovered, as the dialog's controls do.
fn drawIconButton(canvas: pixel_buffer.Canvas, theme: *const Theme, box: Rect, accent: ?u32) void {
    const controls = &theme.controls;
    drawCutControl(canvas, theme, box, if (accent != null) controls.button_hover else controls.button_fill, accent orelse controls.button_border);
}

/// drawBorderedBox, without the bottom right corner if the theme cuts it off.
fn drawCutControl(canvas: pixel_buffer.Canvas, theme: *const Theme, box: Rect, fill: u32, border: u32) void {
    const cut = theme.controls.corner_cut;
    if (cut == 0 or box.width() <= cut or box.height() <= cut) return popup_look.drawBorderedBox(canvas, box, theme.radius, fill, border);
    const cut_top = box.bottom - cut;
    pixel_buffer.fillBox(canvas, .{ .left = box.left, .top = box.top, .right = box.right, .bottom = cut_top }, border);
    pixel_buffer.fillBox(canvas, .{ .left = box.left + 1, .top = box.top + 1, .right = box.right - 1, .bottom = cut_top }, fill);
    // From the row where the diagonal leaves the right border.
    var y = cut_top - 1;
    while (y < box.bottom) : (y += 1) {
        const edge = box.right - 1 - (y + 1 - cut_top);
        if (y >= cut_top) {
            const is_last = y == box.bottom - 1;
            pixel_buffer.fillBox(canvas, .{ .left = box.left, .top = y, .right = edge + 1, .bottom = y + 1 }, border);
            if (!is_last) pixel_buffer.fillBox(canvas, .{ .left = box.left + 1, .top = y, .right = edge + 1, .bottom = y + 1 }, fill);
        }
        const covered: usize = @intCast(@min(CUT_EDGE_COVERAGE.len, box.right - (edge - 1)));
        pixel_buffer.fillCoverage(canvas, edge - 1, y, CUT_EDGE_COVERAGE[0..covered], @intCast(covered), border);
    }
}

fn drawRowLine(canvas: pixel_buffer.Canvas, area: Rect, y: i32, dot_color: u32) void {
    if (y < area.top or y >= area.bottom) return;
    var x = area.left;
    while (x < area.right) : (x += ROW_DOT_SPACING) pixel_buffer.fillBox(canvas, .fromSized(.{ .left = x, .top = y, .width = ROW_DOT_SIZE, .height = ROW_DOT_SIZE }), dot_color);
}

/// Centred on `x`,`y`.
fn drawGlyphAt(canvas: pixel_buffer.Canvas, glyph: glyphs.Glyph, x: i32, y: i32, glyph_color: u32) void {
    glyphs.draw(canvas, glyph, x - @divTrunc(glyphs.SIZE, 2), y - @divTrunc(glyphs.SIZE, 2), glyph_color);
}

/// Of the dot at `index` while the one at `step` leads.
fn spinnerAlpha(index: usize, step: usize) u8 {
    const steps_behind = (step + SPINNER_DOT_COUNT - index) % SPINNER_DOT_COUNT;
    return @intCast(255 - SPINNER_FADE * steps_behind);
}

/// 0 at the canvas's edge, rising to 1 REGION_DIVIDER_EDGE_FADE in from it.
fn edgePresence(canvas: pixel_buffer.Canvas, place: [2]f32) f32 {
    const from_right = @as(f32, @floatFromInt(canvas.width)) - place[0];
    const from_bottom = @as(f32, @floatFromInt(canvas.height)) - place[1];
    const from_edge = @min(@min(place[0], place[1]), @min(from_right, from_bottom));
    return std.math.clamp(from_edge / REGION_DIVIDER_EDGE_FADE, 0, 1);
}

/// From `low` to `high` in even steps, as markers blend the two.
fn blendRamp(low: u32, high: u32) [4]u32 {
    return .{ low, color.mix(high, low, 33), color.mix(high, low, 66), high };
}

/// How much of its occupier's colour a warzone system is drawn in.
fn warfarePercent(contested_percent: u32) u32 {
    return WARFARE_CALM_PERCENT + contested_percent * (100 - WARFARE_CALM_PERCENT) / 100;
}

fn heatShare(value: u32, peak: u32) f32 {
    return @sqrt(@as(f32, @floatFromInt(@min(value, peak))) / @as(f32, @floatFromInt(peak)));
}

const testing = std.testing;

const DEFAULT_COLORS: MapColors = .{};

/// A panel with no title bar, its body at the corner.
fn sized(width: i32, height: i32) Rect {
    return .{ .left = 0, .top = 0, .right = width, .bottom = height };
}

fn testChromeText(title_width: i32) ChromeText {
    return .{ .title_width = title_width, .title_height = 20, .metric_widths = @splat(40), .toggle_widths = @splat(50) };
}

/// In the right column, where the map puts it with no other card.
fn intelCardOf(areas: Areas, placement: Placement) IntelCard {
    return .init(areas, .{ .top = areas.intelTop(), .header_height = intelHeaderHeight(areas.card_height), .row_height = placement.shape.row_height }, placement, areas.sideBottom());
}

test "a warzone system grows stronger in its occupier's colour as it's contested" {
    try testing.expectEqual(DEFAULT_COLORS.quiet_color, warfareColor(&DEFAULT_COLORS, .{}));
    const calm = warfareColor(&DEFAULT_COLORS, .{ .occupier = .caldari_state });
    const contested = warfareColor(&DEFAULT_COLORS, .{ .occupier = .caldari_state, .contested_percent = 100 });
    try testing.expectEqual(factionColorOf(.caldari_state), contested);
    try testing.expect(calm != contested and calm != DEFAULT_COLORS.quiet_color);
}

test "a rise in NPC kills is warm, a fall cool, and none quiet" {
    try testing.expectEqual(DEFAULT_COLORS.quiet_color, deltaColor(&DEFAULT_COLORS, 0, 10));
    try testing.expectEqual(DEFAULT_COLORS.high_activity_color, deltaColor(&DEFAULT_COLORS, 10, 10));
    try testing.expectEqual(DEFAULT_COLORS.large_drop_color, deltaColor(&DEFAULT_COLORS, -10, 10));
}

test "the search box spans the side column top right, and narrows with the map" {
    const wide: Areas = .init(sized(800, 600), 22, false);
    try testing.expectEqual(SIDE_COLUMN_WIDTH, wide.search_box.width());
    try testing.expectEqual(wide.mapControlBox(.fit).right, wide.search_box.right);
    try testing.expectEqual(wide.body.top + CARD_MARGIN, wide.search_box.top);
    const narrow: Areas = .init(sized(300, 200), 22, false);
    try testing.expectEqual(100, narrow.search_box.width());
}

test "a body below a title bar moves the search box and the map's top down, and keeps its bottom" {
    const top = palette.TITLE_BAR_HEIGHT;
    const flush: Areas = .init(sized(800, 600), 22, false);
    const below: Areas = .init(.{ .left = 0, .top = top, .right = 800, .bottom = 600 }, 22, false);
    try testing.expectEqual(flush.search_box.top + top, below.search_box.top);
    try testing.expectEqual(flush.map.top + top, below.map.top);
    try testing.expectEqual(flush.map.bottom, below.map.bottom);
}

test "at the smallest window the cards keep clear of each other and the controls" {
    // Geist's sizes at the panel's fonts: the widest region's title, the metric labels in semibold, and the toggles'.
    const text: ChromeText = .{ .title_width = 169, .title_height = 22, .metric_widths = .{ 49, 26, 58, 39, 29, 18 }, .toggle_widths = .{ 44, 37 } };
    const width = panels.MapPanel.min_width;
    const height = panels.MapPanel.min_height;
    const areas: Areas = .init(.{ .left = 0, .top = palette.TITLE_BAR_HEIGHT, .right = width, .bottom = height }, palette.CONTROL_HEIGHT, true);
    const chrome: Chrome = .init(areas, text);
    const zoom = areas.zoomStack();
    try testing.expect(chrome.toggle_bar.right <= zoom.left - CARD_GAP);
    try testing.expect(chrome.metric_bar.right <= zoom.left - CARD_GAP);
    try testing.expectEqual(chrome.metric_bar.top - CARD_GAP, chrome.toggle_bar.bottom);
    const card = intelCardOf(areas, .inOrder(MAX_INTEL_ROWS, .{ .row_height = intelRowHeight(17) }));
    try testing.expect(card.view.height() >= 2 * intelRowHeight(17));
    try testing.expect(card.box.bottom <= areas.mapControlBox(.always_on_top).top - CARD_GAP);
    try testing.expect(chrome.title.right <= areas.search_box.left - CARD_GAP);
}

test "the map's body is the bounds it's given, and the map keeps clear of the top and bottom cards" {
    const areas: Areas = .init(sized(800, 600), 22, false);
    try testing.expectEqual(Rect{ .left = 0, .top = 0, .right = 800, .bottom = 600 }, areas.body);
    try testing.expect(areas.map.top >= areas.search_box.bottom);
    try testing.expect(areas.map.bottom <= areas.body.bottom - CARD_MARGIN - 2 * areas.card_height - CARD_GAP);
}

test "the map stays centred across the panel while the Intel card shows" {
    const areas: Areas = .init(sized(800, 600), 22, true);
    try testing.expectEqual(areas.map.left - areas.body.left, areas.body.right - areas.map.right);
    try testing.expectEqual(Areas.init(sized(800, 600), 22, false).map, areas.map);
}

test "the Intel card spans the search box" {
    for ([_]i32{ 300, 800, 1200 }) |width| {
        const areas: Areas = .init(sized(width, 600), 22, true);
        const card = intelCardOf(areas, .inOrder(3, .{ .row_height = intelRowHeight(14) }));
        try testing.expectEqual(areas.search_box.left, card.box.left);
        try testing.expectEqual(areas.search_box.right, card.box.right);
    }
}

test "the Intel card shows whole rows above the map controls, six at most, and scrolls through the rest" {
    const row_height = intelRowHeight(14);
    const placement: Placement = .inOrder(20, .{ .row_height = row_height });
    const tall: Areas = .init(sized(800, 1200), 22, true);
    try testing.expectEqual(MAX_INTEL_ROWS * row_height, intelCardOf(tall, placement).view.height());

    const fitting: Areas = .init(sized(800, 600), 22, true);
    var card = intelCardOf(fitting, placement);
    try testing.expect(card.box.bottom <= fitting.mapControlBox(.always_on_top).top - CARD_GAP);
    try testing.expectEqual(0, @mod(card.view.height(), row_height));
    try testing.expectEqual(0, card.rowAt(card.box.left, card.view.top));
    try testing.expectEqual(null, card.rowAt(card.box.left, card.view.bottom));
    card.view.scrollTo(3 * row_height);
    try testing.expectEqual(3, card.rowAt(card.box.left, card.view.top));
    try testing.expectEqual(0, card.rowInList(3).?.top);
    try testing.expectEqual(null, card.rowInList(2));

    const short: Areas = .init(sized(800, 100), 22, true);
    try testing.expectEqual(row_height, intelCardOf(short, placement).view.height());
}

test "a grouped Intel card starts at its nearest report even in the smallest map, above the map controls" {
    const areas: Areas = .init(.{ .left = 0, .top = palette.TITLE_BAR_HEIGHT, .right = panels.MapPanel.min_width, .bottom = panels.MapPanel.min_height }, palette.CONTROL_HEIGHT, true);
    const card = intelCardOf(areas, .grouped(.initDefault(0, .{ .within_one = 1, .over_ten = 3 }), .{ .row_height = intelRowHeight(17) }));
    try testing.expect(card.box.bottom <= areas.sideBottom());
    try testing.expectEqual(null, card.rowAt(card.box.left, card.view.top));
    try testing.expectEqual(0, card.rowAt(card.box.left, card.view.top + card.placement.rowTop(0)));
}

test "a list card fits rows down to its bottom, and an empty one keeps a row to say so" {
    const areas: Areas = .init(sized(800, 600), 22, true);
    const card: ListCard = .init(areas, .{ .top = 300, .header_height = 26, .row_height = 20, .row_count = 40 }, 500);
    try testing.expectEqual(8, card.visible_count);
    try testing.expectEqual(8, card.row_count);
    try testing.expect(card.box.bottom <= 500);
    try testing.expectEqual(1, card.rowAt(card.rows[1].left, card.rows[1].top));
    const empty: ListCard = .init(areas, .{ .top = 300, .header_height = 26, .row_height = 20 }, 500);
    try testing.expectEqual(empty.header.bottom + 20, empty.box.bottom);
}

test "a collapsed Intel card is its header alone, and an empty one keeps a row to say so" {
    const areas: Areas = .init(sized(800, 600), 22, true);
    const header_height = intelHeaderHeight(areas.card_height);
    const collapsed: IntelCard = .init(areas, .{
        .top = areas.intelTop(),
        .header_height = header_height,
        .row_height = 40,
        .is_collapsed = true,
    }, .inOrder(4, .{ .row_height = 40 }), areas.sideBottom());
    try testing.expectEqual(collapsed.header, collapsed.box);
    try testing.expectEqual(0, collapsed.placement.row_count);
    try testing.expect(!collapsed.view.canScroll());
    const empty = intelCardOf(areas, .inOrder(0, .{ .row_height = 40 }));
    try testing.expectEqual(empty.header.bottom + 40, empty.box.bottom);
    const listed = intelCardOf(areas, .inOrder(3, .{ .row_height = 40 }));
    try testing.expectEqual(2, listed.rowAt(listed.box.left, listed.view.top + 2 * 40));
    try testing.expectEqual(null, listed.rowAt(listed.header.left, listed.header.top));
}

test "a collapsed legend card is its header alone, still in the bottom left and as wide as it was open" {
    const areas: Areas = .init(sized(1000, 700), 22, false);
    const bars: Rect = .{ .left = 400, .top = 640, .right = 600, .bottom = 688 };
    var shape: LegendShape = .{ .width = 200, .header_height = 26, .sections_height = 90, .is_collapsed = false };
    const open = LegendCard.init(areas, shape, bars).?;
    try testing.expectEqual(26 + 90, open.box.height());
    try testing.expectEqual(open.box.top, open.header.top);
    shape.is_collapsed = true;
    const collapsed = LegendCard.init(areas, shape, bars).?;
    try testing.expectEqual(collapsed.header, collapsed.box);
    try testing.expectEqual(open.box.bottom, collapsed.box.bottom);
    try testing.expectEqual(open.box.left, collapsed.box.left);
    try testing.expectEqual(open.box.width(), collapsed.box.width());
}

test "the legend card goes above bars it would meet, and hides where they take its corner or it doesn't fit" {
    const areas: Areas = .init(sized(1000, 700), 22, false);
    const shape: LegendShape = .{ .width = 200, .header_height = 26, .sections_height = 90, .is_collapsed = false };
    const bars: Rect = .{ .left = 100, .top = 640, .right = 600, .bottom = 688 };
    try testing.expectEqual(bars.top - CARD_GAP, LegendCard.init(areas, shape, bars).?.box.bottom);
    try testing.expectEqual(null, LegendCard.init(areas, shape, .{ .left = CARD_MARGIN, .top = 640, .right = 600, .bottom = 688 }));
    const short: Areas = .init(sized(1000, 100), 22, false);
    try testing.expectEqual(null, LegendCard.init(short, shape, .{ .left = 400, .top = 40, .right = 600, .bottom = 88 }));
}

test "scrolling a list card stays inside the list" {
    const card: ListCard = .{ .box = NO_BOX, .header = NO_BOX, .is_collapsed = false, .visible_count = 10 };
    try testing.expectEqual(3, card.scrolled(0, -1, 20));
    try testing.expectEqual(10, card.scrolled(9, -1, 20));
    try testing.expectEqual(0, card.scrolled(2, 1, 20));
    try testing.expectEqual(0, card.scrolled(0, -1, 5));
}

test "a panel shorter than its cards keeps empty areas rather than inverted ones" {
    const areas: Areas = .init(sized(400, 20), 22, false);
    try testing.expectEqual(20, areas.body.bottom);
    try testing.expectEqual(areas.map.top, areas.map.bottom);
}

test "the metric bar is centred along the bottom, and each segment finds its metric" {
    const areas: Areas = .init(sized(1000, 700), 22, false);
    const chrome: Chrome = .init(areas, testChromeText(80));
    try testing.expectEqual(areas.body.bottom - CARD_MARGIN, chrome.metric_bar.bottom);
    try testing.expectApproxEqAbs(500, @as(f32, @floatFromInt(chrome.metric_bar.left + chrome.metric_bar.right)) / 2, 1);
    for (metric_segments.SEGMENT_ORDER, chrome.metrics.values) |segment, box| {
        try testing.expect(chrome.metric_bar.contains(box));
        try testing.expectEqual(segment, chrome.segmentAt(box.left, box.top));
    }
    try testing.expectEqual(null, chrome.segmentAt(chrome.metric_bar.left, chrome.metric_bar.top));
    try testing.expect(chrome.hasBarAt(chrome.metric_bar.left, chrome.metric_bar.top));
}

test "the span bar hangs off the centred metric bar's right, and showing it moves neither bar" {
    const areas: Areas = .init(sized(1000, 700), 22, false);
    var text = testChromeText(80);
    text.span_widths = @splat(24);
    text.shows_spans = true;
    const chrome: Chrome = .init(areas, text);
    try testing.expectEqual(chrome.metric_bar.right + CARD_GAP, chrome.span_bar.left);
    try testing.expectEqual(chrome.metric_bar.top, chrome.span_bar.top);
    try testing.expectApproxEqAbs(500, @as(f32, @floatFromInt(chrome.metric_bar.left + chrome.metric_bar.right)) / 2, 1);
    for (SPAN_ORDER, chrome.spans.values) |span, box| try testing.expectEqual(span, chrome.spanAt(box.left, box.top));
    try testing.expect(chrome.hasBarAt(chrome.span_bar.left, chrome.span_bar.top));

    text.shows_spans = false;
    const hidden: Chrome = .init(areas, text);
    const span_box = chrome.spans.get(SPAN_ORDER[0]);
    try testing.expectEqual(null, hidden.spanAt(span_box.left, span_box.top));
    try testing.expectEqual(chrome.metric_bar, hidden.metric_bar);
    try testing.expectEqual(chrome.toggle_bar, hidden.toggle_bar);
}

test "the title card stops short of the search box" {
    const areas: Areas = .init(sized(700, 700), 22, false);
    const chrome: Chrome = .init(areas, testChromeText(2000));
    try testing.expectEqual(areas.search_box.left - CARD_GAP, chrome.title.right);
}

test "the Reset View button sits right of the title, which makes room for it" {
    const areas: Areas = .init(sized(700, 700), 22, false);
    var text = testChromeText(80);
    try testing.expectEqual(NO_BOX, Chrome.init(areas, text).reset);
    text.shows_reset = true;
    const short: Chrome = .init(areas, text);
    try testing.expectEqual(short.title.right + CARD_GAP, short.reset.left);
    try testing.expectEqual(short.title.height(), short.reset.height());
    text.title_width = 2000;
    const long: Chrome = .init(areas, text);
    try testing.expectEqual(areas.search_box.left - CARD_GAP, long.reset.right);
    try testing.expectEqual(long.title.right + CARD_GAP, long.reset.left);
}

test "the toggle bar sits on the metric bar clear of the zoom controls, with Follow past its divider" {
    const areas: Areas = .init(sized(560, 700), 22, false);
    const chrome: Chrome = .init(areas, testChromeText(80));
    try testing.expectEqual(chrome.metric_bar.top - CARD_GAP, chrome.toggle_bar.bottom);
    try testing.expectEqual(Rect{ .left = @min(chrome.metric_bar.left, chrome.toggle_bar.left), .top = chrome.toggle_bar.top, .right = @max(chrome.metric_bar.right, chrome.toggle_bar.right), .bottom = chrome.metric_bar.bottom }, chrome.bottomBars());
    try testing.expect(chrome.toggle_bar.right <= areas.zoomStack().left - CARD_GAP);
    for (TOGGLE_ORDER, chrome.toggles.values) |toggle, box| try testing.expectEqual(toggle, chrome.toggleAt(box.left, box.top));
    const divider = chrome.toggleDividerX();
    try testing.expect(divider > chrome.toggles.get(.layers).right);
    try testing.expect(divider < chrome.toggles.get(.follow).left);
}

test "the bottom bars are centred with room to spare, and keep to the left together without it" {
    const wide: Areas = .init(sized(1000, 700), 22, false);
    const centered: Chrome = .init(wide, testChromeText(80));
    try testing.expect(@abs(wide.body.right - centered.toggle_bar.right - centered.toggle_bar.left) <= 1);
    try testing.expect(@abs(wide.body.right - centered.metric_bar.right - centered.metric_bar.left) <= 1);
    const narrow: Chrome = .init(.init(sized(300, 700), 22, false), testChromeText(80));
    try testing.expectEqual(CARD_MARGIN, narrow.toggle_bar.left);
    try testing.expectEqual(CARD_MARGIN, narrow.metric_bar.left);
}

test "the bottom bars keep to the left until centring both clears the legends" {
    const areas: Areas = .init(sized(1000, 700), 22, false);
    var text = testChromeText(80);
    text.legend_width = 200;
    try testing.expect(Chrome.init(areas, text).metric_bar.left >= CARD_MARGIN + text.legend_width + CARD_GAP);
    text.legend_width = 400;
    const crowded: Chrome = .init(areas, text);
    try testing.expectEqual(CARD_MARGIN, crowded.metric_bar.left);
    try testing.expectEqual(CARD_MARGIN, crowded.toggle_bar.left);
}

test "the security ramp runs from -1.0 to 1.0" {
    const ramp = securityRamp(&DEFAULT_COLORS);
    try testing.expectEqual(DEFAULT_COLORS.deepest_null_color, ramp[0]);
    try testing.expectEqual(DEFAULT_COLORS.security00_color, ramp[10]);
    try testing.expectEqual(DEFAULT_COLORS.security10_color, ramp[20]);
}

test "markers grow slower than the map, and stop" {
    try testing.expectEqual(1, markerScale(1));
    try testing.expect(markerScale(2) < 2);
    try testing.expectEqual(MAX_MARKER_SCALE, markerScale(8));
}

test "names move out only as far as a marker grows" {
    try testing.expectEqual(layout.NODE_CLEARANCE, labelClearance(1));
    try testing.expectEqual(layout.NODE_CLEARANCE + 3, labelClearance(layout.MAX_ZOOM));
}

test "the zoom controls stack bottom right, the pin alone above them, and each finds itself" {
    const areas: Areas = .init(sized(800, 600), 22, false);
    for (std.enums.values(MapControl)) |control| {
        const box = areas.mapControlBox(control);
        try testing.expect(areas.body.contains(box));
        try testing.expectEqual(control, areas.mapControlAt(box.left, box.top));
    }
    try testing.expectEqual(areas.body.bottom - CARD_MARGIN, areas.mapControlBox(.fit).bottom);
    try testing.expectEqual(areas.mapControlBox(.zoom_in).bottom, areas.mapControlBox(.zoom_out).top);
    try testing.expectEqual(areas.zoomStack().top - CARD_GAP, areas.mapControlBox(.always_on_top).bottom);
    try testing.expectEqual(null, areas.mapControlAt(0, 0));
}

test "an ADM's colour runs from the weakest hub's to the strongest's, and is quiet without a hub" {
    try testing.expectEqual(DEFAULT_COLORS.quiet_color, admColor(&DEFAULT_COLORS, null));
    const ramp = admRamp(&DEFAULT_COLORS);
    try testing.expectEqual(ramp[0], admColor(&DEFAULT_COLORS, sov_hubs.MIN_ADM_TENTHS));
    try testing.expectEqual(color.mix(ramp[ramp.len - 1], ramp[0], 50), admColor(&DEFAULT_COLORS, 35));
    try testing.expectEqual(ramp[ramp.len - 1], admColor(&DEFAULT_COLORS, sov_hubs.MAX_ADM_TENTHS));
}

test "heat grows with the value and rests on the quiet colour at zero" {
    try testing.expectEqual(DEFAULT_COLORS.quiet_color, heatColor(&DEFAULT_COLORS, 0, 100));
    try testing.expectEqual(DEFAULT_COLORS.quiet_color, heatColor(&DEFAULT_COLORS, 0, 0));
    try testing.expectEqual(DEFAULT_COLORS.high_activity_color, heatColor(&DEFAULT_COLORS, 100, 100));
    try testing.expect(markerRadius(100, 100) > markerRadius(1, 100));
    try testing.expectEqual(markers.NODE_RADIUS, markerRadius(0, 100));
}

test "a new pin's ripple spreads and fades once, then is gone" {
    const start = rippleAt(0).?;
    try testing.expectEqual(RIPPLE_START_RADIUS, start.radius);
    try testing.expectEqual(255, start.alpha);
    const later = rippleAt(RIPPLE_MS / 2).?;
    try testing.expect(later.radius > start.radius and later.radius < RIPPLE_END_RADIUS);
    try testing.expect(later.alpha < start.alpha);
    try testing.expectEqual(null, rippleAt(RIPPLE_MS));
}

test "a spinner waits, then turns one dot a step with the rest fading behind it" {
    try testing.expectEqual(null, spinnerStepAt(SPINNER_DELAY_MS - 1));
    try testing.expectEqual(0, spinnerStepAt(SPINNER_DELAY_MS));
    try testing.expectEqual(1, spinnerStepAt(SPINNER_DELAY_MS + SPINNER_STEP_MS));
    try testing.expectEqual(0, spinnerStepAt(SPINNER_DELAY_MS + SPINNER_DOT_COUNT * SPINNER_STEP_MS));
    try testing.expectEqual(255, spinnerAlpha(2, 2));
    try testing.expect(spinnerAlpha(1, 2) > spinnerAlpha(0, 2));
    try testing.expect(spinnerAlpha(0, 2) > spinnerAlpha(3, 2));
    try testing.expect(spinnerAlpha(3, 2) > 0);
}

test "a ping under the side cards pans left of them, and one in the clear stays put" {
    const areas: Areas = .init(sized(800, 600), 30, true);
    const card: Rect = .{ .left = areas.search_box.left, .top = areas.intelTop(), .right = areas.body.right - CARD_MARGIN, .bottom = 400 };
    const covered = [_]Rect{card};
    try testing.expectEqual(null, revealedView(.{}, areas, &covered, 200, 300));
    const moved = revealedView(.{}, areas, &covered, card.left + 20, 300).?;
    const moved_x = card.left + 20 + @as(i32, @intFromFloat(moved.pan_x));
    try testing.expect(moved_x < card.left - CARD_GAP);
}

test "a ping beside the side cards stays put, though its ring reaches under them" {
    const areas: Areas = .init(sized(800, 600), 30, true);
    const covered = [_]Rect{.{ .left = areas.search_box.left, .top = areas.intelTop(), .right = areas.body.right - CARD_MARGIN, .bottom = 400 }};
    try testing.expectEqual(null, revealedView(.{}, areas, &covered, covered[0].left - 20, 300));
}

test "a storm's periphery gates are fainter than its core's" {
    const core = stormEdgeColor(&DEFAULT_COLORS, .{ .kind = .plasma, .is_core = true });
    try testing.expectEqual(DEFAULT_COLORS.plasma_storm_color, core);
    try testing.expect(stormEdgeColor(&DEFAULT_COLORS, .{ .kind = .plasma, .is_core = false }) != core);
}

test "a fading line is gone at each of the canvas's edges, and all there well inside" {
    const canvas: pixel_buffer.Canvas = .{ .pixels = &.{}, .width = 600, .height = 400 };
    for ([_][2]f32{ .{ 0, 200 }, .{ 600, 200 }, .{ 300, 0 }, .{ 300, 400 }, .{ 300, 900 } }) |place| try testing.expectEqual(0, edgePresence(canvas, place));
    try testing.expectEqual(0.5, edgePresence(canvas, .{ 300, 400 - REGION_DIVIDER_EDGE_FADE / 2 }));
    try testing.expectEqual(1, edgePresence(canvas, .{ 300, 200 }));
}

test "a centred line with an odd gap left sits a pixel nearer the top" {
    try testing.expectEqual(13, centeredTop(.{ .left = 0, .top = 10, .right = 50, .bottom = 21 }, 4));
}

test "only EVE's theme cuts an icon button's bottom right corner" {
    const size = 28;
    const box: Rect = .fromSized(.{ .left = 0, .top = 0, .width = size, .height = size });
    for ([_]types.PanelTheme{ .eve_maj, .eve }) |choice| {
        const theme = theme_mod.chosen(choice);
        var pixels: [size * size]u32 = @splat(0);
        drawResetButton(.{ .pixels = &pixels, .width = size, .height = size }, theme, box, null);
        // Inside the app's rounded corner, but outside EVE's cut.
        const near_corner = pixels[(size - 3) * size + size - 3];
        try testing.expectEqual(choice == .eve, near_corner == 0);
        try testing.expectEqual(theme.controls.button_border, pixels[size / 2 * size + size - 1]);
        try testing.expectEqual(theme.controls.button_border, pixels[(size - 1) * size + size / 2]);
    }
}
