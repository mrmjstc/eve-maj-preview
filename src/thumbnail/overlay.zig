//! A thumbnail's text overlay: gathering what look.zig decides from, and drawing its RenderSettings into the layered window over the DWM thumbnail.
const std = @import("std");
const clock = @import("../platform/clock.zig");
const text_mod = @import("../platform/text.zig");
const overlay_bitmap = @import("../platform/overlay_bitmap.zig");
const thumbnail_windows = @import("../platform/thumbnail_windows.zig");
const window_id = @import("../platform/window_id.zig");
const geometry = @import("../util/geometry.zig");
const config_mod = @import("../config.zig");
const types = @import("../config/types.zig");
const format = @import("../util/format.zig");
const draw = @import("draw.zig");
const font_cache_mod = @import("font_cache.zig");
const window = @import("window.zig");
const look = @import("look.zig");
const stats_mod = @import("../activity/stats.zig");
const stat_text = @import("../activity/stat_text.zig");
const laser_glyphs = @import("../activity/laser_glyphs.zig");
const roster = @import("../clients/roster.zig");
const spaces = @import("../layout/spaces.zig");
const pixel_buffer = @import("../util/pixel_buffer.zig");
const log = @import("../log.zig");

const ThumbnailWindow = window.ThumbnailWindow;
const ActivityStats = stats_mod.ActivityStats;
const RenderSettings = look.RenderSettings;
const TextStyle = look.TextStyle;
const TextPosition = types.TextPosition;
const TextDimensions = draw.TextDimensions;
const TextOrigin = draw.TextOrigin;
const FontCache = font_cache_mod.FontCache;
const Corners = pixel_buffer.Corners;
const Font = text_mod.Font;
const scalePixels = geometry.scalePixels;
const slog = log.Scoped("overlay");

/// Character name, system, group badge, session timer, DPS in and out, mining's three lines, bounty, three resource lines, and ping.
const MAX_LINES = 1 + 1 + 1 + 1 + 2 + 3 + 1 + 3 + 1;
const MAX_STACK_LINES = 3;
const TEXT_BUFFER_SIZE = 32;

/// Keyed by font only, so whoever changes the text clears `dimensions`.
const MeasuredText = struct {
    dimensions: ?TextDimensions = null,
    /// Borrows from config.
    font_name: []const u8 = "",
    font_size: i32 = 0,
    font_weight: types.FontWeight = .regular,

    fn measure(self: *MeasuredText, font: Font, text: []const u8, text_style: TextStyle) TextDimensions {
        if (self.dimensions) |cached| {
            if (look.stringsEqualFast(self.font_name, text_style.font_name) and self.font_size == text_style.font_size and self.font_weight == text_style.font_weight) return cached;
        }
        const measured = draw.measureText(font, text);
        self.* = .{
            .dimensions = measured,
            .font_name = text_style.font_name,
            .font_size = text_style.font_size,
            .font_weight = text_style.font_weight,
        };
        return measured;
    }
};

/// Where a text sits on the overlay, and in what colours.
const Placement = struct {
    anchor: TextPosition,
    offset_x: i32,
    offset_y: i32,
    color: u32,
    bg_color: u32,
    bg_corner_radius: i32,
};

pub const RenderCache = struct {
    /// Recreated only on resize.
    bitmap: ?overlay_bitmap.OverlayBitmap = null,
    /// Skips redundant redraws; borrows the thumbnail's strings, so whatever frees one must null this.
    settings: ?RenderSettings = null,
    character_name: MeasuredText = .{},
    system_name: MeasuredText = .{},
    group_badge: MeasuredText = .{},
    /// The opacity last sent; another one sends the whole frame.
    shown_alpha: ?u8 = null,

    /// Also drops font-name slices borrowed from config, which a preview edit may have freed, and sends the next frame whole.
    pub fn invalidate(self: *RenderCache) void {
        if (self.bitmap) |*bitmap| bitmap.shown_rows.forget();
        self.shown_alpha = null;
        self.settings = null;
        self.character_name = .{};
        self.system_name = .{};
        self.group_badge = .{};
    }

    pub fn deinit(self: *RenderCache) void {
        if (self.bitmap) |*bitmap| bitmap.deinit();
    }
};

