//! Draws the Map Panel's frame from what it shows; nothing here changes the map's state.
const std = @import("std");
const overlay_bitmap = @import("../../platform/overlay_bitmap.zig");
const geometry = @import("../../util/geometry.zig");
const config_mod = @import("../../config.zig");
const types = @import("../../config/types.zig");
const history = @import("../../notifications/history.zig");
const fonts_mod = @import("fonts.zig");
const label_sprites_mod = @import("label_sprites.zig");
const legend_card = @import("legend_card.zig");
const scene_mod = @import("scene.zig");
const cards = @import("cards.zig");
const client_pins = @import("client_pins.zig");
const coloring = @import("coloring.zig");
const look = @import("look.zig");
const metric_segments = @import("metric_segments.zig");
const ownership = @import("ownership.zig");
const popups = @import("popups.zig");
const marks = @import("marks.zig");
const search = @import("search.zig");
const state_mod = @import("state.zig");
const text_mod = @import("text.zig");
const tooltips = @import("tooltips.zig");
const panel_chrome = @import("../panel_chrome.zig");
const segmented = @import("../segmented.zig");
const popup_menu = @import("../popup_menu.zig");
const universe = @import("../../map/universe.zig");
const layout_mod = @import("../../map/layout.zig");
const stats_mod = @import("../../map/stats.zig");
const activity_mod = @import("../../map/activity.zig");
const storms_mod = @import("../../map/storms.zig");
const incursions_mod = @import("../../map/incursions.zig");
const campaigns_mod = @import("../../map/campaigns.zig");
const wormholes = @import("../../map/wormholes.zig");
const faction_warfare = @import("../../map/faction_warfare.zig");
const sov_hubs = @import("../../map/sov_hubs.zig");
const evestars = @import("../../map/evestars.zig");
const zkill = @import("../../map/zkill.zig");
const intel_pins = @import("../../map/intel_pins.zig");
const security = @import("../../map/security.zig");
const markers = @import("../../map/markers.zig");
const fixed_text = @import("../../util/fixed_text.zig");
const pixel_buffer = @import("../../util/pixel_buffer.zig");
const log = @import("../../log.zig");

const Activity = activity_mod.Activity;
const Font = panel_chrome.Font;
const OverlayBitmap = overlay_bitmap.OverlayBitmap;
const Writer = panel_chrome.Writer;
const Rect = geometry.Rect;
const AvoidList = evestars.AvoidList;
const Kills = zkill.Kills;
const Campaigns = campaigns_mod.Campaigns;
const ConstellationIndex = universe.ConstellationIndex;
const LabelSprites = label_sprites_mod.LabelSprites;
const FixedText = fixed_text.FixedText;
const Incursions = incursions_mod.Incursions;
const MapColors = config_mod.MapColors;
const MapFonts = fonts_mod.MapFonts;
const MapMetric = types.MapMetric;
const MapPaint = coloring.MapPaint;
const MapState = state_mod.MapState;
const MetricSegment = metric_segments.MetricSegment;
const NodeIndex = layout_mod.NodeIndex;
const RegionIndex = universe.RegionIndex;
const Scene = scene_mod.Scene;
const Storms = storms_mod.Storms;
const SystemIndex = universe.SystemIndex;
const SystemStats = stats_mod.SystemStats;
const TrafficSpan = types.TrafficSpan;
const slog = log.Scoped("map_panel");

/// One legend each for the jump range, the metric, the storms and the incursions.
const MAX_LEGENDS = 4;
/// Between a marker and the ring its client's pin gives it, which stands in for its dark rim.
const PIN_RIM: f32 = 1.5;
const HALO_OFFSETS = [_][2]i32{ .{ -1, 0 }, .{ 1, 0 }, .{ 0, -1 }, .{ 0, 1 } };

/// What a render measures for the next hit test.
pub const Measured = struct {
    /// Borrowed for one render.
    popup: *popup_menu.PopupMenu,
    /// Borrowed for one render.
    search_stops: *search.Stops,
};

/// Top to bottom.
const Legends = struct {
    buffer: [MAX_LEGENDS]text_mod.Legend = undefined,
    count: usize = 0,

    fn add(self: *Legends, legend: text_mod.Legend) void {
        self.buffer[self.count] = legend;
        self.count += 1;
    }

    fn slice(self: *const Legends) []const text_mod.Legend {
        return self.buffer[0..self.count];
    }
};

/// What a render works out from its scene once, for measuring the cards and then drawing.
pub const Prepared = struct {
    paint: MapPaint,
    legends: Legends,

    /// What a centred toggle bar keeps clear of; still the region view's legends in New Eden, so the bars don't move.
    pub fn legendCardWidth(self: *const Prepared, writer: *Writer, fonts: legend_card.Fonts) i32 {
        return legend_card.cardWidth(writer, self.legends.slice(), fonts);
    }
};

/// What follows a system's name.
const LabelSuffix = struct {
    /// Borrows from the buffer passed to labelSuffix.
    text: []const u8,
    color: u32,
};

