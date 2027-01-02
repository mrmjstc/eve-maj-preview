//! Draws the made-up sample map with a profile's settings, without a window, and points out what one of them changes; main thread only.
const std = @import("std");
const overlay_bitmap = @import("../../platform/overlay_bitmap.zig");
const geometry = @import("../../util/geometry.zig");
const config_mod = @import("../../config.zig");
const fonts_mod = @import("fonts.zig");
const highlight = @import("highlight.zig");
const label_sprites_mod = @import("label_sprites.zig");
const labels = @import("labels.zig");
const look = @import("look.zig");
const paint = @import("paint.zig");
const sample_mod = @import("sample.zig");
const state_mod = @import("state.zig");
const panel_chrome = @import("../panel_chrome.zig");
const theme_mod = @import("../theme.zig");
const palette = @import("../../palette.zig");
const layout = @import("../../map/layout.zig");
const spreads_mod = @import("../../map/spreads.zig");
const pixel_buffer = @import("../../util/pixel_buffer.zig");

const Config = config_mod.Config;
const Focus = highlight.Focus;
const LabelSprites = label_sprites_mod.LabelSprites;
const Layout = layout.Layout;
const MapColors = config_mod.MapColors;
const MapFonts = fonts_mod.MapFonts;
const MapState = state_mod.MapState;
const Mask = pixel_buffer.Mask;
const OverlayBitmap = overlay_bitmap.OverlayBitmap;
const Painter = paint.Painter;
const Rect = geometry.Rect;
const Sample = sample_mod.Sample;
const Size = geometry.Size;
const Spreads = spreads_mod.Spreads;
const Theme = theme_mod.Theme;
const Writer = panel_chrome.Writer;

/// Room at either side for names, past the margin the layout keeps itself.
const NAME_ROOM = 24;
/// How much of a layer that's off shows while its switch is rested on, as on the other panels' previews.
const GHOST_PERCENT = 60;
/// Reaches past a neighbouring system's marker, and round its gates.
const NEIGHBOR_RADIUS: f32 = 12;

/// What a render shows of the sample.
pub const View = struct {
    size: Size,
    /// What the sample is set up to show while there's no `focus`, e.g. a route.
    staged: ?Focus = null,
    /// Everything else is dimmed while there is one.
    focus: ?Focus = null,
    /// Only the region the reports are in, leaving out its neighbour.
    is_one_region: bool = false,
    /// What's drawn over the map's right side takes this much of it, so the systems keep clear.
    covered_width: i32 = 0,
};

/// What one render draws with.
const Frame = struct {
    /// Borrowed for the render.
    config: *const Config,
    theme: *const Theme,
    areas: look.Areas,
    fonts: ?MapFonts,
    /// See isMapOnly.
    is_map_only: bool,

    fn background(self: *const Frame, colors: *const MapColors) u32 {
        return if (self.is_map_only) 0 else colors.background_color;
    }
};