/// The mining lasers, after a stack's first text.
const LaserLine = struct {
    lasers: laser_glyphs.Lasers,
    size: laser_glyphs.Size,
};

/// render_origin places the glyphs; in a stacked block the background differs from it.
const DrawLine = struct {
    font: Font,
    /// Borrowed for one render pass.
    text: []const u8,
    render_origin: TextOrigin,
    background_origin: TextOrigin,
    background_dimensions: TextDimensions,
    color: u32,
    bg_color: u32,
    bg_corner_radius: i32,
    /// The ones a stacked block's row may round; draw.fillTextBackground squares those at the overlay's sides.
    bg_corners: Corners,
    /// Drawn as circles in place of `text`, which is then empty.
    lasers: ?LaserLine = null,
};

/// The single-rect text runs one render lays out, before any of them is drawn.
const Layout = struct {
    width: usize,
    height: usize,
    lines: [MAX_LINES]DrawLine = undefined,
    line_count: usize = 0,
    /// The lines' formatted text lives here, so a Layout is never copied once built.
    text_buffers: [MAX_LINES][TEXT_BUFFER_SIZE]u8 = undefined,
    used_text_count: usize = 0,

    /// Short stat text only, so it can't outgrow its buffer in practice; "---" if it somehow does.
    fn print(self: *Layout, comptime text_format: []const u8, args: anytype) []const u8 {
        return std.mem.print(self.nextTextBuffer(), text_format, args) catch "---";
    }

    fn nextTextBuffer(self: *Layout) *[TEXT_BUFFER_SIZE]u8 {
        defer self.used_text_count += 1;
        return &self.text_buffers[self.used_text_count];
    }

    fn position(self: *const Layout, anchor: TextPosition, dimensions: TextDimensions, offset_x: i32, offset_y: i32) TextOrigin {
        return draw.calculateTextPosition(anchor, dimensions, .{ .width = self.width, .height = self.height }, offset_x, offset_y);
    }

    fn add(self: *Layout, line: DrawLine) void {
        self.lines[self.line_count] = line;
        self.line_count += 1;
    }

    fn addAt(self: *Layout, font: Font, text: []const u8, dimensions: TextDimensions, placement: Placement) void {
        const origin = self.position(placement.anchor, dimensions, placement.offset_x, placement.offset_y);
        self.add(.{
            .font = font,
            .text = text,
            .render_origin = origin,
            .background_origin = origin,
            .background_dimensions = dimensions,
            .color = placement.color,
            .bg_color = placement.bg_color,
            .bg_corner_radius = placement.bg_corner_radius,
            .bg_corners = .full,
        });
    }

    /// One block anchored at `placement.anchor`, so Bottom and Center positions count every line.
    /// `laser_line`: drawn after the first text, on its row, and added last.
    fn addStack(self: *Layout, font: Font, texts: []const []const u8, laser_line: ?LaserLine, placement: Placement) void {
        var dimensions: [MAX_STACK_LINES]TextDimensions = undefined;
        for (texts, 0..) |text, i| dimensions[i] = draw.measureText(font, text);
        const first_text_width = if (texts.len > 0) dimensions[0].width else 0;
        const lasers_width: usize = if (laser_line) |line| @intCast(laser_glyphs.TEXT_GAP + line.size.width(line.lasers.fitted_count)) else 0;
        if (texts.len > 0) dimensions[0].width += lasers_width;

        var block: TextDimensions = .{ .width = 0, .height = 0 };
        for (dimensions[0..texts.len]) |line_dimensions| {
            block.width = @max(block.width, line_dimensions.width);
            block.height += line_dimensions.height;
        }
        const origin = self.position(placement.anchor, block, placement.offset_x, placement.offset_y);
        const horizontal_align = draw.horizontalAlignOf(placement.anchor);
        var y = origin.y;
        for (texts, dimensions[0..texts.len], 0..) |text, line_dimensions, i| {
            var corners: Corners = .empty;
            if (i == 0) corners.setUnion(.initMany(&.{ .top_left, .top_right }));
            if (i == texts.len - 1) corners.setUnion(.initMany(&.{ .bottom_left, .bottom_right }));
            self.add(.{
                .font = font,
                .text = text,
                .render_origin = .{ .x = draw.alignedLineX(origin.x, block.width, line_dimensions.width, horizontal_align), .y = y },
                .background_origin = .{ .x = origin.x, .y = y },
                .background_dimensions = .{ .width = block.width, .height = line_dimensions.height },
                .color = placement.color,
                .bg_color = placement.bg_color,
                .bg_corner_radius = placement.bg_corner_radius,
                .bg_corners = corners,
            });
            y += @as(i32, @intCast(line_dimensions.height));
        }
        const line = laser_line orelse return;
        if (texts.len == 0) return;
        // Its background is only the first row's part past the text.
        const text_right = draw.alignedLineX(origin.x, block.width, dimensions[0].width, horizontal_align) + @as(i32, @intCast(first_text_width));
        self.add(.{
            .font = font,
            .text = "",
            .render_origin = .{ .x = text_right - draw.TEXT_PADDING_X * 2 + laser_glyphs.TEXT_GAP, .y = origin.y },
            .background_origin = .{ .x = text_right, .y = origin.y },
            .background_dimensions = .{ .width = lasers_width, .height = dimensions[0].height },
            .color = placement.color,
            .bg_color = placement.bg_color,
            .bg_corner_radius = placement.bg_corner_radius,
            .bg_corners = .empty,
            .lasers = line,
        });
    }
};