/// One render's drawing.
pub const Painter = struct {
    /// Borrowed for one render.
    state: *const MapState,
    /// Borrowed for one render.
    config: *const config_mod.Config,
    /// `config`'s as its theme shows them, for what's on the map; borrowed for one render.
    colors: *const MapColors,
    areas: look.Areas,
    has_eve_stars: bool,
    /// Over a clear bitmap: only what's on the map, without the grid, controls, cards and tooltips.
    is_map_only: bool,
    /// Null while the menu's closed.
    menu: ?popups.OpenMenu,
    /// look.spinnerStepAt's, while the map waits for its spread; null otherwise.
    spinner_step: ?usize,
    /// The caller's; draws the names on the map.
    label_sprites: *LabelSprites,
    /// The caller's; shapes the region dividers, storms, incursions, sov timer zones, routes and lines' dark edges, kept between frames.
    mask: *?pixel_buffer.Mask,

    /// The map under the cards and controls, with `bitmap` begun and `writer` drawing into it; `allocator` makes `mask` when it's missing or the wrong size.
    pub fn drawBody(self: *const Painter, allocator: std.mem.Allocator, bitmap: *const OverlayBitmap, writer: *Writer, scene: Scene, prepared: *const Prepared, fonts: ?MapFonts, now_ms: u64) void {
        const canvas = bitmap.canvas();
        if (!self.is_map_only) look.drawGrid(canvas, self.areas.body, if (self.state.is_picking_region) .{} else self.state.layout.view, self.colors.grid_dot_color);
        if (self.state.is_picking_region) {
            self.drawOverview(allocator, canvas, scene);
        } else {
            self.drawMap(allocator, canvas, scene, &prepared.paint, now_ms);
        }

        const loaded = fonts orelse return;
        if (self.state.is_picking_region) {
            self.drawOverviewLabels(writer, loaded.label_font);
            self.drawPins(canvas, writer, loaded);
        } else {
            self.drawRegionLabels(writer, loaded.title_font);
            self.drawJumpRowLabels(writer, loaded.title_font);
            self.drawLabels(bitmap, writer, scene, loaded.label_font, now_ms);
            self.drawPins(canvas, writer, loaded);
        }
    }

    /// The whole panel but its title bar, as drawBody.
    pub fn draw(self: *const Painter, allocator: std.mem.Allocator, bitmap: *const OverlayBitmap, writer: *Writer, scene: Scene, prepared: *const Prepared, fonts: ?MapFonts, intel_entries: []const history.Entry, now_ms: u64, measured: Measured) void {
        self.drawBody(allocator, bitmap, writer, scene, prepared, fonts, now_ms);
        if (self.is_map_only) return;
        const loaded = fonts orelse return;
        const areas = self.areas;
        self.drawChrome(bitmap, writer, loaded);
        const shown_cards: cards.Cards = .{ .state = self.state, .config = self.config, .chrome = loaded.chrome, .strong_font = loaded.strong_font };
        if (self.state.intel_card) |*card| shown_cards.drawIntelCard(bitmap, writer, card, intel_entries, scene);
        if (self.state.wormhole_card) |*card| shown_cards.drawWormholeCard(bitmap, writer, card, scene);
        if (self.state.timer_card) |*card| shown_cards.drawTimerCard(bitmap, writer, card, scene);
        if (self.state.route_card) |*card| shown_cards.drawRouteCard(bitmap, writer, card, scene);
        if (self.state.pinned_card) |*card| shown_cards.drawPinnedCard(bitmap, writer, card);
        if (self.state.legend_card) |*card| legend_card.draw(bitmap, writer, card, prepared.legends.slice(), loaded.legendFonts(), self.state.hover == .legend_header);
        self.drawSearchBox(bitmap, writer, loaded.chrome, measured.search_stops);
        const tooltip_fonts: tooltips.Fonts = .{ .chrome = loaded.chrome, .strong_font = loaded.strong_font };
        const shown_tooltips: tooltips.Tooltips = .{
            .state = self.state,
            .config = self.config,
            .areas = areas,
            .has_eve_stars = self.has_eve_stars,
            .activity = self.spannedActivity(scene, self.config.map_panel.metric),
        };
        shown_tooltips.drawTooltip(bitmap, writer, scene, tooltip_fonts, now_ms);
        const shown_popups: popups.Popups = .{ .state = self.state, .config = self.config, .areas = areas, .menu = self.menu };
        if (loaded.menu) |menu_fonts| shown_popups.drawPopup(bitmap, menu_fonts, measured.popup);
        const toggle_bar = self.state.chrome.toggle_bar;
        if (scene.destinations.notice != null) {
            tooltips.drawNotice(bitmap, writer, self.config, scene.destinations, areas, toggle_bar, tooltip_fonts);
        } else if (self.spinner_step) |step| {
            tooltips.drawSpreading(bitmap, writer, writer.theme.accentOr(self.config.accent_color), areas, toggle_bar, loaded.chrome, step);
        }
    }

    /// Where the legends' card goes, or null without one; call once the chrome is measured.
    pub fn placeLegendCard(self: *const Painter, writer: *Writer, prepared: *const Prepared, fonts: legend_card.Fonts) ?look.LegendCard {
        if (self.state.is_picking_region) return null;
        return legend_card.place(writer, prepared.legends.slice(), self.areas, fonts, self.config.map_panel.legend_collapsed, self.state.chrome.bottomBars());
    }

    /// Call once the layout's systems are settled; panning doesn't change them.
    pub fn prepare(self: *const Painter, scene: Scene) Prepared {
        const paint = self.mapPaint(scene);
        return .{ .paint = paint, .legends = self.legends(scene, &paint) };
    }

    /// The metric's legend, or the jump range's while one shows, or both in Range View, then any for storms and incursions.
    fn legends(self: *const Painter, scene: Scene, paint: *const MapPaint) Legends {
        var shown: Legends = .{};
        if (self.state.reach) |*reach| shown.add(text_mod.rangeLegend(self.colors, reach));
        // The circle leaves its corners free, where a map of regions would lie under a second legend.
        if (self.state.reach == null or self.state.rangeView() != null) shown.add(legendFor(self.colors, scene, paint, self.state.layout.nodes[0..self.state.layout.node_count]));
        if (self.stormLegend(scene)) |storm_legend| shown.add(storm_legend);
        if (self.incursionLegend(scene)) |incursion_legend| shown.add(incursion_legend);
        return shown;
    }

    /// Layers is on while its menu is open.
    fn isToggleOn(self: *const Painter, toggle: look.Toggle) bool {
        return switch (toggle) {
            .layers => self.state.layers_menu != null,
            .follow => self.config.map_panel.follow_active,
        };
    }

    fn stormLegend(self: *const Painter, scene: Scene) ?text_mod.Legend {
        const storms = scene.shownStorms(self.config) orelse return null;
        return text_mod.stormLegend(self.colors, storms, self.state.layout.nodes[0..self.state.layout.node_count]);
    }

    fn incursionLegend(self: *const Painter, scene: Scene) ?text_mod.Legend {
        const incursions = scene.shownIncursions(self.config) orelse return null;
        return text_mod.incursionLegend(self.colors, incursions, self.state.layout.nodes[0..self.state.layout.node_count]);
    }

    fn mapPaint(self: *const Painter, scene: Scene) MapPaint {
        const metric = self.config.map_panel.metric;
        const nodes = self.state.layout.nodes[0..self.state.layout.node_count];
        const traffic = self.shownTraffic(scene, metric);
        return .{
            .colors = self.colors,
            .metric = metric,
            .traffic = traffic,
            .span = self.pickedSpan(metric),
            .peak = coloring.peakValue(&self.state.layout, traffic, metric),
            .holders = if (scene.stats) |stats| .fromNodes(self.colors, stats, nodes, scene.logo_colors) else .{},
            .stats = scene.stats,
        };
    }

    /// The span Eve Stars sums `metric` over; null for the last hour, which ESI gives.
    fn pickedSpan(self: *const Painter, metric: MapMetric) ?TrafficSpan {
        const map_settings = &self.config.map_panel;
        if (!metric_segments.isSpannedMetric(metric) or !self.has_eve_stars or !map_settings.live_stats or map_settings.traffic_span == .hour) return null;
        return map_settings.traffic_span;
    }

    /// Eve Stars' sums for the picked span, once they've come.
    fn spannedActivity(self: *const Painter, scene: Scene, metric: MapMetric) ?*const Activity {
        return scene.traffic.activityFor(self.pickedSpan(metric) orelse return null);
    }

    /// What `metric` reads, by SystemIndex: Eve Stars' sums where it sums that metric, null while they load, else ESI's last hour.
    fn shownTraffic(self: *const Painter, scene: Scene, metric: MapMetric) ?[]const SystemStats {
        if (self.pickedSpan(metric) != null) {
            const activity = self.spannedActivity(scene, metric) orelse return null;
            return activity.systems;
        }
        const stats = scene.stats orelse return null;
        return stats.systems;
    }

    /// `stops` gets where the query's gaps were drawn.
    fn drawSearchBox(self: *const Painter, bitmap: *const OverlayBitmap, writer: *Writer, text: panel_chrome.Text, stops: *search.Stops) void {
        const box = self.areas.search_box;
        const is_open = self.state.search != null;
        const is_lit = is_open or self.state.hover == .search_box;
        const theme = writer.theme;
        look.drawSearchCard(bitmap.canvas(), theme, box, is_open, if (is_lit) theme.accentOr(self.config.accent_color) else null);

        writer.select(text.name_font);
        const y = look.centredTop(box, text.name_height);
        const left = box.left + look.SEARCH_TEXT_INSET;
        const right = box.right - look.TOGGLE_PADDING_X;
        const open = if (self.state.search) |*shown| shown else {
            _ = writer.drawFitted("Search systems", left, y, theme.colors.muted, right - left);
            return;
        };
        const query = open.query();
        var widths: @FieldType(search.Stops, "x_positions") = undefined;
        for (widths[0 .. query.len + 1], 0..) |*width, i| width.* = writer.width(query[0..i]);
        // A query wider than the box scrolls to keep the one-pixel cursor in it.
        const scroll = @max(0, widths[open.cursor] - (right - left - 1));
        for (widths[0 .. query.len + 1], stops.x_positions[0 .. query.len + 1]) |width, *stop| stop.* = left + width - scroll;
        stops.count = query.len + 1;

        // The selection and cursor go on the canvas first, as the text lands on top.
        const canvas = bitmap.canvas();
        const bottom = y + text.name_height;
        const range = open.selection();
        if (range.start != range.end) {
            const start = std.math.clamp(stops.x_positions[range.start], left, right);
            const end = std.math.clamp(stops.x_positions[range.end], left, right);
            pixel_buffer.fillBox(canvas, .{ .left = start, .top = y, .right = end, .bottom = bottom }, look.SEARCH_SELECTION);
        }
        const cursor_x = stops.x_positions[open.cursor];
        pixel_buffer.fillBox(canvas, .{ .left = cursor_x, .top = y, .right = cursor_x + 1, .bottom = bottom }, theme.colors.text);

        // Only whole characters, since nothing clips the text to the box.
        var first: usize = 0;
        while (first < query.len and stops.x_positions[first] < left) first += 1;
        var last = first;
        while (last < query.len and stops.x_positions[last + 1] <= right) last += 1;
        writer.draw(query[first..last], stops.x_positions[first], y, theme.colors.text);
    }

    /// Bubbles coloured by the traffic the map shows, by who holds most of each region under Sov or FW, by its sov hubs' average ADM, or else by security.
    fn drawOverview(self: *const Painter, allocator: std.mem.Allocator, canvas: pixel_buffer.Canvas, scene: Scene) void {
        const overview = &self.state.overview;
        if (self.is_map_only) self.drawLinkEdges(allocator, canvas);
        const metric = self.config.map_panel.metric;
        for (overview.links[0..overview.link_count]) |link| {
            const first = overview.bubbles[link.first.toInt()];
            const second = overview.bubbles[link.second.toInt()];
            pixel_buffer.drawLine(canvas, first.x, first.y, second.x, second.y, self.colors.local_gate_color);
        }

        var totals: [universe.REGION_COUNT]u32 = @splat(0);
        var peak: u32 = 0;
        if (self.shownTraffic(scene, metric)) |traffic| {
            for (traffic, 0..) |system_stats, system_index| {
                totals[universe.systemInfo(.fromInt(system_index)).region.toInt()] += metric_segments.metricValue(metric, system_stats);
            }
            peak = std.mem.max(u32, &totals);
        }
        var region_holders: [universe.REGION_COUNT]?stats_mod.HolderIndex = @splat(null);
        var ranks: ownership.HolderRanks = .{};
        var region_occupiers: [universe.REGION_COUNT]?faction_warfare.Faction = @splat(null);
        var region_adms: [universe.REGION_COUNT]?u8 = @splat(null);
        if (scene.stats) |stats| {
            switch (metric) {
                .sovereignty => {
                    region_holders = ownership.regionHolders(stats);
                    ranks = .fromHolders(self.colors, stats, &region_holders, scene.logo_colors);
                },
                .adm => region_adms = sov_hubs.regionAverages(stats.hubs),
                .faction_warfare => region_occupiers = ownership.regionOccupiers(stats),
                .security, .ship_kills, .pod_kills, .npc_kills, .npc_delta, .jumps => {},
            }
        }
        for (overview.bubbles, totals, 0..) |bubble, total, region_index| {
            const region: RegionIndex = .fromInt(region_index);
            const metric_color = switch (metric) {
                .sovereignty => ranks.colorOf(self.colors, region_holders[region_index]),
                .adm => look.admColor(self.colors, region_adms[region_index]),
                .faction_warfare => if (region_occupiers[region_index]) |occupier| look.factionColorOf(occupier) else security.securityColor(self.colors, bubble.security_tenths),
                .security, .ship_kills, .pod_kills, .npc_kills, .npc_delta, .jumps => if (peak > 0) look.heatColor(self.colors, total, peak) else security.securityColor(self.colors, bubble.security_tenths),
            };
            const bubble_color = if (self.state.reach) |*reach| look.regionRangeColor(self.colors, reach.region_counts[region_index]) else metric_color;
            look.drawMarker(canvas, bubble.x, bubble.y, bubble.radius, bubble_color, self.colors.background_color);
            const is_hovered = self.state.hover == .region and self.state.hover.region == region;
            // A picked region's ring is heavier than a hover's, so the picks stay visible while pointing elsewhere.
            const ring_thickness = if (self.state.ringedRegions().contains(region)) look.FOCUS_RING_THICKNESS else if (is_hovered) markers.RING_THICKNESS else null;
            if (ring_thickness) |thickness| pixel_buffer.drawRing(canvas, bubble.x, bubble.y, bubble.radius + markers.RING_GAP, thickness, self.colors.selection_ring_color);
        }
        // Outside that ring, stepping out as a region can hold more than one storm or incursion.
        var ring_gaps: [universe.REGION_COUNT]f32 = @splat(2);
        if (scene.shownStorms(self.config)) |storms| {
            for (storms.slice()) |*storm| self.drawRegionRing(canvas, storm.center, look.stormColor(self.colors, storm.kind), &ring_gaps);
        }
        if (scene.shownIncursions(self.config)) |incursions| {
            for (incursions.slice()) |*incursion| self.drawRegionRing(canvas, incursion.staging, self.colors.incursion_color, &ring_gaps);
        }
    }

    /// Around the bubble of the region holding `system`, stepping out past rings already drawn there.
    fn drawRegionRing(self: *const Painter, canvas: pixel_buffer.Canvas, system: SystemIndex, ring_color: u32, ring_gaps: *[universe.REGION_COUNT]f32) void {
        const region = universe.systemInfo(system).region;
        const bubble = self.state.overview.bubbles[region.toInt()];
        pixel_buffer.drawRing(canvas, bubble.x, bubble.y, bubble.radius + ring_gaps[region.toInt()] * markers.RING_GAP, markers.RING_THICKNESS, ring_color);
        ring_gaps[region.toInt()] += 1;
    }

    /// A region with a client in it stands out, as the likely pick.
    fn drawOverviewLabels(self: *const Painter, writer: *Writer, label_font: Font) void {
        writer.select(label_font);
        for (self.state.overview.bubbles, 0..) |bubble, region_index| {
            const region: RegionIndex = .fromInt(region_index);
            const label = bubble.label orelse continue;
            if (self.state.pins.coversLabel(label)) continue;
            const is_hovered = self.state.hover == .region and self.state.hover.region == region;
            const label_color = if (self.state.marks.countIn(region) > 0) self.config.mapActiveColor() else if (is_hovered or self.state.ringedRegions().contains(region)) self.colors.highlighted_name_color else self.colors.system_name_color;
            drawHaloText(writer, universe.regionName(region), label.left, label.top, label_color, self.colors.background_color);
        }
    }

    /// The title card in `box`; `accent` is set while it's lit.
    pub fn drawTitle(self: *const Painter, canvas: pixel_buffer.Canvas, writer: *Writer, fonts: MapFonts, box: Rect, accent: ?u32) void {
        const theme = writer.theme;
        const title = titleText(self.state);
        writer.select(fonts.heading_font);
        look.drawTitleCard(canvas, theme, box, accent);
        const x = box.left + look.TITLE_PADDING_X;
        const y = look.centredTop(box, fonts.heading_height);
        const room = box.right - look.TITLE_PADDING_X - look.CHEVRON_OFFSET - x;
        look.drawChevron(canvas, theme, x + @min(writer.width(title.slice()), room) + look.CHEVRON_OFFSET, y + @divTrunc(fonts.heading_height, 2), self.state.is_picking_region or self.state.hasSystemMap());
        _ = writer.drawFitted(title.slice(), x, y, theme.colors.title, room);
    }

    /// The cards over the map: its title, Reset View, the metric, span and toggle bars, and the map controls.
    fn drawChrome(self: *const Painter, bitmap: *const OverlayBitmap, writer: *Writer, fonts: MapFonts) void {
        const chrome = &self.state.chrome;
        const hover = self.state.hover;
        const map_settings = &self.config.map_panel;
        const theme = writer.theme;
        const accent = theme.accentOr(self.config.accent_color);

        const canvas = bitmap.canvas();
        const is_title_lit = hover == .title or self.state.is_picking_region;
        self.drawTitle(canvas, writer, fonts, chrome.title, if (is_title_lit) accent else null);
        if (chrome.reset.width() > 0) look.drawResetButton(canvas, theme, chrome.reset, if (hover == .reset) accent else null);

        segmented.drawBar(canvas, theme, chrome.metric_bar);
        const picked_segment = metric_segments.segmentOf(map_settings.metric);
        for (metric_segments.SEGMENT_ORDER, chrome.metrics.values) |segment, box| {
            segmented.drawButton(canvas, theme, box, self.segmentState(segment, picked_segment), accent);
        }
        if (chrome.span_bar.width() > 0) {
            segmented.drawBar(canvas, theme, chrome.span_bar);
            for (look.SPAN_ORDER, chrome.spans.values) |span, box| {
                segmented.drawButton(canvas, theme, box, self.spanState(span), accent);
            }
        }
        segmented.drawBar(canvas, theme, chrome.toggle_bar);
        for (look.TOGGLE_ORDER, chrome.toggles.values) |toggle, box| {
            if (self.state.isHovered(.toggle, toggle)) segmented.drawButton(canvas, theme, box, .hovered, accent);
            look.drawToggleMark(canvas, theme, box, toggle, self.isToggleOn(toggle), self.config.mapActiveColor());
        }
        look.drawToggleDivider(canvas, theme, chrome.toggle_bar, chrome.toggleDividerX());

        const hovered_control: ?look.MapControl = if (hover == .map_control) hover.map_control else null;
        look.drawPinButton(canvas, theme, self.areas.mapControlBox(.always_on_top), if (map_settings.always_on_top) accent else null, if (hovered_control == .always_on_top) accent else null);
        look.drawZoomStack(canvas, theme, self.areas, hovered_control);

        const name_height = fonts.chrome.name_height;
        for (metric_segments.SEGMENT_ORDER, chrome.metrics.values) |segment, box| {
            const is_picked = segment == picked_segment;
            writer.select(if (is_picked) fonts.strong_font else fonts.chrome.name_font);
            const label = text_mod.metricLabel(metric_segments.shownMetric(segment, map_settings.metric));
            const label_color = segmented.labelColor(theme, self.segmentState(segment, picked_segment), accent);
            // Centred, as each segment is sized for its label as if picked.
            const label_x = box.left + @divTrunc(box.width() - writer.width(label), 2);
            writer.draw(label, label_x, look.centredTop(box, name_height), label_color);
        }
        if (chrome.span_bar.width() > 0) {
            for (look.SPAN_ORDER, chrome.spans.values) |span, box| {
                const state = self.spanState(span);
                writer.select(if (state == .picked) fonts.strong_font else fonts.chrome.name_font);
                const label = text_mod.spanLabel(span);
                const label_x = box.left + @divTrunc(box.width() - writer.width(label), 2);
                writer.draw(label, label_x, look.centredTop(box, name_height), segmented.labelColor(theme, state, accent));
            }
        }
        writer.select(fonts.chrome.name_font);
        for (look.TOGGLE_ORDER, chrome.toggles.values) |toggle, box| {
            const is_lit = self.isToggleOn(toggle) or self.state.isHovered(.toggle, toggle);
            writer.draw(text_mod.toggleLabel(toggle), box.left + look.TOGGLE_PADDING_X + look.TOGGLE_MARK_ROOM, look.centredTop(box, name_height), if (is_lit) theme.colors.text else theme.colors.muted);
        }
    }

    fn segmentState(self: *const Painter, segment: MetricSegment, picked: MetricSegment) segmented.State {
        if (segment == picked) return .picked;
        return if (self.state.isHovered(.metric, segment)) .hovered else .idle;
    }

    fn spanState(self: *const Painter, span: TrafficSpan) segmented.State {
        if (span == self.config.map_panel.traffic_span) return .picked;
        return if (self.state.isHovered(.span, span)) .hovered else .idle;
    }

    fn drawRegionLabels(self: *const Painter, writer: *Writer, title_font: Font) void {
        const layout = &self.state.layout;
        writer.select(title_font);
        for (layout.groupRegions(), layout.region_labels[0..layout.group_count]) |region, region_label| {
            const label = region_label orelse continue;
            drawHaloText(writer, universe.regionName(region), label.left, label.top, self.colors.region_name_color, self.colors.background_color);
        }
    }

    fn drawJumpRowLabels(self: *const Painter, writer: *Writer, title_font: Font) void {
        const layout = &self.state.layout;
        writer.select(title_font);
        for (layout.jump_rows[0..layout.jump_row_count]) |row| {
            for (row.labels) |row_label| {
                const label = row_label orelse continue;
                drawHaloText(writer, text_mod.jumpRowLabel(row).slice(), label.left, label.top, self.colors.region_name_color, self.colors.background_color);
            }
        }
    }

    /// A pin over each system with clients in it, or each region in New Eden; call once the names on the map are placed.
    pub fn clientPins(self: *const Painter, paint: *const MapPaint) client_pins.Pins {
        if (self.state.marks.slice().len == 0) return .{};
        if (self.state.is_picking_region) return self.regionPins();
        const layout = &self.state.layout;
        var places: [marks.MAX_MARKS]client_pins.Place = undefined;
        var place_count: usize = 0;
        for (self.state.marks.slice()) |mark| {
            const node = layout.nodes[(layout.nodeOf(mark.system) orelse continue).toInt()];
            // In the roster's order, so switching clients moves no pin.
            if (isPlaced(places[0..place_count], mark.system)) continue;
            const is_focus = self.state.focus_system == mark.system;
            const marker_reach = if (is_focus) self.focusRadius(paint, mark.system) else self.markerRadiusOf(paint, mark.system) + PIN_RIM;
            places[place_count] = .{
                .mark = self.state.marks.leadOf(mark.system) orelse mark,
                .client_count = self.state.marks.countAt(mark.system),
                .x = node.x,
                .y = node.y,
                .reach = @intFromFloat(@ceil(marker_reach)),
            };
            place_count += 1;
        }
        var markers_shown: [layout_mod.MAX_NODES]client_pins.Marker = undefined;
        for (layout.nodes[0..layout.node_count], markers_shown[0..layout.node_count]) |node, *marker| {
            marker.* = .{ .x = node.x, .y = node.y, .radius = self.markerRadiusOf(paint, node.system) };
        }
        var labels: [layout_mod.MAX_NODES + layout_mod.MAX_EXITS + layout_mod.MAX_PORTALS + layout_mod.MAX_GROUPS]Rect = undefined;
        var label_count: usize = 0;
        inline for (.{ layout.nodes[0..layout.node_count], layout.exits[0..layout.exit_count], layout.portals[0..layout.portal_count] }) |placed| {
            for (placed) |item| {
                labels[label_count] = item.label orelse continue;
                label_count += 1;
            }
        }
        for (layout.region_labels[0..layout.group_count]) |region_label| {
            labels[label_count] = region_label orelse continue;
            label_count += 1;
        }
        return .init(places[0..place_count], .{ .markers = markers_shown[0..layout.node_count], .labels = labels[0..label_count] });
    }

    fn regionPins(self: *const Painter) client_pins.Pins {
        var places: [universe.REGION_COUNT]client_pins.Place = undefined;
        var place_count: usize = 0;
        var bubbles: [universe.REGION_COUNT]client_pins.Marker = undefined;
        var labels: [universe.REGION_COUNT]Rect = undefined;
        var label_count: usize = 0;
        for (self.state.overview.bubbles, &bubbles, 0..) |bubble, *marker, region_index| {
            marker.* = .{ .x = bubble.x, .y = bubble.y, .radius = bubble.radius };
            if (bubble.label) |label| {
                labels[label_count] = label;
                label_count += 1;
            }
            const region: RegionIndex = .fromInt(region_index);
            const lead = self.state.marks.leadIn(region) orelse continue;
            places[place_count] = .{
                .mark = lead,
                .client_count = self.state.marks.countIn(region),
                .x = bubble.x,
                .y = bubble.y,
                .reach = @intFromFloat(@ceil(bubble.radius + PIN_RIM)),
            };
            place_count += 1;
        }
        return .init(places[0..place_count], .{ .markers = &bubbles, .labels = labels[0..label_count] });
    }

    /// The active client's last, so it's never the one hidden.
    fn drawPins(self: *const Painter, canvas: pixel_buffer.Canvas, writer: *Writer, fonts: MapFonts) void {
        for ([_]bool{ false, true }) |is_active| {
            for (self.state.pins.slice()) |*pin| {
                if (pin.place.mark.is_active == is_active) self.drawPin(canvas, writer, pin, fonts);
            }
        }
    }

    fn drawPin(self: *const Painter, canvas: pixel_buffer.Canvas, writer: *Writer, pin: *const client_pins.Pin, fonts: MapFonts) void {
        const place = &pin.place;
        // The selected system's ring is already there.
        const has_ring = !self.state.is_picking_region and self.state.focus_system == place.mark.system;
        if (!has_ring) pixel_buffer.drawRing(canvas, place.x, place.y, @floatFromInt(place.reach), markers.RING_THICKNESS, self.markColor(place.mark));
        look.drawClientPin(canvas, pin, place.client_count == 1);
        if (place.client_count == 1) return;
        const count: FixedText = .print("{d}", .{place.client_count});
        writer.select(fonts.chrome.small_font);
        const head = pin.headPoint();
        writer.draw(count.slice(), head.x - @divTrunc(writer.width(count.slice()), 2), head.y - @divTrunc(fonts.chrome.small_height, 2), look.CLIENT_PIN_INK);
    }

    /// Before any ring, and grown by the system's traffic.
    fn markerRadiusOf(self: *const Painter, paint: *const MapPaint, system: SystemIndex) f32 {
        const value = if (paint.traffic) |traffic| metric_segments.metricValue(paint.metric, traffic[system.toInt()]) else 0;
        return look.markerRadius(value, paint.peak) * look.markerScale(self.state.layout.view.zoom);
    }

    /// The selected system's disc, out past its ring.
    fn focusRadius(self: *const Painter, paint: *const MapPaint, system: SystemIndex) f32 {
        return self.markerRadiusOf(paint, system) + markers.RING_GAP + look.FOCUS_OUTLINE_THICKNESS;
    }

    fn markColor(self: *const Painter, mark: marks.Mark) u32 {
        return if (mark.is_active) self.config.mapActiveColor() else mark.color;
    }

    fn haloRadius(self: *const Painter, pin: *const intel_pins.Pin, now_ms: u64) f32 {
        return intelHaloRadius(&self.config.intel, pin, look.markerScale(self.state.layout.view.zoom), now_ms);
    }

    fn drawMap(self: *const Painter, allocator: std.mem.Allocator, canvas: pixel_buffer.Canvas, scene: Scene, paint: *const MapPaint, now_ms: u64) void {
        const layout = &self.state.layout;
        const scale = look.markerScale(layout.view.zoom);
        const hover = self.state.shownHover();
        const hovered_node: ?NodeIndex = if (hover == .node) hover.node else null;
        const lifetime_ms = self.config.intel.shrinkMs();
        self.drawRegionDividers(allocator, canvas);
        look.drawJumpRows(canvas, self.areas.body, layout.jump_rows[0..layout.jump_row_count], self.colors.region_divider_color);
        for (layout.rings[0..layout.ring_count]) |ring| pixel_buffer.drawRing(canvas, ring.x, ring.y, ring.radius, markers.RING_THICKNESS, self.ringColor(ring));
        // Under all but the dividers, rows and rings, so a new halo doesn't hide the systems around it.
        for (layout.nodes[0..layout.node_count]) |node| {
            const pin = scene.pins.find(node.system, lifetime_ms, now_ms) orelse continue;
            const halo_radius = self.haloRadius(pin, now_ms);
            if (self.is_map_only) look.drawPinEdge(canvas, node.x, node.y, halo_radius, self.colors.background_color);
            const pin_color = markers.intelColor(self.colors, pin.is_clear);
            markers.drawIntelHalo(canvas, node.x, node.y, halo_radius, pin_color, pin.freshnessPercent(lifetime_ms, now_ms));
            if (look.rippleAt(now_ms -| pin.seen_ms)) |ripple| look.drawRipple(canvas, node.x, node.y, ripple, scale, pin_color);
        }
        if (self.state.ping) |ping| {
            if (layout.nodeOf(ping.system)) |node_index| {
                const node = layout.nodes[node_index.toInt()];
                if (look.rippleAt(now_ms -| ping.started_ms)) |ripple| look.drawRipple(canvas, node.x, node.y, ripple, scale, self.colors.ping_color);
            }
        }
        const storms = scene.shownStorms(self.config);
        const incursions = scene.shownIncursions(self.config);
        self.drawAreas(allocator, canvas, scene, scale);
        self.drawSovZones(allocator, canvas, scene, scale);
        self.drawRoutes(allocator, canvas, scene, scale);
        if (self.is_map_only) self.drawLineEdges(allocator, canvas);
        const focus_node_index: ?NodeIndex = if (self.state.focus_system) |system| layout.nodeOf(system) else null;
        for (layout.edges[0..layout.edge_count]) |edge| {
            const first = layout.nodes[edge.first_index.toInt()];
            const second = layout.nodes[edge.second_index.toInt()];
            const is_lit = hovered_node == edge.first_index or hovered_node == edge.second_index or focus_node_index == edge.first_index or focus_node_index == edge.second_index;
            const plain_color = markers.edgeColor(self.colors, edge.kind);
            const edge_color = if (is_lit) self.colors.highlighted_gate_color else stormEdgeColor(self.colors, storms, first.system, second.system) orelse incursionEdgeColor(self.colors, incursions, first.system, second.system) orelse paint.holderEdgeColor(first.system, second.system) orelse plain_color;
            markers.drawGate(canvas, layout, edge, edge_color);
        }
        for (layout.exits[0..layout.exit_count], 0..) |exit, exit_index| {
            const is_hovered = self.state.isHovered(.exit, .fromInt(exit_index));
            markers.drawExit(canvas, layout.nodes[exit.from_index.toInt()], exit, if (is_hovered) self.colors.highlighted_gate_color else self.colors.region_gate_color);
        }
        for (layout.bridges[0..layout.bridge_count]) |bridge| look.drawBridge(canvas, layout, bridge, self.colors.ansiblex_color);
        for (layout.portals[0..layout.portal_count], 0..) |portal, portal_index| {
            look.drawPortal(canvas, layout.nodes[portal.from_index.toInt()], portal, if (self.state.isHovered(.portal, .fromInt(portal_index))) self.colors.highlighted_gate_color else portalColor(self.colors, portal.target));
        }
        if (self.state.focusNode()) |node| look.drawFocusMark(canvas, node.x, node.y, self.focusRadius(paint, node.system), self.colors.selected_system_color);

        for (layout.nodes[0..layout.node_count], 0..) |node, node_index| {
            const value = if (paint.traffic) |traffic| metric_segments.metricValue(paint.metric, traffic[node.system.toInt()]) else 0;
            const radius = look.markerRadius(value, paint.peak) * scale;
            const ring_radius = radius + markers.RING_GAP;
            const is_focus = self.state.focus_system == node.system;
            look.drawMarker(canvas, node.x, node.y, radius, if (self.state.isOutOfRange(node.system)) self.colors.out_of_range_color else paint.markerColor(node.system, value), self.colors.background_color);
            const is_hovered = if (hovered_node) |hovered| hovered.toInt() == node_index else false;
            if (is_focus or is_hovered) {
                pixel_buffer.drawRing(canvas, node.x, node.y, ring_radius, if (is_focus) look.FOCUS_RING_THICKNESS else markers.RING_THICKNESS, self.colors.selection_ring_color);
            }
        }

        const resting_radius = look.markerRadius(0, 0) * scale;
        if (self.state.reach) |*reach| {
            for (layout.nodes[0..layout.node_count]) |node| {
                // Range View shows nothing out of range, so only regions need the marks.
                if (self.state.rangeView() == null and reach.includes(node.system)) look.drawRangeMark(canvas, node.x, node.y, scale, self.colors.jump_range_color);
            }
            // Outside the selected system's ring, as Range View selects its origin.
            if (layout.nodeOf(reach.origin)) |node_index| pixel_buffer.drawRing(canvas, layout.nodes[node_index.toInt()].x, layout.nodes[node_index.toInt()].y, resting_radius + 3 * markers.RING_GAP, markers.RING_THICKNESS, self.colors.jump_range_color);
        }
        // Outside the selected system's ring and the jump range's origin, as Turnur is the hub itself.
        if (scene.shownWormholes(self.config) != null) {
            if (universe.findSystemById(wormholes.TURNUR_ID)) |turnur| {
                if (layout.nodeOf(turnur)) |node_index| pixel_buffer.drawRing(canvas, layout.nodes[node_index.toInt()].x, layout.nodes[node_index.toInt()].y, resting_radius + 4 * markers.RING_GAP, markers.RING_THICKNESS, self.colors.wormhole_color);
            }
        }
        if (scene.shownCampaigns(self.config)) |campaigns| {
            for (campaigns.slice()) |*campaign| {
                const node_index = layout.nodeOf(campaign.system) orelse continue;
                const node = layout.nodes[node_index.toInt()];
                look.drawTimerMark(canvas, node.x, node.y, scale, campaign.hasStarted(scene.now_seconds), self.colors.sov_timer_color);
            }
        }
        if (scene.kills) |kills| self.drawKills(canvas, kills, scene.now_seconds, now_ms, scale);
        if (self.has_eve_stars) self.drawAvoidMarks(canvas, &scene.destinations.avoid);
    }

    /// The ship's range matches the marks a range has among the regions, and the steps inside it stay as faint as dividers.
    fn ringColor(self: *const Painter, ring: layout_mod.Ring) u32 {
        return if (ring.is_range) self.colors.jump_range_color else self.colors.region_divider_color;
    }

    fn drawRegionDividers(self: *const Painter, allocator: std.mem.Allocator, canvas: pixel_buffer.Canvas) void {
        const layout = &self.state.layout;
        if (!layout.has_dividers or layout.dividers.line_count == 0) return;
        const mask = pixel_buffer.Mask.ensureSize(self.mask, allocator, canvas.width, canvas.height) catch |err| {
            slog.warn("Failed to draw the lines between regions: {}", .{err});
            return;
        };
        // With no panel around the map, a line stopping at its edge would look cut off.
        look.drawRegionDividers(canvas, mask, layout, self.colors.region_divider_color, self.is_map_only);
    }

    /// A ripple for each new kill, and one mark per system for its newest, fading over the kills' lifetime.
    fn drawKills(self: *const Painter, canvas: pixel_buffer.Canvas, kills: *const Kills, now_seconds: i64, now_ms: u64, scale: f32) void {
        const layout = &self.state.layout;
        const lifetime_seconds = self.config.map_panel.killLifetimeSeconds();
        var is_marked: [layout_mod.MAX_NODES]bool = @splat(false);
        for (0..kills.count()) |kill_index| {
            const kill = kills.fromNewest(kill_index);
            const node_index = (layout.nodeOf(kill.system) orelse continue).toInt();
            const node = layout.nodes[node_index];
            if (look.rippleAt(now_ms -| kill.seen_ms)) |ripple| look.drawRipple(canvas, node.x, node.y, ripple, scale, self.colors.kill_color);
            if (is_marked[node_index]) continue;
            is_marked[node_index] = true;
            const age_seconds = std.math.clamp(now_seconds - kill.time_seconds, 0, lifetime_seconds);
            look.drawKillMark(canvas, node.x, node.y, scale, @intCast(100 - @divTrunc(age_seconds * 100, lifetime_seconds)), self.colors.kill_color);
        }
    }

    /// Each storm and incursion as one shape following its systems and gates here, so an area that leaves the systems shown stops at their edge.
    fn drawAreas(self: *const Painter, allocator: std.mem.Allocator, canvas: pixel_buffer.Canvas, scene: Scene, scale: f32) void {
        // The legends list what reaches the map, and most regions have nothing to mask.
        if (self.stormLegend(scene) == null and self.incursionLegend(scene) == null) return;
        const mask = pixel_buffer.Mask.ensureSize(self.mask, allocator, canvas.width, canvas.height) catch |err| {
            slog.warn("Failed to draw storm and incursion areas: {}", .{err});
            return;
        };
        const radius = look.areaRadius(scale);
        if (scene.shownStorms(self.config)) |storms| {
            for (storms.slice()) |*storm| {
                const shade = look.stormColor(self.colors, storm.kind);
                self.fillMaskWith(mask, &storm.covered, radius);
                look.drawArea(canvas, mask, shade);
                self.fillMaskWith(mask, &storm.core, radius);
                look.drawAreaCore(canvas, mask, shade);
            }
        }
        if (scene.shownIncursions(self.config)) |incursions| {
            for (incursions.slice()) |*incursion| {
                self.fillMaskWith(mask, &incursion.infested, radius);
                look.drawArea(canvas, mask, self.colors.incursion_color);
                mask.clear();
                const node_index = self.state.layout.nodeOf(incursion.staging) orelse continue;
                const staging = self.state.layout.nodes[node_index.toInt()];
                mask.addDisc(staging.x, staging.y, radius);
                look.drawAreaCore(canvas, mask, self.colors.incursion_color);
            }
        }
    }

    /// A striped zone over each sov timer's constellation here, as its command nodes can spawn in any of its systems.
    fn drawSovZones(self: *const Painter, allocator: std.mem.Allocator, canvas: pixel_buffer.Canvas, scene: Scene, scale: f32) void {
        const campaigns = scene.shownCampaigns(self.config) orelse return;
        var contested_buffer: [campaigns_mod.MAX_CAMPAIGNS]campaigns_mod.Contested = undefined;
        const contested = campaigns.contestedConstellations(scene.now_seconds, &contested_buffer);
        if (contested.len == 0) return;
        const mask = pixel_buffer.Mask.ensureSize(self.mask, allocator, canvas.width, canvas.height) catch |err| {
            slog.warn("Failed to draw sov timer zones: {}", .{err});
            return;
        };
        const layout = &self.state.layout;
        const radius = look.zoneRadius(scale);
        const lit = self.hoveredTimerConstellation(campaigns);
        const origin: geometry.Point = .{ .x = @intFromFloat(layout.view.pan_x), .y = @intFromFloat(layout.view.pan_y) };
        for (contested) |zone| {
            var systems: universe.SystemSet = .empty;
            for (layout.nodes[0..layout.node_count]) |node| {
                if (universe.systemInfo(node.system).constellation == zone.constellation) systems.set(node.system.toInt());
            }
            if (systems.count() == 0) continue;
            self.fillMaskWith(mask, &systems, radius);
            mask.fillHoles(allocator) catch |err| {
                slog.warn("Failed to fill a sov timer zone: {}", .{err});
                return;
            };
            look.drawZone(canvas, mask, .{ .has_started = zone.has_started, .is_lit = lit == zone.constellation }, origin, self.colors.sov_timer_color);
        }
    }

    /// The constellation of the sov timer whose row or system is under the cursor.
    fn hoveredTimerConstellation(self: *const Painter, campaigns: *const Campaigns) ?ConstellationIndex {
        const hover = self.state.shownHover();
        const system = if (hover == .timer_row)
            (self.state.timerEntryAt(hover.timer_row) orelse return null).system
        else if (hover == .node)
            self.state.layout.nodes[hover.node.toInt()].system
        else
            return null;
        if (campaigns.soonestIn(system) == null) return null;
        return universe.systemInfo(system).constellation;
    }

    /// Each planned route as a band along its gates here, the others faint under the one hovered in the card, or else the fastest.
    fn drawRoutes(self: *const Painter, allocator: std.mem.Allocator, canvas: pixel_buffer.Canvas, scene: Scene, scale: f32) void {
        const routes = if (scene.destinations.routes) |*shown| shown else return;
        const mask = pixel_buffer.Mask.ensureSize(self.mask, allocator, canvas.width, canvas.height) catch |err| {
            slog.warn("Failed to draw the planned routes: {}", .{err});
            return;
        };
        const radius = look.routeRadius(scale);
        const lit_index = self.state.hoveredRow(.route_row) orelse 0;
        for (routes.slice(), 0..) |*route, route_index| {
            if (route_index == lit_index) continue;
            self.fillRouteMask(mask, route, radius);
            look.drawRoute(canvas, mask, false, self.colors.route_color);
        }
        if (lit_index >= routes.count) return;
        self.fillRouteMask(mask, &routes.slice()[lit_index], radius);
        look.drawRoute(canvas, mask, true, self.colors.route_color);
    }

    /// All together under the lines, so no gate's dark edge crosses another's line.
    fn drawLineEdges(self: *const Painter, allocator: std.mem.Allocator, canvas: pixel_buffer.Canvas) void {
        const layout = &self.state.layout;
        const mask = self.lineEdgeMask(allocator, canvas) orelse return;
        for (layout.edges[0..layout.edge_count]) |edge| self.addEdgeBand(mask, edge, look.LINE_EDGE_RADIUS);
        for (layout.exits[0..layout.exit_count]) |exit| {
            const node = layout.nodes[exit.from_index.toInt()];
            mask.addBand(node.x, node.y, exit.x, exit.y, look.LINE_EDGE_RADIUS);
        }
        for (layout.portals[0..layout.portal_count]) |portal| {
            const node = layout.nodes[portal.from_index.toInt()];
            mask.addBand(node.x, node.y, portal.x, portal.y, look.LINE_EDGE_RADIUS);
        }
        look.drawLineEdges(canvas, mask, self.colors.background_color);
    }

    /// drawLineEdges for New Eden's links between regions.
    fn drawLinkEdges(self: *const Painter, allocator: std.mem.Allocator, canvas: pixel_buffer.Canvas) void {
        const overview = &self.state.overview;
        const mask = self.lineEdgeMask(allocator, canvas) orelse return;
        for (overview.links[0..overview.link_count]) |link| {
            const first = overview.bubbles[link.first.toInt()];
            const second = overview.bubbles[link.second.toInt()];
            mask.addBand(first.x, first.y, second.x, second.y, look.LINE_EDGE_RADIUS);
        }
        look.drawLineEdges(canvas, mask, self.colors.background_color);
    }

    /// Empty and the canvas's size; logs its own failure.
    fn lineEdgeMask(self: *const Painter, allocator: std.mem.Allocator, canvas: pixel_buffer.Canvas) ?*pixel_buffer.Mask {
        return pixel_buffer.Mask.ensureSize(self.mask, allocator, canvas.width, canvas.height) catch |err| {
            slog.warn("Failed to draw the gate lines' dark edges: {}", .{err});
            return null;
        };
    }

    /// Follows the gate's curve where it has one.
    fn addEdgeBand(self: *const Painter, mask: *pixel_buffer.Mask, edge: layout_mod.Edge, radius: f32) void {
        var point_buffer: [layout_mod.CURVE_SEGMENTS + 1]geometry.Point = undefined;
        addBands(mask, self.state.layout.edgePoints(edge, &point_buffer), radius);
    }

    /// Replaces what `mask` held with the route's jumps between systems here.
    fn fillRouteMask(self: *const Painter, mask: *pixel_buffer.Mask, route: *const evestars.Route, radius: f32) void {
        const layout = &self.state.layout;
        mask.clear();
        const systems = route.slice();
        if (systems.len < 2) return;
        for (systems[0 .. systems.len - 1], systems[1..]) |from, to| {
            const first = layout.nodeOf(from) orelse continue;
            const second = layout.nodeOf(to) orelse continue;
            var point_buffer: [layout_mod.CURVE_SEGMENTS + 1]geometry.Point = undefined;
            addBands(mask, layout.jumpPoints(first, second, &point_buffer), radius);
        }
    }

    /// Replaces what `mask` held with `systems` here and the gates among them.
    fn fillMaskWith(self: *const Painter, mask: *pixel_buffer.Mask, systems: *const universe.SystemSet, radius: f32) void {
        const layout = &self.state.layout;
        mask.clear();
        // A band reaches its ends as deep as a disc there would, so only a system with no gate in `systems` needs one.
        var has_band: [layout_mod.MAX_NODES]bool = undefined;
        @memset(has_band[0..layout.node_count], false);
        for (layout.edges[0..layout.edge_count]) |edge| {
            const first = layout.nodes[edge.first_index.toInt()];
            const second = layout.nodes[edge.second_index.toInt()];
            if (!systems.isSet(first.system.toInt()) or !systems.isSet(second.system.toInt())) continue;
            has_band[edge.first_index.toInt()] = true;
            has_band[edge.second_index.toInt()] = true;
            self.addEdgeBand(mask, edge, radius);
        }
        for (layout.nodes[0..layout.node_count], has_band[0..layout.node_count]) |node, is_covered| {
            if (!is_covered and systems.isSet(node.system.toInt())) mask.addDisc(node.x, node.y, radius);
        }
    }

    /// Marks those inside an avoided area too; called only with an Eve Stars token, as nothing refreshes the list without one.
    fn drawAvoidMarks(self: *const Painter, canvas: pixel_buffer.Canvas, avoid: *const AvoidList) void {
        const layout = &self.state.layout;
        for (layout.nodes[0..layout.node_count]) |node| {
            if (avoid.isAvoided(node.system)) look.drawAvoidMark(canvas, node.x, node.y, self.colors.avoided_color);
        }
    }

    fn drawLabels(self: *const Painter, bitmap: *const OverlayBitmap, writer: *Writer, scene: Scene, label_font: Font, now_ms: u64) void {
        const layout = &self.state.layout;
        const storms = scene.shownStorms(self.config);
        const incursions = scene.shownIncursions(self.config);
        const campaigns = scene.shownCampaigns(self.config);
        // Selected for drawName's fallback through the writer.
        writer.select(label_font);
        for (layout.rings[0..layout.ring_count]) |ring| {
            const label = ring.label orelse continue;
            self.drawName(bitmap, writer, text_mod.ringLabel(ring).slice(), label.left, label.top, if (ring.is_range) self.colors.jump_range_color else self.colors.region_name_color);
        }
        for (layout.nodes[0..layout.node_count], 0..) |node, node_index| {
            const label = node.label orelse continue;
            if (self.state.pins.coversLabel(label)) continue;
            const plain_color = if (self.state.isNoteworthy(node.system)) self.colors.highlighted_name_color else self.colors.system_name_color;
            const label_color = if (self.state.focus_system == node.system) self.colors.selected_name_color else if (scene.pins.find(node.system, self.config.intel.shrinkMs(), now_ms) != null) self.colors.highlighted_name_color else stormCenterColor(self.colors, storms, node.system) orelse incursionStagingColor(self.colors, incursions, node.system) orelse plain_color;
            self.drawName(bitmap, writer, universe.systemName(node.system), label.left, label.top, label_color);
            var suffix_buffer: [security.SECURITY_TEXT_MAX]u8 = undefined;
            if (self.labelSuffix(node.system, &suffix_buffer)) |suffix| {
                self.drawName(bitmap, writer, suffix.text, label.left + self.state.label_widths.names[node_index] + look.LABEL_SUFFIX_GAP, label.top, suffix.color);
            }
            const shown_campaigns = campaigns orelse continue;
            const campaign = shown_campaigns.soonestIn(node.system) orelse continue;
            // A timed name's box is two lines tall, the timer on the second.
            self.drawName(bitmap, writer, text_mod.timerText(campaign, scene.now_seconds).slice(), label.left, label.top + @divTrunc(label.height(), 2), self.colors.sov_timer_color);
        }
        for (layout.exits[0..layout.exit_count], 0..) |exit, exit_index| {
            const label = exit.label orelse continue;
            if (self.state.pins.coversLabel(label)) continue;
            const is_hovered = self.state.isHovered(.exit, .fromInt(exit_index));
            self.drawName(bitmap, writer, text_mod.exitLabel(exit).slice(), label.left, label.top, if (is_hovered) self.colors.highlighted_gate_color else self.colors.region_gate_color);
        }
        for (layout.portals[0..layout.portal_count], 0..) |portal, portal_index| {
            const label = portal.label orelse continue;
            if (self.state.pins.coversLabel(label)) continue;
            self.drawName(bitmap, writer, text_mod.portalLabel(portal.target), label.left, label.top, if (self.state.isHovered(.portal, .fromInt(portal_index))) self.colors.highlighted_gate_color else portalColor(self.colors, portal.target));
        }
    }

    /// From `label_sprites`, else through the writer once they've logged why they can't.
    fn drawName(self: *const Painter, bitmap: *const OverlayBitmap, writer: *Writer, text: []const u8, x: i32, y: i32, color: u32) void {
        self.label_sprites.draw(bitmap.canvas(), text, x, y, color, self.colors.background_color) catch {
            drawHaloText(writer, text, x, y, color, self.colors.background_color);
            return;
        };
    }

    /// The security once zoomed in enough; null before that.
    fn labelSuffix(self: *const Painter, system: SystemIndex, buffer: *[security.SECURITY_TEXT_MAX]u8) ?LabelSuffix {
        if (!look.showsSecurityLabel(self.state.layout.view.zoom)) return null;
        const security_tenths = universe.systemInfo(system).security_tenths;
        return .{ .text = security.securityText(buffer, security_tenths), .color = security.securityTextColor(self.colors, security_tenths) };
    }
};