pub const Preview = struct {
    allocator: std.mem.Allocator,
    sample: Sample,
    /// Owned; too large for the stack.
    state: *MapState,
    spreads: Spreads = .{ .uses_files = false },
    fonts: fonts_mod.CachedFonts = .{},
    label_sprites: LabelSprites,
    /// The Painter's, and what the neighbours' weights are drawn in.
    mask: ?Mask = null,
    /// What render returns.
    shown: ?OverlayBitmap = null,
    /// The map with a layer that's off shown, for its ghost.
    lit: ?OverlayBitmap = null,
    /// The map with what's pointed out in other colours.
    swapped: ?OverlayBitmap = null,
    /// How much each of a bitmap's pixels is lit; owned.
    weights: []u8 = &.{},

    pub fn create(allocator: std.mem.Allocator) !*Preview {
        const self = try allocator.create(Preview);
        errdefer allocator.destroy(self);
        var sample: Sample = try .init(allocator);
        errdefer sample.deinit(allocator);
        const state = try allocator.create(MapState);
        state.* = .{ .regions = sample_mod.shownRegions() };
        self.* = .{ .allocator = allocator, .sample = sample, .state = state, .label_sprites = .init(allocator) };
        return self;
    }

    pub fn destroy(self: *Preview) void {
        const allocator = self.allocator;
        for ([_]*?OverlayBitmap{ &self.shown, &self.lit, &self.swapped }) |slot| {
            if (slot.*) |*bitmap| bitmap.deinit();
        }
        if (self.mask) |*mask| mask.deinit();
        self.label_sprites.deinit();
        self.fonts.deinit(allocator);
        self.spreads.deinit(allocator);
        self.sample.deinit(allocator);
        allocator.free(self.weights);
        allocator.destroy(self.state);
        allocator.destroy(self);
    }

    /// Whether the systems are still being spread out, which a render once this ends shows.
    pub fn isWaiting(self: *const Preview) bool {
        return self.spreads.isWaiting();
    }

    /// The panel at `view.size`, less its title bar and frame, in premultiplied ARGB; borrowed until the next render.
    pub fn render(self: *Preview, io: std.Io, config: *const Config, view: View) !pixel_buffer.Canvas {
        const size = view.size;
        self.spreads.pump(self.allocator);
        const theme = theme_mod.chosen(config.panel_theme);
        try self.fonts.ensure(self.allocator, theme, &config.map_panel);
        if (self.fonts.label.font()) |font| self.label_sprites.useFont(font, fonts_mod.labelFontSignature(config));

        const shown = try OverlayBitmap.ensureSize(&self.shown, size.width, size.height);
        var writer: Writer = .init(shown, theme);
        const body: Rect = .{ .left = 0, .top = 0, .right = size.width, .bottom = size.height };
        var areas: look.Areas = .init(body, palette.CONTROL_HEIGHT, false);
        areas.map = .{ .left = body.left + NAME_ROOM, .top = body.top, .right = body.right - view.covered_width - NAME_ROOM, .bottom = body.bottom };
        // Shallow: only stage's own changes are made to it.
        var staged = config.*;
        var frame: Frame = .{
            .config = &staged,
            .theme = theme,
            .areas = areas,
            .fonts = self.fonts.loadedFonts(&writer, null),
            .is_map_only = isMapOnly(config),
        };
        // A layer that's off is lit from a second render, over the map without it.
        const is_ghost = if (view.focus) |pointed| !sample_mod.isFocusShown(&config.map_panel, pointed) else false;
        try self.stage(&staged, view, if (is_ghost) view.staged else view.focus orelse view.staged);
        self.arrange(io, &frame, view.covered_width);
        var colors = theme.mapColors(&staged.map_panel.colors);
        self.drawMap(shown, &frame, &colors);
        if (view.focus) |pointed| {
            var lit = shown;
            if (is_ghost) {
                try self.stage(&staged, view, pointed);
                self.arrange(io, &frame, view.covered_width);
                lit = try OverlayBitmap.ensureSize(&self.lit, size.width, size.height);
                self.drawMap(lit, &frame, &colors);
            }
            if (try self.weigh(&staged, &frame, &colors, lit, pointed)) {
                const background: ?u32 = if (frame.is_map_only) null else theme.mapColors(&config.map_panel.colors).background_color;
                highlight.apply(pixelsOf(shown), pixelsOf(lit), self.weights, background, if (is_ghost) GHOST_PERCENT else 100);
            }
        }
        if (!frame.is_map_only) self.drawChrome(shown, &frame, &colors, view.covered_width == 0);
        return shown.canvas();
    }

    /// Sets `config`, a copy of the settings to preview, and the map to show `focus`.
    fn stage(self: *Preview, config: *Config, view: View, focus: ?Focus) !void {
        try self.sample.stage(self.allocator, self.state, config, focus);
        if (view.is_one_region) self.state.regions = sample_mod.intelRegion();
    }

    /// The title, and the zoom buttons where nothing covers their corner, which are all there's room for.
    fn drawChrome(self: *Preview, bitmap: *const OverlayBitmap, frame: *const Frame, colors: *const MapColors, has_zoom_buttons: bool) void {
        const fonts = frame.fonts orelse return;
        var writer: Writer = .init(bitmap, frame.theme);
        writer.select(fonts.heading_font);
        const title = paint.titleText(self.state);
        const title_box = frame.areas.titleBox(writer.width(title.slice()), fonts.heading_height);
        self.painter(frame, colors).drawTitle(bitmap.canvas(), &writer, fonts, title_box, null);
        if (has_zoom_buttons) look.drawZoomStack(bitmap.canvas(), frame.theme, frame.areas, null);
    }

    /// Places the staged systems and their names, as the map's window does; see View.covered_width.
    fn arrange(self: *Preview, io: std.Io, frame: *const Frame, covered_width: i32) void {
        const map_settings = &frame.config.map_panel;
        const map_layout = &self.state.layout;
        map_layout.border = .{ .jumps = @intCast(std.math.clamp(map_settings.border_jumps, 0, layout.MAX_BORDER_JUMPS)) };
        map_layout.is_compact = map_settings.compact_maps or map_settings.spread_systems;
        map_layout.has_dividers = map_settings.show_region_dividers;
        const spread_key: ?u64 = if (map_settings.spread_systems) Layout.spreadKey(&self.state.regions, &map_layout.border) else null;
        map_layout.spread = if (spread_key) |key| self.spreads.find(key) else null;
        map_layout.build(self.state.regions, frame.areas.map);
        if (map_layout.spread == null) {
            // Shown by the render after it's worked out.
            if (spread_key) |key| _ = self.spreads.want(self.allocator, io, map_layout, key);
        }

        const scene = self.sample.scene(frame.config);
        const bridges = scene.shownBridges(frame.config, true);
        map_layout.setBridges(if (bridges) |shown| shown.slice() else &.{});
        var end_buffer: [layout.MAX_PORTALS]layout.PortalEnd = undefined;
        map_layout.setPortals(scene.portalEnds(frame.config, true, map_layout, &end_buffer));

        const loaded = frame.fonts orelse return;
        var writer: Writer = .init(&self.shown.?, frame.theme);
        writer.select(loaded.label_font);
        labels.measure(&self.state.label_widths, map_layout, &writer);
        var timed_buffer: [layout.MAX_NODES]bool = undefined;
        const has_timer = labels.timedNodes(map_layout, scene.shownCampaigns(frame.config), &timed_buffer);
        var name_area = frame.areas.body;
        name_area.right -= covered_width;
        labels.place(map_layout, &self.state.label_widths, &writer, name_area, loaded, &.{}, has_timer);
    }

    /// What arrange placed, in `colors`.
    fn drawMap(self: *Preview, bitmap: *const OverlayBitmap, frame: *const Frame, colors: *const MapColors) void {
        bitmap.fill(frame.background(colors));
        const scene = self.sample.scene(frame.config);
        sample_mod.addPilots(&self.state.marks, colors.client_color);
        const map_painter = self.painter(frame, colors);
        const prepared = map_painter.prepare(scene);
        self.state.pins = map_painter.clientPins(&prepared.paint);
        var writer: Writer = .init(bitmap, frame.theme);
        map_painter.drawBody(self.allocator, bitmap, &writer, scene, &prepared, frame.fonts, sample_mod.NOW_MS);
    }

    /// Borrows from `frame` and `colors`.
    fn painter(self: *Preview, frame: *const Frame, colors: *const MapColors) Painter {
        return .{
            .state = self.state,
            .config = frame.config,
            .colors = colors,
            .areas = frame.areas,
            .has_eve_stars = true,
            .is_map_only = frame.is_map_only,
            .menu = null,
            .spinner_step = null,
            .label_sprites = &self.label_sprites,
            .mask = &self.mask,
        };
    }

    /// Fills `weights` with where `focus` shows in `lit`, leaving `config` and `colors` swapped; false when nothing's to be dimmed for it.
    fn weigh(self: *Preview, config: *Config, frame: *const Frame, colors: *MapColors, lit: *const OverlayBitmap, focus: Focus) !bool {
        const canvas = lit.canvas();
        const pixel_count = canvas.width * canvas.height;
        if (self.weights.len != pixel_count) self.weights = try self.allocator.realloc(self.weights, pixel_count);
        if (highlight.swapColors(config, colors, focus)) {
            const swapped = try OverlayBitmap.ensureSize(&self.swapped, @intCast(canvas.width), @intCast(canvas.height));
            self.drawMap(swapped, frame, colors);
            highlight.weighDifference(self.weights, pixelsOf(lit), pixelsOf(swapped));
            return true;
        }
        if (focus != .neighboring_systems or self.state.layout.node_count == self.state.layout.border_start) return false;
        try self.weighNeighbors(canvas.width, canvas.height);
        return true;
    }

    /// Lights the systems past the regions' borders, with their names and the gates to them.
    fn weighNeighbors(self: *Preview, width: usize, height: usize) !void {
        const map_layout = &self.state.layout;
        const mask = try Mask.ensureSize(&self.mask, self.allocator, width, height);
        for (map_layout.nodes[map_layout.border_start..map_layout.node_count]) |node| mask.addDisc(node.x, node.y, NEIGHBOR_RADIUS);
        for (map_layout.edges[0..map_layout.edge_count]) |edge| {
            if (!map_layout.isBorder(edge.first_index) and !map_layout.isBorder(edge.second_index)) continue;
            var point_buffer: [layout.CURVE_SEGMENTS + 1]geometry.Point = undefined;
            const points = map_layout.edgePoints(edge, &point_buffer);
            for (points[0 .. points.len - 1], points[1..]) |from, to| mask.addBand(from.x, from.y, to.x, to.y, look.LINE_EDGE_RADIUS);
        }
        for (self.weights, mask.depth) |*weight, depth| weight.* = if (depth > 0) 255 else 0;
        for (map_layout.nodes[map_layout.border_start..map_layout.node_count]) |node| {
            if (node.label) |label| lightBox(self.weights, label, .{ .width = @intCast(width), .height = @intCast(height) });
        }
        for (map_layout.region_labels[map_layout.regions.count..map_layout.group_count]) |region_label| {
            if (region_label) |label| lightBox(self.weights, label, .{ .width = @intCast(width), .height = @intCast(height) });
        }
    }
};

/// Whether the map is drawn over the window beneath, without a background of its own.
pub fn isMapOnly(config: *const Config) bool {
    return config.map_panel.click_through and config.map_panel.map_only;
}

/// `weights`: `size` of them; whatever is past its edges is left out.
fn lightBox(weights: []u8, box: Rect, size: Size) void {
    const left: usize = @intCast(std.math.clamp(box.left, 0, size.width));
    const right: usize = @intCast(std.math.clamp(box.right, 0, size.width));
    const width: usize = @intCast(size.width);
    var y: i32 = @max(box.top, 0);
    while (y < @min(box.bottom, size.height)) : (y += 1) {
        const row = weights[@as(usize, @intCast(y)) * width ..][0..width];
        if (right > left) @memset(row[left..right], 255);
    }
}

fn pixelsOf(bitmap: *const OverlayBitmap) []u32 {
    const canvas = bitmap.canvas();
    return canvas.pixels[0 .. canvas.width * canvas.height];
}
