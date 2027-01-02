//! Draws the Map Panel's tooltips and notices, each a box of text.
const std = @import("std");
const overlay_bitmap = @import("../../platform/overlay_bitmap.zig");
const geometry = @import("../../util/geometry.zig");
const fixed_text = @import("../../util/fixed_text.zig");
const config_mod = @import("../../config.zig");
const panel_chrome = @import("../panel_chrome.zig");
const popup_look = @import("../popup_look.zig");
const destinations_mod = @import("../destinations.zig");
const client_pins = @import("client_pins.zig");
const look = @import("look.zig");
const marks = @import("marks.zig");
const scene_mod = @import("scene.zig");
const state_mod = @import("state.zig");
const text_mod = @import("text.zig");
const activity_mod = @import("../../map/activity.zig");
const evestars = @import("../../map/evestars.zig");
const universe = @import("../../map/universe.zig");

const Activity = activity_mod.Activity;
const AvoidList = evestars.AvoidList;
const Destinations = destinations_mod.Destinations;
const Font = panel_chrome.Font;
const MapState = state_mod.MapState;
const OverlayBitmap = overlay_bitmap.OverlayBitmap;
const Rect = geometry.Rect;
const Scene = scene_mod.Scene;
const SystemIndex = universe.SystemIndex;
const Writer = panel_chrome.Writer;

pub const Fonts = struct {
    chrome: panel_chrome.Text,
    /// A detailed tooltip's title.
    strong_font: Font,
};

/// Where a tooltip's parts go, measured once so sizing and drawing agree; offsets are from its box's corner.
const TooltipShape = struct {
    size: geometry.Point,
    padding: geometry.Point,
    rows_top: i32,
    row_height: i32,
    /// From a labelled line's left to its text; 0 without labels.
    label_column: i32,
};