/// What's shown; New Eden while picking a region.
pub fn titleText(state: *const MapState) FixedText {
    if (state.is_picking_region) return .print("New Eden", .{});
    if (state.systemMap()) |system_map| return text_mod.systemMapTitle(&system_map);
    return text_mod.regionsTitle(state.regions.slice());
}

/// `scale` is the zoom's marker scale.
pub fn intelHaloRadius(intel_settings: *const config_mod.Intel, pin: *const intel_pins.Pin, scale: f32, now_ms: u64) f32 {
    return markers.intelHaloRadius(now_ms -| pin.seen_ms, intel_settings.shrinkMs()) * scale;
}

/// Along straight lines joining `points`.
fn addBands(mask: *pixel_buffer.Mask, points: []const geometry.Point, radius: f32) void {
    for (points[0 .. points.len - 1], points[1..]) |from, to| mask.addBand(from.x, from.y, to.x, to.y, radius);
}

fn isPlaced(places: []const client_pins.Place, system: SystemIndex) bool {
    for (places) |place| {
        if (place.mark.system == system) return true;
    }
    return false;
}

fn portalColor(colors: *const MapColors, target: layout_mod.PortalTarget) u32 {
    return switch (target) {
        .hub => colors.wormhole_color,
        .system => colors.ansiblex_color,
    };
}

