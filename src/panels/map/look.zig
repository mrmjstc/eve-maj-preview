//! The Map Panel's look: its sizes, colours, footer buttons, map markers, and where its parts sit; no I/O.
const std = @import("std");
const geometry = @import("../../util/geometry.zig");
const types = @import("../../config/types.zig");
const panels = @import("../../config/panels.zig");
const list_look = @import("../list_look.zig");
const palette = @import("../../palette.zig");
const popup_look = @import("../popup_look.zig");
const segmented = @import("../segmented.zig");
const glyphs = @import("../glyphs.zig");
const metric_segments = @import("metric_segments.zig");
const storms = @import("../../map/storms.zig");
const layout = @import("../../map/layout.zig");
const holder_colors = @import("../../map/holder_colors.zig");
const faction_warfare = @import("../../map/faction_warfare.zig");
const wormholes = @import("../../map/wormholes.zig");
const security = @import("../../map/security.zig");
const markers = @import("../../map/markers.zig");
const color = @import("../../util/color.zig");
const pixel_buffer = @import("../../util/pixel_buffer.zig");

const Rect = geometry.Rect;
const MetricSegment = metric_segments.MetricSegment;
const NodeIndex = layout.NodeIndex;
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
pub const MAX_INTEL_ROWS = 6;
/// The most rows a list card holds, more than the tallest window fits.
pub const MAX_LIST_ROWS = 32;
/// Rows a wheel notch scrolls a list card.
const LIST_SCROLL_STEP = 3;
/// Above and below a list card row's one line.
const LIST_ROW_PADDING_Y: i32 = 4;
const MIN_INTEL_ROWS = 2;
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
/// The dark edge's width either side of a pin's ring.
const PIN_EDGE: f32 = 1;
/// Markers grow more slowly than the map, and stop at this.
const MAX_MARKER_SCALE: f32 = 1.8;
/// From a system in jump range to its diamond's points, before the marker scale; clear of a hover's ring.
const RANGE_MARK_SIZE: f32 = 9;
/// From a system with a sov timer to its square's sides, before the marker scale; the jump range diamond's size, as a square looks larger.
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
const LEGEND_SWATCH_RADIUS: usize = palette.SMALL_RADIUS;
/// How much of an area swatch's colour tints its fill inside the rim.
const LEGEND_AREA_TINT_PERCENT = 25;
/// The least from a marker's centre to its client tag.
const CLIENT_TAG_OFFSET: i32 = 14;
const CLIENT_TAG_GAP: i32 = 2;
/// Steps a tag may move each way from beside its marker; further, it no longer reads as its system's.
const CLIENT_TAG_STEPS = 3;
/// The least of a tag's lead left showing between its marker's rings and its name.
const CLIENT_TAG_LEAD = 4;
/// How much bigger the busiest system's marker is than a quiet one's; kept small so a selected ring stays off its name.
const HEAT_RADIUS_GROWTH: f32 = 1.5;
/// How long a ripple's one ring takes to spread and fade, for a new pin, a kill or a ping.
const RIPPLE_MS: u64 = 600;
/// Before the marker scale; the ring starts inside the new halo and ends well past it.
const RIPPLE_START_RADIUS: f32 = 10;
const RIPPLE_END_RADIUS: f32 = 52;
const RIPPLE_THICKNESS: f32 = 2;
/// The selected system's ring, heavier than a hover's so the two read apart.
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
/// Along a portal's stub, with as many gaps between them.
const PORTAL_DASHES = 3;
const PORTAL_RING_RADIUS: f32 = 3;
/// Half the width of the cross over an avoided system.
const AVOID_MARK_SIZE: i32 = 5;

// The colours below are 0xAARRGGBB, not premultiplied; the greys come from the palette, so the map stays as warm as the cards over it.
pub const BACKGROUND: u32 = palette.BACKGROUND;
const GRID_DOT: u32 = palette.PANEL;
/// Each region's name beside its part of a map showing several, muted so it reads as a heading rather than a system.
pub const REGION_NAME: u32 = palette.BORDER_STRONG;
/// A name with nothing happening at it, a step below the bright NAME those with something do.
pub const LABEL: u32 = palette.HINT_TEXT;
pub const EDGE_HOVER: u32 = color.mix(palette.TEXT, palette.TEXT_SECONDARY, 50);
/// Reads through every marker colour, and is apart from intel's red and yellow.
const AVOID: u32 = 0xFFFFFFFF;
pub const PING: u32 = 0xFFFFFFFF;
/// Fills the selected system's disc.
const FOCUS_MARK: u32 = color.mix(palette.BORDER, palette.CARD_BORDER, 50);
pub const FOCUS_NAME: u32 = 0xFFFFFFFF;
/// Behind the search's selected text.
pub const SEARCH_SELECTION: u32 = 0xFF34507A;
/// Everything over the map, cards included, like the dialog's controls.
const CONTROL_FILL: u32 = segmented.BAR_FILL;
const CONTROL_BORDER: u32 = segmented.BAR_BORDER;
const CONTROL_HOVER: u32 = palette.SURFACE_ALT;
/// Between the zoom controls and the intel card's rows, before Follow, and under a tooltip's title.
const CONTROL_DIVIDER: u32 = palette.BORDER;
/// Behind a hovered intel report, as behind a hovered segment.
const SEGMENT_HOVER: u32 = segmented.HOVER;
/// The map controls' glyphs, as a segment's label.
const SEGMENT_TEXT: u32 = segmented.TEXT;
/// A toggle that's off, the placeholder, and the cards' icons.
pub const CARD_MUTED: u32 = palette.MUTED;
/// Magenta, which no security, heat or intel colour comes near.
pub const RANGE: u32 = 0xFFFF4FD8;
/// Dims what a jump range doesn't reach, a step below HEAT_NONE's quiet system.
pub const OUT_OF_RANGE: u32 = palette.ROW_HOVER;
const STORM_ELECTRIC: u32 = 0xFF3FE0E0;
const STORM_EXOTIC: u32 = 0xFFB58CFF;
const STORM_GAMMA: u32 = 0xFF66E07F;
const STORM_PLASMA: u32 = 0xFFFF9D45;
/// Chartreuse, the widest gap left between the storms' and intel's colours.
pub const INCURSION: u32 = 0xFFB5F23A;
/// Sky blue, clear of the storms' cyan and intel's red and yellow; its square shape does the rest.
pub const SOV_TIMER: u32 = 0xFF5CB8FF;
/// Periwinkle, for Thera's and Turnur's stubs; dashed, so it reads apart from an exit's sand.
pub const WORMHOLE: u32 = 0xFF9AA4FF;
/// Deep orange, between intel's red and the plasma storm's orange; its triangle sets it apart from both.
pub const KILL: u32 = 0xFFFF6E40;
/// Amber, laid faintly under the gates like a highlighter's stroke.
pub const ROUTE: u32 = 0xFFFFC857;
/// Mint, for Ansiblex gates; dashed and arched, so they read apart from the storms' green areas.
pub const ANSIBLEX: u32 = 0xFF4ED8A8;
/// An Ansiblex arc's bend against its length.
const BRIDGE_BEND_SHARE: f32 = 0.2;
/// In pixels, so a long arc gets as many dashes for its length as a short one.
const BRIDGE_DASH_LENGTH: f32 = 8;
const BRIDGE_GAP_LENGTH: f32 = 6;
/// Finer than the gates' curves, as each dash takes the slope of the piece it's on.
const BRIDGE_SAMPLES = 64;
/// Brighter than the gates so a quiet system's dot shows, but below LABEL.
pub const HEAT_NONE: u32 = color.mix(palette.MUTED, palette.BORDER_STRONG, 50);
const HEAT_LOW: u32 = palette.CAUTION;
const HEAT_HIGH: u32 = 0xFFFF3B30;
/// From -1.0 up to 1.0, in tenths.
const SECURITY_SCALE_STEPS = 21;
/// From -1.0 up to 1.0.
pub const SECURITY_SCALE = securityScale();
/// Where NPC kills fell on the hour, against HEAT_LOW and HEAT_HIGH where they rose.
const DROP_LOW: u32 = 0xFF6FA8DC;
const DROP_HIGH: u32 = 0xFF3D6FF2;
/// From the steepest fall to the steepest rise.
pub const DELTA_RAMP = [_]u32{ DROP_HIGH, DROP_LOW, HEAT_NONE, HEAT_LOW, HEAT_HIGH };
pub const HEAT_RAMP = [_]u32{ HEAT_LOW, color.mix(HEAT_HIGH, HEAT_LOW, 33), color.mix(HEAT_HIGH, HEAT_LOW, 66), HEAT_HIGH };
/// How much of its occupier's colour a warzone system keeps with nothing contested; the rest comes in as it's contested.
const WARFARE_CALM_PERCENT = 35;
/// From a calm warzone system to a fully contested one, in a neutral colour as each faction has its own.
pub const WARFARE_RAMP = [_]u32{ color.mix(list_look.NAME, HEAT_NONE, WARFARE_CALM_PERCENT), color.mix(list_look.NAME, HEAT_NONE, 67), list_look.NAME };