/// Lines in their own colours under one background, drawn last so nothing covers them.
const NotificationBlock = struct {
    font: Font,
    origin: TextOrigin,
    dimensions: TextDimensions,
    line_heights: [look.MAX_NOTIFICATION_LINES]usize,
};

/// For the window's own DPI; scales the stat fonts, whose config isn't in RenderSettings.
const Fonts = struct {
    cache: *FontCache,
    dpi: u32,
    scale: f32,

    fn get(self: Fonts, slot: font_cache_mod.FontSlot, name: []const u8, size: i32, weight: types.FontWeight) !Font {
        return self.cache.get(slot, self.dpi, name, size, weight);
    }

    fn scaled(self: Fonts, slot: font_cache_mod.FontSlot, name: []const u8, size: i32, weight: types.FontWeight) !Font {
        return self.cache.get(slot, self.dpi, name, scalePixels(size, self.scale), weight);
    }
};

pub fn renderThumbnailOverlay(font_cache: *FontCache, thumbnail: *ThumbnailWindow, settings: RenderSettings, config: *const config_mod.Config) !void {
    try renderOverlay(font_cache, &thumbnail.render_cache, &thumbnail.windows, thumbnail, settings, config);
}

/// `cache` must belong to `target`, since it holds that pair's bitmap.
pub fn renderOverlay(font_cache: *FontCache, cache: *RenderCache, target: *const thumbnail_windows.Pair, thumbnail: *const ThumbnailWindow, settings: RenderSettings, config: *const config_mod.Config) !void {
    // Only the first: a live size edit resizes every thumbnail each frame.
    const is_first = cache.bitmap == null;
    const overlay = try overlay_bitmap.OverlayBitmap.ensureSize(&cache.bitmap, settings.overlay_width, settings.overlay_height);
    if (is_first) slog.debug("Allocated overlay bitmap {}x{} for {s}", .{ settings.overlay_width, settings.overlay_height, thumbnail.character_name });
    overlay.clear();

    if (settings.shows_exclusion_overlay) {
        draw.drawExclusionOverlay(overlay.canvas(), settings.exclusion_overlay_color, settings.exclusion_overlay_style);
    }
    if (settings.shows_check_mark_overlay) {
        draw.drawCheckMarkOverlay(overlay.canvas(), settings.check_mark_overlay_color, settings.check_mark_overlay_style);
    }

    const dpi = thumbnail.windows.dpi();
    const fonts: Fonts = .{ .cache = font_cache, .dpi = dpi, .scale = geometry.dpiToScale(dpi) };
    const pen = overlay.pen();
    const pixels = overlay.canvas();
    var layout: Layout = .{ .width = pixels.width, .height = pixels.height };

    // Added in painting order: a later background covers an earlier overlapping one.
    try addCharacterName(&layout, fonts, cache, settings);
    try addSystemName(&layout, fonts, cache, settings);
    try addGroupBadge(&layout, fonts, cache, settings);
    try addSessionTimer(&layout, fonts, settings);
    if (settings.shows_text) {
        const stats = &settings.stats;
        try addCombat(&layout, fonts, config, stats, settings);
        try addMining(&layout, fonts, config, stats, settings);
        try addBounty(&layout, fonts, config, stats, settings);
        try addResources(&layout, fonts, config, stats, settings);
        try addPing(&layout, fonts, config, stats, settings);
    }
    const notifications = try layoutNotifications(&layout, fonts, settings);

    const lines = layout.lines[0..layout.line_count];
    // Before the border, so it paints over them.
    for (lines) |line| {
        // Inside its row's background, which a square fill here would unround.
        if (line.lasers != null) continue;
        draw.fillTextBackground(overlay.canvas(), line.background_origin.x, line.background_origin.y, line.background_dimensions.width, line.background_dimensions.height, line.bg_color, line.bg_corner_radius, line.bg_corners);
    }
    if (notifications) |block| {
        draw.fillTextBackground(overlay.canvas(), block.origin.x, block.origin.y, block.dimensions.width, block.dimensions.height, settings.notifications_bg_color, settings.notifications_bg_corner_radius, .full);
    }

    if (settings.shows_border) {
        draw.drawBorder(overlay.canvas(), @intCast(settings.border_width), settings.border_color, settings.border_style);
    }

    for (lines) |line| {
        if (line.lasers) |laser_line| {
            const center_y = line.render_origin.y + @as(i32, @intCast(line.background_dimensions.height / 2));
            laser_glyphs.draw(overlay.canvas(), laser_line.size, laser_line.lasers, line.render_origin.x + draw.TEXT_PADDING_X, center_y, line.color | 0xFF00_0000);
            continue;
        }
        draw.renderText(&pen, line.font, line.text, line.render_origin.x, line.render_origin.y, line.color);
    }
    if (notifications) |block| {
        var y = block.origin.y;
        for (settings.notification_lines[0..settings.notification_line_count], block.line_heights[0..settings.notification_line_count]) |line, line_height| {
            if (line.lead_length > 0) {
                draw.renderTextWithLead(&pen, block.font, line.text, line.lead_length, line.lead_color, block.origin.x, y, line.color);
            } else {
                draw.renderText(&pen, block.font, line.text, block.origin.x, y, line.color);
            }
            y += @as(i32, @intCast(line_height));
        }
    }

    var change = overlay.shown_rows.change(overlay.canvas());
    if (cache.shown_alpha != settings.overlay_alpha) change = .whole;
    cache.shown_alpha = settings.overlay_alpha;
    switch (change) {
        .none => {},
        .rows => |rows| target.presentRows(overlay, settings.overlay_alpha, rows),
        .whole => target.present(overlay, settings.overlay_alpha),
    }
}