/// What a tooltip reads, for one render.
pub const Tooltips = struct {
    /// Borrowed for one render.
    state: *const MapState,
    /// Borrowed for one render.
    config: *const config_mod.Config,
    areas: look.Areas,
    has_eve_stars: bool,
    /// Eve Stars' sums for the metric's picked span, null without them; borrowed for one render.
    activity: ?*const Activity,

    pub fn drawTooltip(self: *const Tooltips, bitmap: *const OverlayBitmap, writer: *Writer, scene: Scene, fonts: Fonts, now_ms: u64) void {
        const tooltip = self.tooltipFor(scene, now_ms) orelse return;
        if (tooltip.line_count == 0) return;
        const shape = tooltipShape(writer, &tooltip, fonts);
        var anchor = self.hoverAnchor();
        // Past a pin that leans right, which the tooltip would cover.
        if (self.hoveredPin()) |pin| anchor.x = @max(anchor.x, pin.headPoint().x);
        drawTextBox(bitmap, writer, &tooltip, popup_look.tooltipBox(self.areas.body, anchor.x, anchor.y, shape.size.x, shape.size.y), fonts, shape);
    }

    fn tooltipFor(self: *const Tooltips, scene: Scene, now_ms: u64) ?text_mod.Tooltip {
        if (self.state.is_pin_hovered) return self.clientsTooltip();
        const colors = &self.config.map_panel.colors;
        const system: SystemIndex = switch (self.state.hover) {
            .none, .title, .toggle, .bar, .metric, .span, .intel_header, .card_tab, .intel_row, .kill_row, .intel_scrollbar, .intel_body, .wormhole_header, .wormhole_tab, .wormhole_row, .timer_header, .timer_row, .route_header, .route_row, .pinned_header, .pinned_row, .legend_header, .popup_row, .submenu_row, .nested_row, .search_box => return null,
            .reset => return text_mod.resetTooltip(self.state.homeRegion(self.config.map_panel.follow_active)),
            .map_control => |control| return text_mod.mapControlTooltip(control, self.config.map_panel.always_on_top),
            .region => |region| {
                return text_mod.regionTooltip(colors, .{
                    .region = region,
                    .system_count = self.state.overview.bubbles[region.toInt()].system_count,
                    .client_count = self.state.marks.countIn(region),
                    .reach = if (self.state.reach) |*reach| reach else null,
                    .storms = scene.shownStorms(self.config),
                    .incursions = scene.shownIncursions(self.config),
                    .campaigns = scene.shownCampaigns(self.config),
                });
            },
            .exit => |exit_index| {
                const exit = self.state.layout.exits[exit_index.toInt()];
                return text_mod.exitTooltip(self.state.layout.nodes[exit.from_index.toInt()].system, exit.destination);
            },
            .portal => |portal_index| {
                const portal = self.state.layout.portals[portal_index.toInt()];
                const from = self.state.layout.nodes[portal.from_index.toInt()].system;
                switch (portal.target) {
                    .hub => |hub| return text_mod.portalTooltip(colors, scene.shownWormholes(self.config) orelse return null, from, hub),
                    .system => |to| return text_mod.bridgeTooltip(colors, scene.shownBridges(self.config, self.has_eve_stars) orelse return null, from, to),
                }
            },
            .node => |node| self.state.layout.nodes[node.toInt()].system,
        };
        var facts: text_mod.SystemFacts = .{
            .system = system,
            .stats = scene.stats,
            .activity = self.activity,
            .avoided_area = if (self.has_eve_stars) avoidedArea(&scene.destinations.avoid, system) else null,
            .reach = if (self.state.reach) |*reach| reach else null,
            .storms = scene.shownStorms(self.config),
            .incursions = scene.shownIncursions(self.config),
            .campaigns = scene.shownCampaigns(self.config),
            .wormholes = scene.shownWormholes(self.config),
            .bridges = scene.shownBridges(self.config, self.has_eve_stars),
            .now_seconds = scene.now_seconds,
            .peering = self.peeringOf(system),
        };
        var labels: [marks.MAX_MARKS][]const u8 = undefined;
        facts.characters = self.state.marks.labelsAt(system, &labels);
        if (scene.pins.find(system, self.config.intel.shrinkMs(), now_ms)) |pin| {
            facts.intel_message = pin.message();
            facts.intel_age_ms = now_ms -| pin.seen_ms;
            facts.is_intel_clear = pin.is_clear;
        }
        return text_mod.systemTooltip(colors, facts);
    }

    /// Only a border system just past the regions can be peered through, by Shift+clicking it.
    fn peeringOf(self: *const Tooltips, system: SystemIndex) text_mod.Peering {
        const layout = &self.state.layout;
        const node = layout.nodeOf(system) orelse return .unavailable;
        if (!layout.isBorder(node) or !layout.regions.isJustPast(system)) return .unavailable;
        const is_peered = std.mem.findScalar(u32, self.config.map_panel.peered_system_ids.items, universe.systemInfo(system).id) != null;
        return if (is_peered) .peered else .available;
    }

    /// The active client first, if it's there; null once they've all left.
    fn clientsTooltip(self: *const Tooltips) ?text_mod.Tooltip {
        const pin = self.hoveredPin() orelse return null;
        var buffer: [marks.MAX_MARKS]marks.Mark = undefined;
        const place: text_mod.ClientPlace = if (self.state.hover == .region) .{ .region = self.state.hover.region } else .{ .system = pin.place.mark.system };
        return text_mod.clientsTooltip(&self.config.map_panel.colors, place, self.marksAt(pin, &buffer));
    }

    /// Null while no pin is hovered, or once the clients there have left.
    fn hoveredPin(self: *const Tooltips) ?*const client_pins.Pin {
        if (!self.state.is_pin_hovered) return null;
        for (self.state.pins.slice()) |*pin| {
            if (self.isHovered(pin.place.mark.system)) return pin;
        }
        return null;
    }

    fn isHovered(self: *const Tooltips, system: SystemIndex) bool {
        if (self.state.hover == .node) return self.state.layout.nodes[self.state.hover.node.toInt()].system == system;
        if (self.state.hover == .region) return universe.systemInfo(system).region == self.state.hover.region;
        return false;
    }

    /// `pin`'s own client first, then the rest there in the roster's order.
    fn marksAt(self: *const Tooltips, pin: *const client_pins.Pin, buffer: *[marks.MAX_MARKS]marks.Mark) []const marks.Mark {
        const lead = pin.place.mark;
        buffer[0] = lead;
        var count: usize = 1;
        for (self.state.marks.slice()) |mark| {
            if (mark.source_window == lead.source_window or !self.isHovered(mark.system)) continue;
            buffer[count] = mark;
            count += 1;
        }
        return buffer[0..count];
    }

    fn hoverAnchor(self: *const Tooltips) geometry.Point {
        return switch (self.state.hover) {
            .node => |node| .{ .x = self.state.layout.nodes[node.toInt()].x, .y = self.state.layout.nodes[node.toInt()].y },
            .exit => |exit_index| .{ .x = self.state.layout.exits[exit_index.toInt()].x, .y = self.state.layout.exits[exit_index.toInt()].y },
            .portal => |portal_index| .{ .x = self.state.layout.portals[portal_index.toInt()].x, .y = self.state.layout.portals[portal_index.toInt()].y },
            .region => |region| .{ .x = self.state.overview.bubbles[region.toInt()].x, .y = self.state.overview.bubbles[region.toInt()].y },
            // Back by the gaps the tooltip leaves, so it lines up under the button.
            .reset => .{ .x = self.state.chrome.reset.left - 2 * popup_look.TOOLTIP_PADDING, .y = self.state.chrome.reset.bottom },
            .map_control => |control| blk: {
                const box = self.areas.mapControlBox(control);
                // Up by the gap the grid leaves, so the tooltip sits level with the control.
                break :blk .{ .x = box.left, .y = box.top - popup_look.TOOLTIP_PADDING };
            },
            .none, .title, .toggle, .bar, .metric, .span, .intel_header, .card_tab, .intel_row, .kill_row, .intel_scrollbar, .intel_body, .wormhole_header, .wormhole_tab, .wormhole_row, .timer_header, .timer_row, .route_header, .route_row, .pinned_header, .pinned_row, .legend_header, .popup_row, .submenu_row, .nested_row, .search_box => .{ .x = 0, .y = 0 },
        };
    }
};