const NO_BOX: Rect = .{ .left = 0, .top = 0, .right = 0, .bottom = 0 };

pub const TOGGLE_ORDER = std.enums.values(Toggle);

pub const LAYER_ORDER = std.enums.values(Layer);

/// Beside the metric bar, left to right.
pub const SPAN_ORDER = std.enums.values(TrafficSpan);

/// In the bar along the map's bottom, left to right; Follow sits past a divider, as it moves the map rather than showing more on it.
pub const Toggle = enum { layers, follow };
/// What the Layers menu turns on and off, top to bottom.
pub const Layer = enum { storms, incursions, sov_timers, wormholes, ansiblex, kills, intel, names };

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

/// What drawing a card's frame needs, from an Intel or list card.
const CardFrame = struct {
    box: Rect,
    header: Rect,
    /// Borrows from the card.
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

    /// Fills `rows` under the header; the box keeps one row's room while there are none.
    fn layOut(self: CardShape, areas: Areas, rows: []Rect) CardOutline {
        const right = areas.body.right - CARD_MARGIN;
        const left = right - areas.right_column_width;
        const header: Rect = .{ .left = left, .top = self.top, .right = right, .bottom = self.top + self.header_height };
        for (rows, 0..) |*row, index| {
            const row_top = header.bottom + @as(i32, @intCast(index)) * self.row_height;
            row.* = .{ .left = left, .top = row_top, .right = right, .bottom = row_top + self.row_height };
        }
        const shown_rows: i32 = if (self.is_collapsed) 0 else @intCast(@max(1, rows.len));
        return .{
            .header = header,
            .box = .{ .left = left, .top = self.top, .right = right, .bottom = header.bottom + shown_rows * self.row_height },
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
    /// By place in the map state's intel_rows or kill_rows, as `tab` says; only the first row_count are set.
    rows: [MAX_INTEL_ROWS]Rect = @splat(NO_BOX),
    row_count: usize = 0,
    is_collapsed: bool,
    tab: CardTab = .intel,
    /// Each tab's name in the header, by CardTab, while both can show; empty boxes otherwise.
    tabs: [std.enums.values(CardTab).len]Rect = @splat(NO_BOX),

    /// How many rows fit above `bottom`, at least MIN_INTEL_ROWS so a short window still shows some, and at most MAX_INTEL_ROWS.
    pub fn capacity(top: i32, bottom: i32, header_height: i32, row_height: i32) usize {
        const rows_top = top + header_height;
        const room = bottom - rows_top;
        return @intCast(std.math.clamp(@divTrunc(@max(0, room), row_height), MIN_INTEL_ROWS, MAX_INTEL_ROWS));
    }

    /// With no rows it keeps one row's room to say so.
    pub fn init(areas: Areas, shape: CardShape) IntelCard {
        var card: IntelCard = .{ .box = undefined, .header = undefined, .is_collapsed = shape.is_collapsed };
        card.row_count = if (shape.is_collapsed) 0 else @min(shape.row_count, MAX_INTEL_ROWS);
        const outline = shape.layOut(areas, card.rows[0..card.row_count]);
        card.box = outline.box;
        card.header = outline.header;
        return card;
    }

    pub fn tabAt(self: *const IntelCard, x: i32, y: i32) ?CardTab {
        for (std.enums.values(CardTab), self.tabs) |tab, box| {
            if (box.containsPoint(.{ .x = x, .y = y })) return tab;
        }
        return null;
    }

    fn frame(self: *const IntelCard) CardFrame {
        return .{ .box = self.box, .header = self.header, .rows = self.rows[0..self.row_count], .is_collapsed = self.is_collapsed };
    }

    pub fn hasTabs(self: *const IntelCard) bool {
        return self.tabs[0].right > self.tabs[0].left;
    }

    pub fn rowAt(self: *const IntelCard, x: i32, y: i32) ?usize {
        for (self.rows[0..self.row_count], 0..) |row, index| {
            if (row.containsPoint(.{ .x = x, .y = y })) return index;
        }
        return null;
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
    /// Each hub's name in the header, by Hub; unset on the other cards.
    tabs: [std.enums.values(wormholes.Hub).len]Rect = @splat(NO_BOX),

    /// Down to `bottom`, as many rows as fit, at least one to say there are none.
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

    fn frame(self: *const ListCard) CardFrame {
        return .{ .box = self.box, .header = self.header, .rows = self.rows[0..self.row_count], .is_collapsed = self.is_collapsed };
    }

    pub fn tabAt(self: *const ListCard, x: i32, y: i32) ?wormholes.Hub {
        for (std.enums.values(wormholes.Hub), self.tabs) |hub, box| {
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
};

/// What the cards sized to their text need measured, in pixels, each in the font it's drawn in.
pub const ChromeText = struct {
    title_width: i32,
    title_height: i32,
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
    metric_bar: Rect = NO_BOX,
    metrics: [metric_segments.SEGMENT_ORDER.len]Rect = @splat(NO_BOX),
    toggle_bar: Rect = NO_BOX,
    toggles: [TOGGLE_ORDER.len]Rect = @splat(NO_BOX),
    /// Right of the metric bar; empty while hidden.
    span_bar: Rect = NO_BOX,
    spans: [SPAN_ORDER.len]Rect = @splat(NO_BOX),

    /// Both bottom bars centred, or kept left together where centring would meet the legends or crowd the zoom controls.
    pub fn init(areas: Areas, text: ChromeText) Chrome {
        var chrome: Chrome = .{};
        const body = areas.body;
        const left = body.left + CARD_MARGIN;
        const top = body.top + CARD_MARGIN;
        const title_content = text.title_width + CHEVRON_OFFSET + CHEVRON_SIZE;
        const title_right = @min(left + title_content + 2 * TITLE_PADDING_X, areas.search_box.left - CARD_GAP);
        chrome.title = .{
            .left = left,
            .top = top,
            .right = @max(left, title_right),
            .bottom = top + TITLE_PADDING_TOP + text.title_height + TITLE_PADDING_BOTTOM,
        };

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
        const metric_centred = body.left + @divTrunc(body.width() - metric_width, 2);
        const toggle_centred = body.left + @divTrunc(body.width() - toggle_width, 2);
        const legend_right = if (text.legend_width > 0) left + text.legend_width + CARD_GAP else left;
        // Kept left rather than pushing the legends up a row; a control's width to spare before the zoom controls, as crowding them reads as misplaced.
        const right_limit = areas.zoomStack().left - CARD_GAP - areas.card_height;
        const is_centred = @min(metric_centred, toggle_centred) >= legend_right and @max(metric_centred + metric_width + span_room, toggle_centred + toggle_width) <= right_limit;
        const metric_left = if (is_centred) metric_centred else left;
        const toggle_left = if (is_centred) toggle_centred else left;

        const metric_bottom = body.bottom - CARD_MARGIN;
        chrome.metric_bar = .{
            .left = metric_left,
            .top = metric_bottom - areas.card_height,
            .right = metric_left + metric_width,
            .bottom = metric_bottom,
        };
        segmented.placeButtons(chrome.metric_bar, &metric_widths, segmented.GAP, null, 0, &chrome.metrics);
        if (span_room > 0 and text.shows_spans) {
            const span_left = chrome.metric_bar.right + CARD_GAP;
            chrome.span_bar = .{
                .left = span_left,
                .top = chrome.metric_bar.top,
                .right = chrome.metric_bar.right + span_room,
                .bottom = metric_bottom,
            };
            segmented.placeButtons(chrome.span_bar, &span_widths, segmented.GAP, null, 0, &chrome.spans);
        }
        const toggle_bottom = chrome.metric_bar.top - CARD_GAP;
        chrome.toggle_bar = .{
            .left = toggle_left,
            .top = toggle_bottom - areas.card_height,
            .right = toggle_left + toggle_width,
            .bottom = toggle_bottom,
        };
        segmented.placeButtons(chrome.toggle_bar, &toggle_widths, TOGGLE_GAP, @backingInt(Toggle.follow), TOGGLE_DIVIDER_ROOM, &chrome.toggles);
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
        for (SPAN_ORDER, self.spans) |span, box| {
            if (box.containsPoint(.{ .x = x, .y = y })) return span;
        }
        return null;
    }

    pub fn segmentAt(self: *const Chrome, x: i32, y: i32) ?MetricSegment {
        for (metric_segments.SEGMENT_ORDER, self.metrics) |segment, box| {
            if (box.containsPoint(.{ .x = x, .y = y })) return segment;
        }
        return null;
    }

    pub fn toggleAt(self: *const Chrome, x: i32, y: i32) ?Toggle {
        for (TOGGLE_ORDER, self.toggles) |toggle, box| {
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
        const follow = @backingInt(Toggle.follow);
        return @divTrunc(self.toggles[follow - 1].right + self.toggles[follow].left, 2);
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
pub fn drawIntelCard(canvas: pixel_buffer.Canvas, card: *const IntelCard, hovered_row: ?usize, is_header_hovered: bool) void {
    drawCardFrame(canvas, card.frame(), hovered_row, is_header_hovered);
    for (card.rows[0..card.row_count -| 1]) |row| drawDivider(canvas, card.box.left + ROW_INSET, card.box.right - ROW_INSET, row.bottom - 1);
    drawChevron(canvas, card.header.right - INTEL_PADDING_X - CHEVRON_SIZE, card.header.center().y, !card.is_collapsed);
}

pub fn listRowHeight(line_height: i32) i32 {
    return line_height + 2 * LIST_ROW_PADDING_Y;
}

/// The top of a line `height` tall, centred in `box`.
pub fn centredTop(box: Rect, height: i32) i32 {
    return box.top + @divTrunc(box.height() - height, 2);
}

/// The card, its header's chevron and the divider under the header; a hovered row or header lit.
pub fn drawListCard(canvas: pixel_buffer.Canvas, card: *const ListCard, hovered_row: ?usize, is_header_hovered: bool) void {
    drawCardFrame(canvas, card.frame(), hovered_row, is_header_hovered);
    drawChevron(canvas, card.header.right - INTEL_PADDING_X - CHEVRON_SIZE, card.header.center().y, !card.is_collapsed);
}

/// A list card whose header closes it, with a cross where the others have their chevron.
pub fn drawClosableCard(canvas: pixel_buffer.Canvas, card: *const ListCard, hovered_row: ?usize, is_header_hovered: bool) void {
    drawCardFrame(canvas, card.frame(), hovered_row, is_header_hovered);
    drawGlyphAt(canvas, .off, card.header.right - INTEL_PADDING_X - CHEVRON_SIZE, card.header.center().y, if (is_header_hovered) SEGMENT_TEXT else CARD_MUTED);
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
        .names => map_settings.show_character_names,
    };
}

pub fn stormColor(kind: storms.Kind) u32 {
    return switch (kind) {
        .electric => STORM_ELECTRIC,
        .exotic => STORM_EXOTIC,
        .gamma => STORM_GAMMA,
        .plasma => STORM_PLASMA,
    };
}

pub fn stormEdgeColor(mark: storms.EdgeMark) u32 {
    const shade = stormColor(mark.kind);
    return if (mark.is_core) shade else color.mix(shade, markers.EDGE_LOCAL, STORM_PERIPHERY_PERCENT);
}

/// Its occupier's colour, the stronger the further it's contested; HEAT_NONE outside a warzone.
pub fn warfareColor(system: faction_warfare.System) u32 {
    if (system.occupier == faction_warfare.NO_FACTION) return HEAT_NONE;
    const shade = factionColorOf(system.occupier);
    const percent = WARFARE_CALM_PERCENT + @as(u32, system.contested_percent) * (100 - WARFARE_CALM_PERCENT) / 100;
    return color.mix(shade, HEAT_NONE, percent);
}

/// `place` is an occupier or owner, past NO_FACTION.
pub fn factionColorOf(place: u8) u32 {
    return holder_colors.factionColor(faction_warfare.faction(place).id) orelse list_look.MUTED;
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
pub fn drawMarker(canvas: pixel_buffer.Canvas, x: i32, y: i32, radius: f32, marker_color: u32) void {
    pixel_buffer.fillCircle(canvas, x, y, radius + MARKER_RIM, BACKGROUND);
    pixel_buffer.fillCircle(canvas, x, y, radius, marker_color);
}

/// A diamond, as every other mark on the map is round; drawn twice over, one pixel in, as a single line is too thin to find.
pub fn drawRangeMark(canvas: pixel_buffer.Canvas, x: i32, y: i32, scale: f32) void {
    const size: i32 = @intFromFloat(RANGE_MARK_SIZE * scale);
    for ([_]i32{ size, size - 1 }) |reach| {
        pixel_buffer.drawLine(canvas, x - reach, y, x, y - reach, RANGE);
        pixel_buffer.drawLine(canvas, x, y - reach, x + reach, y, RANGE);
        pixel_buffer.drawLine(canvas, x + reach, y, x, y + reach, RANGE);
        pixel_buffer.drawLine(canvas, x, y + reach, x - reach, y, RANGE);
    }
}

pub fn areaRadius(scale: f32) f32 {
    return AREA_RADIUS * scale;
}

pub fn routeRadius(scale: f32) f32 {
    return ROUTE_RADIUS * scale;
}

pub fn drawRoute(canvas: pixel_buffer.Canvas, mask: *const pixel_buffer.Mask, is_lit: bool) void {
    pixel_buffer.fillMask(canvas, mask, color.withAlpha(ROUTE, if (is_lit) ROUTE_LIT_ALPHA else ROUTE_ALPHA));
}

/// Under the gates' lines, which would fade into a bright view without a background; `mask` holds them LINE_EDGE_RADIUS wide.
pub fn drawLineEdges(canvas: pixel_buffer.Canvas, mask: *const pixel_buffer.Mask) void {
    pixel_buffer.fillMask(canvas, mask, color.withAlpha(BACKGROUND, LINE_EDGE_ALPHA));
}

/// Under a pin's ring at `radius`, as drawLineEdges is under a line.
pub fn drawPinEdge(canvas: pixel_buffer.Canvas, x: i32, y: i32, radius: f32) void {
    pixel_buffer.drawRing(canvas, x, y, radius + PIN_EDGE, markers.RING_THICKNESS + 2 * PIN_EDGE, color.withAlpha(BACKGROUND, LINE_EDGE_ALPHA));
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
pub fn drawZone(canvas: pixel_buffer.Canvas, mask: *const pixel_buffer.Mask, zone: Zone, origin: geometry.Point) void {
    const hatch_alpha = if (zone.is_lit) ZONE_LIT_HATCH_ALPHA else if (zone.has_started) ZONE_RUNNING_HATCH_ALPHA else ZONE_HATCH_ALPHA;
    const rim_alpha = if (zone.is_lit) ZONE_LIT_RIM_ALPHA else if (zone.has_started) ZONE_RUNNING_RIM_ALPHA else ZONE_RIM_ALPHA;
    pixel_buffer.hatchMask(canvas, mask, ZONE_HATCH_SPACING, ZONE_HATCH_WIDTH, origin, color.withAlpha(SOV_TIMER, hatch_alpha));
    pixel_buffer.outlineMask(canvas, mask, ZONE_RIM_THICKNESS, color.withAlpha(SOV_TIMER, rim_alpha));
}

/// Dots that move with the map, so a drag shows even over an empty stretch.
pub fn drawGrid(canvas: pixel_buffer.Canvas, area: Rect, view: layout.View) void {
    const start_x = area.left + @mod(@as(i32, @intFromFloat(view.pan_x)), GRID_SPACING);
    const start_y = area.top + @mod(@as(i32, @intFromFloat(view.pan_y)), GRID_SPACING);
    var y = start_y;
    while (y < area.bottom) : (y += GRID_SPACING) {
        var x = start_x;
        while (x < area.right) : (x += GRID_SPACING) {
            pixel_buffer.fillBox(canvas, .fromSized(.{ .left = x, .top = y, .width = 1, .height = 1 }), GRID_DOT);
        }
    }
}

/// Behind the selected system's marker.
pub fn drawFocusMark(canvas: pixel_buffer.Canvas, x: i32, y: i32, radius: f32) void {
    pixel_buffer.fillCircle(canvas, x, y, radius, FOCUS_MARK);
}

/// A card holding text, the Intel card or a legend, drawn like the bars so the map's controls match.
pub fn drawCard(canvas: pixel_buffer.Canvas, box: Rect) void {
    drawControl(canvas, box, CONTROL_FILL, null);
}

/// A one-pixel line across a card at `y`, between its rows or under a heading.
pub fn drawDivider(canvas: pixel_buffer.Canvas, left: i32, right: i32, y: i32) void {
    pixel_buffer.fillBox(canvas, .{ .left = left, .top = y, .right = right, .bottom = y + 1 }, CONTROL_DIVIDER);
}

/// The title, like the dialog's profile menu button; `accent` is set while it's hovered or its list is open.
pub fn drawTitleCard(canvas: pixel_buffer.Canvas, box: Rect, accent: ?u32) void {
    drawControl(canvas, box, CONTROL_FILL, accent);
}

/// The search box, like the dialog's text fields; `accent` is set while it's hovered or has the keyboard.
pub fn drawSearchCard(canvas: pixel_buffer.Canvas, box: Rect, is_open: bool, accent: ?u32) void {
    drawControl(canvas, box, CONTROL_FILL, accent);
    const y = box.center().y;
    drawGlyphAt(canvas, .search, box.left + SEARCH_GLYPH_X, y, if (is_open) SEGMENT_TEXT else CARD_MUTED);
}

/// The always on top pin, like the dialog's icon buttons; `on_accent` is set while it's on and `hover_accent` while it's hovered.
pub fn drawPinButton(canvas: pixel_buffer.Canvas, box: Rect, on_accent: ?u32, hover_accent: ?u32) void {
    drawControl(canvas, box, if (hover_accent != null) CONTROL_HOVER else CONTROL_FILL, hover_accent);
    drawMapControlGlyph(canvas, box, .always_on_top, on_accent orelse CARD_MUTED);
}

/// Layers gets two stacked sheets, lit while its menu is open; Follow a crosshair in the active client's colour, grey while it's off.
pub fn drawToggleMark(canvas: pixel_buffer.Canvas, box: Rect, toggle: Toggle, is_on: bool, active_color: u32) void {
    const x = box.left + TOGGLE_PADDING_X + TOGGLE_MARK_X;
    const y = box.center().y;
    switch (toggle) {
        .follow => drawGlyphAt(canvas, .crosshair, x, y, if (is_on) active_color else CARD_MUTED),
        .layers => drawGlyphAt(canvas, .layers, x, y, if (is_on) list_look.NAME else CARD_MUTED),
    }
}

/// Between Follow and the toggles before it.
pub fn drawToggleDivider(canvas: pixel_buffer.Canvas, bar: Rect, x: i32) void {
    const inset = segmented.BAR_INSET + TOGGLE_DIVIDER_INSET;
    pixel_buffer.fillBox(canvas, .{ .left = x, .top = bar.top + inset, .right = x + 1, .bottom = bar.bottom - inset }, CONTROL_DIVIDER);
}

/// Points down while what it heads is closed, or up while it's open.
pub fn drawChevron(canvas: pixel_buffer.Canvas, x: i32, y: i32, is_open: bool) void {
    drawGlyphAt(canvas, if (is_open) .chevron_up else .chevron_down, x, y, CARD_MUTED);
}

/// The zoom controls as one control, with dividers between them and the hovered one lit like a bar's segment.
pub fn drawZoomStack(canvas: pixel_buffer.Canvas, areas: Areas, hovered: ?MapControl) void {
    drawControl(canvas, areas.zoomStack(), CONTROL_FILL, null);
    for ([_]MapControl{ .zoom_in, .zoom_out, .fit }) |control| {
        const box = areas.mapControlBox(control);
        const inner = box.inset(CARD_BORDER_WIDTH);
        if (hovered == control) segmented.fillButton(canvas, box.inset(segmented.BAR_INSET), SEGMENT_HOVER);
        if (control != .fit) drawDivider(canvas, inner.left, inner.right, box.bottom - 1);
        drawMapControlGlyph(canvas, box, control, SEGMENT_TEXT);
    }
}

/// A legend row's swatch, `line_height` tall around its middle: solid like a marker, or tinted inside a rim like an area.
pub fn drawLegendSwatch(canvas: pixel_buffer.Canvas, left: i32, top: i32, line_height: i32, shade: u32, is_area: bool) void {
    const swatch_top = top + @divTrunc(line_height - LEGEND_SWATCH_SIZE, 2);
    const swatch: Rect = .fromSized(.{ .left = left, .top = swatch_top, .width = LEGEND_SWATCH_SIZE, .height = LEGEND_SWATCH_SIZE });
    if (is_area) {
        popup_look.drawBorderedBox(canvas, swatch, LEGEND_SWATCH_RADIUS, color.mix(shade, CONTROL_FILL, LEGEND_AREA_TINT_PERCENT), shade);
    } else {
        pixel_buffer.fillRoundedBox(canvas, swatch, LEGEND_SWATCH_RADIUS, shade);
    }
}

/// Between the legend card's sections, at `y`, set in like the Intel card's.
pub fn drawLegendDivider(canvas: pixel_buffer.Canvas, card: Rect, y: i32) void {
    drawDivider(canvas, card.left + ROW_INSET, card.right - ROW_INSET, y);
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

/// From a marker's centre to its client tag; `reach` is how far the rings around the marker go.
pub fn clientTagOffset(reach: f32) i32 {
    return @max(CLIENT_TAG_OFFSET, @as(i32, @intFromFloat(@ceil(reach))) + CLIENT_TAG_LEAD);
}

/// From just outside the rings `reach` around the marker at `x`,`y` to its tag's `box`.
pub fn drawClientLead(canvas: pixel_buffer.Canvas, x: i32, y: i32, reach: f32, box: Rect, tag_color: u32) void {
    const to_x = if (box.left > x) box.left else box.right - 1;
    const to_y = box.center().y;
    const delta_x: f32 = @floatFromInt(to_x - x);
    const delta_y: f32 = @floatFromInt(to_y - y);
    const length = @sqrt(delta_x * delta_x + delta_y * delta_y);
    if (length <= reach) return;
    const from_x = x + @as(i32, @intFromFloat(@round(delta_x * reach / length)));
    const from_y = y + @as(i32, @intFromFloat(@round(delta_y * reach / length)));
    pixel_buffer.drawLine(canvas, from_x, from_y, to_x, to_y, tag_color);
}

/// Stepped up then down from beside the marker until its chip clears `taken`, as names mostly sit below; null when no step fits `area`.
pub fn clientTagBox(area: Rect, x: i32, y: i32, offset: i32, width: i32, height: i32, taken: []const Rect) ?Rect {
    const right_left = x + offset;
    const left = if (right_left + width <= area.right) right_left else x - offset - width;
    const centred_top = y - @divTrunc(height, 2);
    const step = height + CLIENT_TAG_GAP;
    for (0..2 * CLIENT_TAG_STEPS + 1) |attempt| {
        const distance: i32 = @intCast((attempt + 1) / 2);
        const top = if (attempt % 2 == 1) centred_top - distance * step else centred_top + distance * step;
        const box: Rect = .fromSized(.{ .left = left, .top = top, .width = width, .height = height });
        if (!area.contains(box)) continue;
        if (!layout.chipBox(box).overlapsAny(taken)) return box;
    }
    return null;
}

/// How warm `value` looks beside the busiest system shown, `peak`; a square root, so a quiet system isn't lost next to Jita.
pub fn heatColor(value: u32, peak: u32) u32 {
    if (value == 0 or peak == 0) return HEAT_NONE;
    const percent: u32 = @intFromFloat(heatShare(value, peak) * 100);
    return color.mix(HEAT_HIGH, HEAT_LOW, percent);
}

/// Warm where NPC kills rose on the hour, cool where they fell, by the largest change shown, `peak`.
pub fn deltaColor(delta: i32, peak: u32) u32 {
    if (delta == 0 or peak == 0) return HEAT_NONE;
    if (delta > 0) return heatColor(@intCast(delta), peak);
    const percent: u32 = @intFromFloat(heatShare(@abs(delta), peak) * 100);
    return color.mix(DROP_HIGH, DROP_LOW, percent);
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

/// Pans a ping whose ring would reach under `covered` or off the panel to the map's middle left of the cards; null when it shows whole.
pub fn revealedView(view: layout.View, areas: Areas, covered: []const Rect, x: i32, y: i32) ?layout.View {
    const reach: i32 = @intFromFloat(@ceil(RIPPLE_END_RADIUS * markerScale(view.zoom)));
    const ring: Rect = .{ .left = x - reach, .top = y - reach, .right = x + reach, .bottom = y + reach };
    if (!ring.overlapsAny(covered) and areas.body.contains(ring)) return null;
    const free_right = if (areas.right_column_width > 0) @max(areas.map.left, areas.search_box.left - CARD_GAP) else areas.map.right;
    const target_x = @divTrunc(areas.map.left + free_right, 2);
    const target_y = areas.map.center().y;
    return view.panned(areas.map, @floatFromInt(target_x - x), @floatFromInt(target_y - y));
}

pub fn drawRipple(canvas: pixel_buffer.Canvas, x: i32, y: i32, ripple: Ripple, scale: f32, ring_color: u32) void {
    pixel_buffer.drawRing(canvas, x, y, ripple.radius * scale, RIPPLE_THICKNESS, color.withAlpha(ring_color, ripple.alpha));
}

/// Dashed, so it doesn't read as a gate, ending in a ring for the far side, which isn't on the map.
pub fn drawPortal(canvas: pixel_buffer.Canvas, node: layout.Node, portal: layout.Portal, portal_color: u32) void {
    const delta_x: f32 = @floatFromInt(portal.x - node.x);
    const delta_y: f32 = @floatFromInt(portal.y - node.y);
    for (0..PORTAL_DASHES) |dash| {
        const start: f32 = @as(f32, @floatFromInt(2 * dash)) / (2 * PORTAL_DASHES - 1);
        const end: f32 = @as(f32, @floatFromInt(2 * dash + 1)) / (2 * PORTAL_DASHES - 1);
        pixel_buffer.drawLine(canvas, node.x + @as(i32, @intFromFloat(@round(delta_x * start))), node.y + @as(i32, @intFromFloat(@round(delta_y * start))), node.x + @as(i32, @intFromFloat(@round(delta_x * end))), node.y + @as(i32, @intFromFloat(@round(delta_y * end))), portal_color);
    }
    pixel_buffer.drawRing(canvas, portal.x, portal.y, PORTAL_RING_RADIUS, markers.RING_THICKNESS, portal_color);
}

/// An Ansiblex gate between two systems shown, arched off the gates' straight lines and dashed; one gate each way draws the same arc.
pub fn drawBridge(canvas: pixel_buffer.Canvas, map_layout: *const layout.Layout, first_index: NodeIndex, second_index: NodeIndex, bridge_color: u32) void {
    const low = @min(first_index.toInt(), second_index.toInt());
    const high = @max(first_index.toInt(), second_index.toInt());
    const delta_x: f32 = @floatFromInt(map_layout.nodes[high].x - map_layout.nodes[low].x);
    const delta_y: f32 = @floatFromInt(map_layout.nodes[high].y - map_layout.nodes[low].y);
    const edge: layout.Edge = .{
        .first_index = .fromInt(low),
        .second_index = .fromInt(high),
        .kind = .between_regions,
        .bend = @sqrt(delta_x * delta_x + delta_y * delta_y) * BRIDGE_BEND_SHARE,
    };
    var points: [BRIDGE_SAMPLES + 1][2]f32 = undefined;
    for (&points, 0..) |*point, step| point.* = map_layout.edgePlace(edge, @as(f32, @floatFromInt(step)) / BRIDGE_SAMPLES);
    drawDashed(canvas, &points, bridge_color);
}

/// A small triangle up and to the right of the system, pointing at it, fading as `freshness_percent` falls.
pub fn drawKillMark(canvas: pixel_buffer.Canvas, x: i32, y: i32, scale: f32, freshness_percent: u8) void {
    const alpha: u8 = @intCast(KILL_MIN_ALPHA + (255 - KILL_MIN_ALPHA) * @as(u32, @min(freshness_percent, 100)) / 100);
    const shade = color.withAlpha(KILL, alpha);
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
pub fn drawAvoidMark(canvas: pixel_buffer.Canvas, x: i32, y: i32) void {
    pixel_buffer.drawLine(canvas, x - AVOID_MARK_SIZE, y - AVOID_MARK_SIZE, x + AVOID_MARK_SIZE, y + AVOID_MARK_SIZE, AVOID);
    pixel_buffer.drawLine(canvas, x - AVOID_MARK_SIZE, y + AVOID_MARK_SIZE, x + AVOID_MARK_SIZE, y - AVOID_MARK_SIZE, AVOID);
}

/// Corners only until the timer starts; drawn twice over, one pixel in, as a single line is too thin to find.
pub fn drawTimerMark(canvas: pixel_buffer.Canvas, x: i32, y: i32, scale: f32, has_started: bool) void {
    const size: i32 = @intFromFloat(TIMER_MARK_SIZE * scale);
    const corner: i32 = if (has_started) size else @intFromFloat(TIMER_CORNER_LENGTH * scale);
    for ([_]i32{ size, size - 1 }) |reach| {
        for ([_]i32{ -1, 1 }) |side_x| {
            for ([_]i32{ -1, 1 }) |side_y| {
                const corner_x = x + side_x * reach;
                const corner_y = y + side_y * reach;
                pixel_buffer.drawLine(canvas, corner_x, corner_y, corner_x - side_x * corner, corner_y, SOV_TIMER);
                pixel_buffer.drawLine(canvas, corner_x, corner_y, corner_x, corner_y - side_y * corner, SOV_TIMER);
            }
        }
    }
}

pub fn regionRangeColor(systems_in_range: u16) u32 {
    return if (systems_in_range > 0) RANGE else OUT_OF_RANGE;
}

/// The card, a hovered row or header lit, and the divider under the header.
fn drawCardFrame(canvas: pixel_buffer.Canvas, card: CardFrame, hovered_row: ?usize, is_header_hovered: bool) void {
    drawCard(canvas, card.box);
    const inner_left = card.box.left + ROW_INSET;
    const inner_right = card.box.right - ROW_INSET;
    if (is_header_hovered) pixel_buffer.fillRoundedBox(canvas, rowHighlight(card.header, inner_left, inner_right), segmented.RADIUS, SEGMENT_HOVER);
    if (hovered_row) |index| {
        if (index < card.rows.len) pixel_buffer.fillRoundedBox(canvas, rowHighlight(card.rows[index], inner_left, inner_right), segmented.RADIUS, SEGMENT_HOVER);
    }
    if (!card.is_collapsed) drawDivider(canvas, inner_left, inner_right, card.header.bottom - 1);
}

fn drawMapControlGlyph(canvas: pixel_buffer.Canvas, box: Rect, control: MapControl, glyph_color: u32) void {
    const glyph: glyphs.Glyph = switch (control) {
        .zoom_in => .add,
        .zoom_out => .minus,
        .fit => .fit,
        .always_on_top => .pin,
    };
    const center = box.center();
    drawGlyphAt(canvas, glyph, center.x, center.y, glyph_color);
}

/// Dashes carry on across the corners between `points`.
fn drawDashed(canvas: pixel_buffer.Canvas, points: []const [2]f32, line_color: u32) void {
    if (points.len < 2) return;
    var is_dash = true;
    var run_left = BRIDGE_DASH_LENGTH;
    for (points[0 .. points.len - 1], points[1..]) |from, to| {
        const delta_x = to[0] - from[0];
        const delta_y = to[1] - from[1];
        const length = @sqrt(delta_x * delta_x + delta_y * delta_y);
        if (length == 0) continue;
        var travelled: f32 = 0;
        while (length - travelled > run_left) {
            const next = travelled + run_left;
            if (is_dash) drawPart(canvas, from, delta_x / length, delta_y / length, travelled, next, line_color);
            travelled = next;
            is_dash = !is_dash;
            run_left = if (is_dash) BRIDGE_DASH_LENGTH else BRIDGE_GAP_LENGTH;
        }
        if (is_dash) drawPart(canvas, from, delta_x / length, delta_y / length, travelled, length, line_color);
        run_left -= length - travelled;
    }
}

/// From `start` to `end` pixels along the direction `unit_x`, `unit_y` out of `from`.
fn drawPart(canvas: pixel_buffer.Canvas, from: [2]f32, unit_x: f32, unit_y: f32, start: f32, end: f32, line_color: u32) void {
    pixel_buffer.drawLineExact(canvas, from[0] + unit_x * start, from[1] + unit_y * start, from[0] + unit_x * end, from[1] + unit_y * end, line_color);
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

/// Its border takes `accent` while lit, as the dialog's controls do on hover.
fn drawControl(canvas: pixel_buffer.Canvas, box: Rect, fill: u32, accent: ?u32) void {
    popup_look.drawBorderedBox(canvas, box, palette.RADIUS, fill, accent orelse CONTROL_BORDER);
}

/// Centred on `x`,`y`.
fn drawGlyphAt(canvas: pixel_buffer.Canvas, glyph: glyphs.Glyph, x: i32, y: i32, glyph_color: u32) void {
    glyphs.draw(canvas, glyph, x - @divTrunc(glyphs.SIZE, 2), y - @divTrunc(glyphs.SIZE, 2), glyph_color);
}

fn securityScale() [SECURITY_SCALE_STEPS]u32 {
    var scale: [SECURITY_SCALE_STEPS]u32 = undefined;
    for (&scale, 0..) |*shade, index| {
        const tenths: i8 = @as(i8, @intCast(index)) - SECURITY_SCALE_STEPS / 2;
        shade.* = security.securityColor(tenths);
    }
    return scale;
}

fn heatShare(value: u32, peak: u32) f32 {
    return @sqrt(@as(f32, @floatFromInt(@min(value, peak))) / @as(f32, @floatFromInt(peak)));
}

const testing = std.testing;

const TEST_AREA: Rect = .{ .left = 0, .top = 20, .right = 760, .bottom = 530 };

/// A panel with no title bar, its body at the corner.
fn sized(width: i32, height: i32) Rect {
    return .{ .left = 0, .top = 0, .right = width, .bottom = height };
}

fn testChromeText(title_width: i32) ChromeText {
    return .{ .title_width = title_width, .title_height = 20, .metric_widths = @splat(40), .toggle_widths = @splat(50) };
}

test "a warzone system grows stronger in its occupier's colour as it's contested" {
    try testing.expectEqual(HEAT_NONE, warfareColor(.{}));
    const calm = warfareColor(.{ .occupier = 1 });
    const contested = warfareColor(.{ .occupier = 1, .contested_percent = 100 });
    try testing.expectEqual(factionColorOf(1), contested);
    try testing.expect(calm != contested and calm != HEAT_NONE);
}

test "a rise in NPC kills is warm, a fall cool, and none quiet" {
    try testing.expectEqual(HEAT_NONE, deltaColor(0, 10));
    try testing.expectEqual(HEAT_HIGH, deltaColor(10, 10));
    try testing.expectEqual(DROP_HIGH, deltaColor(-10, 10));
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
    const text: ChromeText = .{ .title_width = 169, .title_height = 22, .metric_widths = .{ 49, 26, 58, 39, 22, 18 }, .toggle_widths = .{ 44, 37 } };
    const width = panels.MapPanel.min_width;
    const height = panels.MapPanel.min_height;
    const areas: Areas = .init(.{ .left = 0, .top = palette.TITLE_BAR_HEIGHT, .right = width, .bottom = height }, palette.CONTROL_HEIGHT, true);
    const chrome: Chrome = .init(areas, text);
    const zoom = areas.zoomStack();
    try testing.expect(chrome.toggle_bar.right <= zoom.left - CARD_GAP);
    try testing.expect(chrome.metric_bar.right <= zoom.left - CARD_GAP);
    try testing.expectEqual(chrome.metric_bar.top - CARD_GAP, chrome.toggle_bar.bottom);
    const card: IntelCard = .init(areas, .{
        .top = areas.intelTop(),
        .header_height = intelHeaderHeight(areas.card_height),
        .row_height = intelRowHeight(17),
        .row_count = MIN_INTEL_ROWS,
    });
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
        const card: IntelCard = .init(areas, .{
            .top = areas.intelTop(),
            .header_height = intelHeaderHeight(areas.card_height),
            .row_height = intelRowHeight(14),
            .row_count = 3,
        });
        try testing.expectEqual(areas.search_box.left, card.box.left);
        try testing.expectEqual(areas.search_box.right, card.box.right);
    }
}

test "the Intel card fits what it can above the map controls, between two and six rows" {
    const row_height = intelRowHeight(14);
    const tall: Areas = .init(sized(800, 1200), 22, true);
    try testing.expectEqual(MAX_INTEL_ROWS, IntelCard.capacity(tall.intelTop(), tall.sideBottom(), intelHeaderHeight(tall.card_height), row_height));
    const short: Areas = .init(sized(800, 240), 22, true);
    try testing.expectEqual(MIN_INTEL_ROWS, IntelCard.capacity(short.intelTop(), short.sideBottom(), intelHeaderHeight(short.card_height), row_height));
    const fitting: Areas = .init(sized(800, 600), 22, true);
    const capacity = IntelCard.capacity(fitting.intelTop(), fitting.sideBottom(), intelHeaderHeight(fitting.card_height), row_height);
    const card: IntelCard = .init(fitting, .{
        .top = fitting.intelTop(),
        .header_height = intelHeaderHeight(fitting.card_height),
        .row_height = row_height,
        .row_count = capacity,
    });
    try testing.expect(card.box.bottom <= fitting.mapControlBox(.always_on_top).top - CARD_GAP);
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
        .row_count = 4,
        .is_collapsed = true,
    });
    try testing.expectEqual(collapsed.header, collapsed.box);
    try testing.expectEqual(0, collapsed.row_count);
    const empty: IntelCard = .init(areas, .{ .top = areas.intelTop(), .header_height = header_height, .row_height = 40 });
    try testing.expectEqual(empty.header.bottom + 40, empty.box.bottom);
    const listed: IntelCard = .init(areas, .{ .top = areas.intelTop(), .header_height = header_height, .row_height = 40, .row_count = 3 });
    try testing.expectEqual(2, listed.rowAt(listed.rows[2].left, listed.rows[2].top));
    try testing.expectEqual(null, listed.rowAt(listed.header.left, listed.header.top));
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
    try testing.expectApproxEqAbs(@as(f32, 500), @as(f32, @floatFromInt(chrome.metric_bar.left + chrome.metric_bar.right)) / 2, 1);
    for (metric_segments.SEGMENT_ORDER, chrome.metrics) |segment, box| {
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
    try testing.expectApproxEqAbs(@as(f32, 500), @as(f32, @floatFromInt(chrome.metric_bar.left + chrome.metric_bar.right)) / 2, 1);
    for (SPAN_ORDER, chrome.spans) |span, box| try testing.expectEqual(span, chrome.spanAt(box.left, box.top));
    try testing.expect(chrome.hasBarAt(chrome.span_bar.left, chrome.span_bar.top));

    text.shows_spans = false;
    const hidden: Chrome = .init(areas, text);
    try testing.expectEqual(null, hidden.spanAt(chrome.spans[0].left, chrome.spans[0].top));
    try testing.expectEqual(chrome.metric_bar, hidden.metric_bar);
    try testing.expectEqual(chrome.toggle_bar, hidden.toggle_bar);
}

test "the title card stops short of the search box" {
    const areas: Areas = .init(sized(700, 700), 22, false);
    const chrome: Chrome = .init(areas, testChromeText(2000));
    try testing.expectEqual(areas.search_box.left - CARD_GAP, chrome.title.right);
}

test "the toggle bar sits on the metric bar clear of the zoom controls, with Follow past its divider" {
    const areas: Areas = .init(sized(560, 700), 22, false);
    const chrome: Chrome = .init(areas, testChromeText(80));
    try testing.expectEqual(chrome.metric_bar.top - CARD_GAP, chrome.toggle_bar.bottom);
    try testing.expectEqual(Rect{ .left = @min(chrome.metric_bar.left, chrome.toggle_bar.left), .top = chrome.toggle_bar.top, .right = @max(chrome.metric_bar.right, chrome.toggle_bar.right), .bottom = chrome.metric_bar.bottom }, chrome.bottomBars());
    try testing.expect(chrome.toggle_bar.right <= areas.zoomStack().left - CARD_GAP);
    for (TOGGLE_ORDER, chrome.toggles) |toggle, box| try testing.expectEqual(toggle, chrome.toggleAt(box.left, box.top));
    const divider = chrome.toggleDividerX();
    try testing.expect(divider > chrome.toggles[@backingInt(Toggle.layers)].right);
    try testing.expect(divider < chrome.toggles[@backingInt(Toggle.follow)].left);
}

test "the bottom bars are centred with room to spare, and keep to the left together without it" {
    const wide: Areas = .init(sized(1000, 700), 22, false);
    const centred: Chrome = .init(wide, testChromeText(80));
    try testing.expect(@abs(wide.body.right - centred.toggle_bar.right - centred.toggle_bar.left) <= 1);
    try testing.expect(@abs(wide.body.right - centred.metric_bar.right - centred.metric_bar.left) <= 1);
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

test "the security scale runs from -1.0 to 1.0" {
    try testing.expectEqual(security.securityColor(-10), SECURITY_SCALE[0]);
    try testing.expectEqual(security.securityColor(0), SECURITY_SCALE[10]);
    try testing.expectEqual(security.securityColor(10), SECURITY_SCALE[20]);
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

test "a client tag sits beside its marker, flips at the edge, and steps clear of another" {
    const beside = clientTagBox(TEST_AREA, 100, 100, CLIENT_TAG_OFFSET, 60, 14, &.{}).?;
    try testing.expect(beside.left > 100);
    const flipped = clientTagBox(TEST_AREA, 750, 100, CLIENT_TAG_OFFSET, 60, 14, &.{}).?;
    try testing.expect(flipped.right < 750);
    const stepped = clientTagBox(TEST_AREA, 100, 100, CLIENT_TAG_OFFSET, 60, 14, &.{beside}).?;
    try testing.expect(!stepped.overlaps(beside));
    try testing.expect(clientTagBox(.{ .left = 0, .top = 0, .right = 200, .bottom = 10 }, 100, 5, CLIENT_TAG_OFFSET, 60, 14, &.{}) == null);
}

test "a client tag blocked beside its marker tries above before below" {
    const beside = clientTagBox(TEST_AREA, 100, 100, CLIENT_TAG_OFFSET, 60, 14, &.{}).?;
    const stepped = clientTagBox(TEST_AREA, 100, 100, CLIENT_TAG_OFFSET, 60, 14, &.{beside}).?;
    try testing.expect(stepped.bottom <= beside.top);
    const below = clientTagBox(TEST_AREA, 100, TEST_AREA.top + 4, CLIENT_TAG_OFFSET, 60, 14, &.{}).?;
    try testing.expect(below.top > TEST_AREA.top + 4);
}

test "a client tag keeps its chip's padding from a name, not just its text" {
    const beside = clientTagBox(TEST_AREA, 100, 100, CLIENT_TAG_OFFSET, 60, 14, &.{}).?;
    const name: Rect = .{ .left = beside.left, .top = beside.bottom + 1, .right = beside.right, .bottom = beside.bottom + 15 };
    const moved = clientTagBox(TEST_AREA, 100, 100, CLIENT_TAG_OFFSET, 60, 14, &.{name}).?;
    try testing.expect(!std.meta.eql(moved, beside));
}

test "a client tag steps out past wide rings, and never closer than usual" {
    try testing.expectEqual(CLIENT_TAG_OFFSET, clientTagOffset(2));
    try testing.expectEqual(16 + CLIENT_TAG_LEAD, clientTagOffset(15.5));
}

test "heat grows with the value and rests on the quiet colour at zero" {
    try testing.expectEqual(HEAT_NONE, heatColor(0, 100));
    try testing.expectEqual(HEAT_NONE, heatColor(0, 0));
    try testing.expectEqual(HEAT_HIGH | 0xFF000000, heatColor(100, 100));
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

test "a ping under the side cards pans left of them, and one in the clear stays put" {
    const areas: Areas = .init(sized(800, 600), 30, true);
    const card: Rect = .{ .left = areas.search_box.left, .top = areas.intelTop(), .right = areas.body.right - CARD_MARGIN, .bottom = 400 };
    const covered = [_]Rect{card};
    try testing.expectEqual(null, revealedView(.{}, areas, &covered, 200, 300));
    const moved = revealedView(.{}, areas, &covered, card.left + 20, 300).?;
    const moved_x = card.left + 20 + @as(i32, @intFromFloat(moved.pan_x));
    try testing.expect(moved_x < card.left - CARD_GAP);
}

test "a storm's periphery gates are fainter than its core's" {
    const core = stormEdgeColor(.{ .kind = .plasma, .is_core = true });
    try testing.expectEqual(STORM_PLASMA, core);
    try testing.expect(stormEdgeColor(.{ .kind = .plasma, .is_core = false }) != core);
}

test "a centred line with an odd gap left sits a pixel nearer the top" {
    try testing.expectEqual(13, centredTop(.{ .left = 0, .top = 10, .right = 50, .bottom = 21 }, 4));
}