/// Reads what only the OS can tell (DPI, client size, minimized, the clock), and look.renderSettings decides the rest from the client's `readings`.
pub fn createRenderSettings(config: *const config_mod.Config, thumbnail: *const ThumbnailWindow, readings: roster.Readings, marks: look.Marks, active_source: ?window_id.WindowId) RenderSettings {
    // Read live, so fonts and size track the monitor this window is on now.
    const dpi_scale = geometry.dpiToScale(thumbnail.windows.dpi());
    const size = overlaySize(config, thumbnail, dpi_scale);
    const now: clock.Ticks = .now();
    return look.renderSettings(config, &.{
        .state = thumbnail.effectiveRenderState(active_source, readings.alerts),
        .is_shown = thumbnail.isShown(readings.alerts),
        .is_focused = thumbnail.isFocused(active_source),
        .is_hovered = thumbnail.is_hovered,
        .marks = marks,
        .is_hidden_for_character = thumbnail.cached_is_thumbnail_hidden,
        .display_name = thumbnail.cached_display_name,
        .system_name = thumbnail.system_name,
        .group_badge_label = thumbnail.cached_group_badge_label,
        .character_color = thumbnail.cached_character_color,
        .system_color = thumbnail.cached_system_color,
        .border_colors = thumbnail.cached_border_colors,
        .opacity = thumbnail.cached_opacity,
        .session_minutes = readings.sessionMinutes(now),
        .stats = readings.stats,
        .notifications = readings.alerts,
        .overlay_width = size.width,
        .overlay_height = size.height,
        .dpi_scale = dpi_scale,
        .now = now,
    });
}