/// `config` hides the characters a notice names while names are hidden.
pub fn drawNotice(bitmap: *const OverlayBitmap, writer: *Writer, config: *const config_mod.Config, destinations: *const Destinations, areas: look.Areas, toggle_bar: Rect, fonts: Fonts) void {
    var notice = destinations.notice orelse return;
    for (notice.lines[0..notice.line_count]) |*line| {
        var hidden_buffer: [fixed_text.MAX_LENGTH]u8 = undefined;
        line.* = .print("{s}", .{config.withHiddenNames(line.slice(), &hidden_buffer)});
    }
    const tooltip = text_mod.noticeTooltip(&notice);
    if (tooltip.line_count == 0) return;
    const shape = tooltipShape(writer, &tooltip, fonts);
    drawTextBox(bitmap, writer, &tooltip, noticeBox(areas, toggle_bar, shape.size), fonts, shape);
}

/// Says the map's spread is still being worked out, in a notice's place; `step` is look.spinnerStepAt's.
pub fn drawSpreading(bitmap: *const OverlayBitmap, writer: *Writer, accent: u32, areas: look.Areas, toggle_bar: Rect, text: panel_chrome.Text, step: usize) void {
    const padding = popup_look.TOOLTIP_PADDING;
    const spinner_size = text.name_height;
    const text_left = padding + spinner_size + look.SPINNER_GAP;
    writer.select(text.name_font);
    const box = noticeBox(areas, toggle_bar, .{
        .x = text_left + writer.width(text_mod.SPREADING_NOTICE) + padding,
        .y = text.name_height + 2 * padding,
    });
    const canvas = bitmap.canvas();
    popup_look.drawPopupBox(canvas, writer.theme, box);
    look.drawSpinner(canvas, .{ .x = box.left + padding + @divTrunc(spinner_size, 2), .y = box.center().y }, spinner_size, step, accent);
    writer.draw(text_mod.SPREADING_NOTICE, box.left + text_left, box.top + padding, writer.theme.colors.text);
}

/// Centred above `toggle_bar`.
fn noticeBox(areas: look.Areas, toggle_bar: Rect, size: geometry.Point) Rect {
    const area = areas.body;
    return .fromSized(.{
        .left = std.math.clamp(toggle_bar.center().x - @divTrunc(size.x, 2), area.left, @max(area.left, area.right - size.x)),
        .top = @max(area.top, toggle_bar.top - 2 * look.CARD_GAP - size.y),
        .width = size.x,
        .height = size.y,
    });
}

/// Empty when named on the list, else the area covering it; null when not avoided.
fn avoidedArea(avoid: *const AvoidList, system: SystemIndex) ?[]const u8 {
    return switch (avoid.avoidanceOf(system)) {
        .none => null,
        .listed => "",
        .in_area => avoid.areaName(system) orelse "",
    };
}