/// A dark outline, so a name stays readable across the gates behind it; LabelSprites draws its names the same way.
fn drawHaloText(writer: *Writer, text: []const u8, x: i32, y: i32, text_color: u32, halo_color: u32) void {
    if (writer.font) |font| {
        for (HALO_OFFSETS) |offset| writer.pen.draw(font, text, x + offset[0], y + offset[1], halo_color);
    }
    writer.draw(text, x, y, text_color);
}

/// `nodes` are the systems shown.
fn legendFor(colors: *const MapColors, scene: Scene, paint: *const MapPaint, nodes: []const layout_mod.Node) text_mod.Legend {
    return switch (paint.metric) {
        .security => text_mod.securityLegend(colors),
        .ship_kills, .pod_kills, .npc_kills, .jumps => text_mod.heatLegend(colors, paint.metric, paint.peak, paint.traffic != null, paint.span),
        .npc_delta => text_mod.deltaLegend(colors, paint.peak, if (scene.stats) |stats| stats.has_npc_delta else false),
        .sovereignty => text_mod.sovereigntyLegend(colors, &paint.holders, scene.stats),
        .adm => text_mod.admLegend(colors, scene.stats, nodes),
        .faction_warfare => text_mod.warfareLegend(colors, scene.stats, nodes),
    };
}