fn addCharacterName(layout: *Layout, fonts: Fonts, cache: *RenderCache, settings: RenderSettings) !void {
    if (!settings.shows_character_name) return;
    try addStyledText(layout, fonts, .main, settings.display_name, settings.character_name_style, &cache.character_name);
}

fn addSystemName(layout: *Layout, fonts: Fonts, cache: *RenderCache, settings: RenderSettings) !void {
    if (!settings.shows_system_name) return;
    try addStyledText(layout, fonts, .system_name, settings.system_name, settings.system_name_style, &cache.system_name);
}

fn addGroupBadge(layout: *Layout, fonts: Fonts, cache: *RenderCache, settings: RenderSettings) !void {
    if (!settings.shows_group_badge) return;
    try addStyledText(layout, fonts, .group_badge, settings.group_badge_text, settings.group_badge_style, &cache.group_badge);
}

fn addSessionTimer(layout: *Layout, fonts: Fonts, settings: RenderSettings) !void {
    if (!settings.shows_session_timer) return;
    try addStyledText(layout, fonts, .session_timer, format.formatSessionDuration(layout.nextTextBuffer(), settings.session_minutes), settings.session_timer_style, null);
}

/// Measured through `cache` when given, for a text that rarely changes.
fn addStyledText(layout: *Layout, fonts: Fonts, slot: font_cache_mod.FontSlot, text: []const u8, text_style: TextStyle, cache: ?*MeasuredText) !void {
    const font = try fonts.get(slot, text_style.font_name, text_style.font_size, text_style.font_weight);
    const dimensions = if (cache) |measured| measured.measure(font, text, text_style) else draw.measureText(font, text);
    layout.addAt(font, text, dimensions, .{
        .anchor = text_style.position,
        .offset_x = text_style.offset_x,
        .offset_y = text_style.offset_y,
        .color = text_style.color,
        .bg_color = text_style.bg_color,
        .bg_corner_radius = text_style.bg_corner_radius,
    });
}

fn addCombat(layout: *Layout, fonts: Fonts, config: *const config_mod.Config, stats: *const ActivityStats, settings: RenderSettings) !void {
    const combat = &config.thumbnail.combat_text;
    if (!combat.shown) return;
    const incoming = if (combat.incoming.shown) stats.shownIncoming() else null;
    if (incoming) |rate| {
        const style = &combat.incoming.style;
        const font = try fonts.scaled(.combat, style.font_name, style.font_size, style.font_weight);
        const text = statText(layout, .{ .kind = .incoming_dps, .value = rate, .has_prefix = combat.incoming.show_prefix });
        layout.addAt(font, text, draw.measureText(font, text), .{
            .anchor = style.position,
            .offset_x = style.offset_x,
            .offset_y = style.offset_y,
            .color = combat.incoming.color,
            .bg_color = settings.combat_incoming_bg_color,
            .bg_corner_radius = scalePixels(style.bg_corner_radius, fonts.scale),
        });
    }
    const outgoing = if (combat.outgoing.shown) stats.shownOutgoing() else null;
    if (outgoing) |rate| {
        const style = &combat.outgoing.style;
        const font = try fonts.scaled(.combat_outgoing, style.font_name, style.font_size, style.font_weight);
        const text = statText(layout, .{ .kind = .outgoing_dps, .value = rate, .has_prefix = combat.outgoing.show_prefix });
        layout.addAt(font, text, draw.measureText(font, text), .{
            .anchor = style.position,
            .offset_x = style.offset_x,
            .offset_y = style.offset_y,
            .color = combat.outgoing.color,
            .bg_color = settings.combat_outgoing_bg_color,
            .bg_corner_radius = scalePixels(style.bg_corner_radius, fonts.scale),
        });
    }
}