/// Measured as drawTextBox draws it; `tooltip` has a title.
fn tooltipShape(writer: *Writer, tooltip: *const text_mod.Tooltip, fonts: Fonts) TooltipShape {
    const text = fonts.chrome;
    const is_detailed = tooltip.isDetailed();
    const padding: geometry.Point = if (is_detailed) popup_look.titleInset(writer.theme, text.name_height) else .{ .x = popup_look.TOOLTIP_PADDING, .y = popup_look.TOOLTIP_PADDING };
    writer.select(tooltipTitleFont(tooltip, fonts));
    var header_width = writer.width(tooltip.line(0));
    if (tooltip.accent.length > 0) header_width += look.TOOLTIP_PART_GAP + writer.width(tooltip.accent.slice());
    if (tooltip.aside.length > 0) {
        writer.select(text.small_font);
        header_width += look.TOOLTIP_ASIDE_GAP + writer.width(tooltip.aside.slice());
    }

    writer.select(text.name_font);
    var label_column: i32 = 0;
    for (1..tooltip.line_count) |index| {
        const label = tooltip.label(index);
        if (label.len > 0) label_column = @max(label_column, writer.width(label) + look.TOOLTIP_LABEL_GAP);
    }
    var content_width = header_width;
    for (1..tooltip.line_count) |index| {
        const indent = if (tooltip.label(index).len > 0) label_column else 0;
        content_width = @max(content_width, indent + writer.width(tooltip.line(index)));
    }

    const row_gap: i32 = if (is_detailed) look.TOOLTIP_ROW_GAP else 0;
    const row_count: i32 = @intCast(tooltip.line_count - 1);
    const rule_room: i32 = if (is_detailed and row_count > 0) 2 * look.TOOLTIP_HEADER_GAP + 1 else 0;
    const rows_top = padding.y + text.name_height + rule_room;
    const rows_height = row_count * (text.name_height + row_gap) - if (row_count > 0) row_gap else 0;
    return .{
        .size = .{ .x = content_width + 2 * padding.x, .y = rows_top + rows_height + padding.y },
        .padding = padding,
        .rows_top = rows_top,
        .row_height = text.name_height + row_gap,
        .label_column = label_column,
    };
}

fn drawTextBox(bitmap: *const OverlayBitmap, writer: *Writer, tooltip: *const text_mod.Tooltip, box: Rect, fonts: Fonts, shape: TooltipShape) void {
    const text = fonts.chrome;
    const canvas = bitmap.canvas();
    const theme = writer.theme;
    const colors = &theme.colors;
    popup_look.drawPopupBox(canvas, theme, box);
    const left = box.left + shape.padding.x;
    const right = box.right - shape.padding.x;
    const top = box.top + shape.padding.y;
    if (shape.rows_top > shape.padding.y + text.name_height) look.drawDivider(canvas, theme, left, right, top + text.name_height + look.TOOLTIP_HEADER_GAP);

    writer.select(tooltipTitleFont(tooltip, fonts));
    const title_width = writer.drawFitted(tooltip.line(0), left, top, theme.ink(tooltip.lineColor(0)), right - left);
    if (tooltip.accent.length > 0) {
        const accent_left = left + title_width + look.TOOLTIP_PART_GAP;
        _ = writer.drawFitted(tooltip.accent.slice(), accent_left, top, theme.ink(tooltip.accent_color), right - accent_left);
    }
    if (tooltip.aside.length > 0) {
        writer.select(text.small_font);
        const aside = tooltip.aside.slice();
        writer.draw(aside, right - writer.width(aside), look.centeredTop(.{ .left = left, .top = top, .right = right, .bottom = top + text.name_height }, text.small_height), colors.muted);
    }

    writer.select(text.name_font);
    var y = box.top + shape.rows_top;
    for (1..tooltip.line_count) |index| {
        const label = tooltip.label(index);
        if (label.len > 0) writer.draw(label, left, y, colors.muted);
        const indent = if (label.len > 0) shape.label_column else 0;
        writer.draw(tooltip.line(index), left + indent, y, theme.ink(tooltip.lineColor(index)));
        y += shape.row_height;
    }
}

fn tooltipTitleFont(tooltip: *const text_mod.Tooltip, fonts: Fonts) Font {
    return if (tooltip.isDetailed()) fonts.strong_font else fonts.chrome.name_font;
}