/// Null where no storm covers the gate between them, or while `storms` is null.
fn stormEdgeColor(colors: *const MapColors, storms: ?*const Storms, first: SystemIndex, second: SystemIndex) ?u32 {
    const shown = storms orelse return null;
    const mark = shown.edgeMark(first, second) orelse return null;
    return look.stormEdgeColor(colors, mark);
}

/// Null unless a storm is centred on `system`.
fn stormCenterColor(colors: *const MapColors, storms: ?*const Storms, system: SystemIndex) ?u32 {
    const shown = storms orelse return null;
    const storm = shown.centeredOn(system) orelse return null;
    return look.stormColor(colors, storm.kind);
}

/// Null where no incursion covers the gate between them, or while `incursions` is null.
fn incursionEdgeColor(colors: *const MapColors, incursions: ?*const Incursions, first: SystemIndex, second: SystemIndex) ?u32 {
    const shown = incursions orelse return null;
    return if (shown.coversGate(first, second)) colors.incursion_color else null;
}

/// Null unless an incursion stages from `system`.
fn incursionStagingColor(colors: *const MapColors, incursions: ?*const Incursions, system: SystemIndex) ?u32 {
    const shown = incursions orelse return null;
    return if (shown.stagedAt(system) != null) colors.incursion_color else null;
}