fn addMining(layout: *Layout, fonts: Fonts, config: *const config_mod.Config, stats: *const ActivityStats, settings: RenderSettings) !void {
    const mining = &config.thumbnail.mining_text;
    if (!mining.shown) return;
    const rate = stats.shownMining() orelse return;
    const font = try fonts.scaled(.mining, mining.style.font_name, mining.style.font_size, mining.style.font_weight);

    var texts: [MAX_STACK_LINES][]const u8 = undefined;
    var text_count: usize = 1;
    const unit = config.mining.m3_rate_unit;
    texts[0] = statText(layout, .{ .kind = .mining_volume, .value = rate * unit.seconds(), .has_prefix = mining.show_prefix, .unit = unit });

    const isk_rate = if (mining.show_isk_rate) stats.shownMiningIsk() else null;
    if (isk_rate) |isk_per_second| {
        const isk_unit = config.mining.isk_rate_unit;
        texts[text_count] = statText(layout, .{ .kind = .mining_isk, .value = isk_per_second * isk_unit.seconds(), .has_prefix = false, .unit = isk_unit });
        text_count += 1;
    }
    var laser_line: ?LaserLine = null;
    if (settings.mining_fitted_lasers > 0) {
        const lasers: laser_glyphs.Lasers = .{ .active_count = settings.mining_active_lasers, .fitted_count = settings.mining_fitted_lasers };
        laser_line = .{ .lasers = lasers, .size = .forFont(@floatFromInt(scalePixels(mining.style.font_size, fonts.scale))) };
    }
    layout.addStack(font, texts[0..text_count], laser_line, .{
        .anchor = mining.style.position,
        .offset_x = mining.style.offset_x,
        .offset_y = mining.style.offset_y,
        .color = mining.color,
        .bg_color = settings.mining_bg_color,
        .bg_corner_radius = scalePixels(mining.style.bg_corner_radius, fonts.scale),
    });
}

fn addBounty(layout: *Layout, fonts: Fonts, config: *const config_mod.Config, stats: *const ActivityStats, settings: RenderSettings) !void {
    const bounty = &config.thumbnail.bounty_text;
    if (!bounty.shown) return;
    const isk_per_second = stats.shownBounty() orelse return;
    const font = try fonts.scaled(.bounty, bounty.style.font_name, bounty.style.font_size, bounty.style.font_weight);
    const unit = config.bounty.isk_rate_unit;
    const text = statText(layout, .{ .kind = .bounty_isk, .value = isk_per_second * unit.seconds(), .has_prefix = bounty.show_prefix, .unit = unit });
    layout.addAt(font, text, draw.measureText(font, text), .{
        .anchor = bounty.style.position,
        .offset_x = bounty.style.offset_x,
        .offset_y = bounty.style.offset_y,
        .color = bounty.color,
        .bg_color = settings.bounty_bg_color,
        .bg_corner_radius = scalePixels(bounty.style.bg_corner_radius, fonts.scale),
    });
}

fn statText(layout: *Layout, reading: stat_text.Reading) []const u8 {
    var writer: std.Io.Writer = .fixed(layout.nextTextBuffer());
    stat_text.write(&writer, reading);
    return writer.buffered();
}

fn addResources(layout: *Layout, fonts: Fonts, config: *const config_mod.Config, stats: *const ActivityStats, settings: RenderSettings) !void {
    const resources = &config.thumbnail.resources_text;
    if (!resources.shown or !stats.has_resources) return;
    const font = try fonts.scaled(.resources, resources.style.font_name, resources.style.font_size, resources.style.font_weight);

    var texts: [MAX_STACK_LINES][]const u8 = undefined;
    var text_count: usize = 0;
    if (resources.show_cpu) {
        texts[text_count] = layout.print("CPU: {d:.0}%", .{stats.cpu_percent});
        text_count += 1;
    }
    if (resources.show_ram) {
        texts[text_count] = layout.print("RAM: {d:.0}MB", .{stats.ram_mb});
        text_count += 1;
    }
    if (resources.show_vram and stats.has_vram) {
        texts[text_count] = layout.print("VRAM: {d:.0}MB", .{stats.vram_mb});
        text_count += 1;
    }
    if (text_count > 0) layout.addStack(font, texts[0..text_count], null, .{
        .anchor = resources.style.position,
        .offset_x = resources.style.offset_x,
        .offset_y = resources.style.offset_y,
        .color = resources.color,
        .bg_color = settings.resources_bg_color,
        .bg_corner_radius = scalePixels(resources.style.bg_corner_radius, fonts.scale),
    });
}

fn addPing(layout: *Layout, fonts: Fonts, config: *const config_mod.Config, stats: *const ActivityStats, settings: RenderSettings) !void {
    const ping = &config.thumbnail.ping_text;
    if (!ping.shown or !stats.has_ping) return;
    const font = try fonts.scaled(.ping, ping.style.font_name, ping.style.font_size, ping.style.font_weight);
    const text = if (stats.ping_ms) |ms| layout.print("{d} ms", .{ms}) else layout.print("?? ms", .{});
    layout.addAt(font, text, draw.measureText(font, text), .{
        .anchor = ping.style.position,
        .offset_x = ping.style.offset_x,
        .offset_y = ping.style.offset_y,
        .color = ping.color,
        .bg_color = settings.ping_bg_color,
        .bg_corner_radius = scalePixels(ping.style.bg_corner_radius, fonts.scale),
    });
}

/// Not size-cached: the stack changes too often for a cache to hit.
fn layoutNotifications(layout: *Layout, fonts: Fonts, settings: RenderSettings) !?NotificationBlock {
    if (!settings.shows_notifications or settings.notification_line_count == 0) return null;
    const font = try fonts.get(.notification, settings.notifications_font_name, settings.notifications_font_size, settings.notifications_font_weight);
    var block: NotificationBlock = .{ .font = font, .origin = undefined, .dimensions = .{ .width = 0, .height = 0 }, .line_heights = undefined };
    for (settings.notification_lines[0..settings.notification_line_count], 0..) |line, i| {
        const dimensions = draw.measureText(font, line.text);
        block.line_heights[i] = dimensions.height;
        block.dimensions.width = @max(block.dimensions.width, dimensions.width);
        block.dimensions.height += dimensions.height;
    }
    block.origin = layout.position(settings.notifications_position, block.dimensions, settings.notifications_offset_x, settings.notifications_offset_y);
    return block;
}

/// A space's window size as already laid out, else the configured or per-character size at the window's DPI.
fn overlaySize(config: *const config_mod.Config, thumbnail: *const ThumbnailWindow, dpi_scale: f32) geometry.Size {
    if (spaces.spaceFor(config, thumbnail.character_name) != null) {
        if (thumbnail.windows.clientSize()) |laid_out| {
            if (laid_out.width > 0 and laid_out.height > 0) return laid_out;
        } else {
            slog.debug("Failed to read the laid-out size of '{s}', using the configured one", .{thumbnail.character_name});
        }
    }
    const character_size = thumbnail.cached_thumbnail_size;
    const width = if (character_size) |own_size| own_size.width orelse config.thumbnail.width else config.thumbnail.width;
    const height = if (character_size) |own_size| own_size.height orelse config.thumbnail.height else config.thumbnail.height;
    return .{ .width = scalePixels(width, dpi_scale), .height = scalePixels(height, dpi_scale) };
}
