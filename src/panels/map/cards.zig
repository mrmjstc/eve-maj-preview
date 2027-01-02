//! Draws the Map Panel's cards: Intel and zKillboard, Thera and Turnur, sov timers, pinned systems and the planned route.
const std = @import("std");
const clock = @import("../../platform/clock.zig");
const overlay_bitmap = @import("../../platform/overlay_bitmap.zig");
const config_mod = @import("../../config.zig");
const history = @import("../../notifications/history.zig");
const history_rows = @import("../history_rows.zig");
const panel_chrome = @import("../panel_chrome.zig");
const panel_look = @import("../panel_look.zig");
const look = @import("look.zig");
const scene_mod = @import("scene.zig");
const state_mod = @import("state.zig");
const text_mod = @import("text.zig");
const universe = @import("../../map/universe.zig");
const wormholes = @import("../../map/wormholes.zig");
const zkill = @import("../../map/zkill.zig");
const security = @import("../../map/security.zig");

const Font = panel_chrome.Font;
const MapState = state_mod.MapState;
const OverlayBitmap = overlay_bitmap.OverlayBitmap;
const Scene = scene_mod.Scene;
const SystemIndex = universe.SystemIndex;
const Writer = panel_chrome.Writer;

/// Fits a wormhole row's longest ship size, its gap and a u16 of hours.
const DETAIL_TEXT_MAX = 16;
/// Fits a route row's jumps and kills, each a u32.
const ROUTE_DETAIL_MAX = 40;

/// A list card's line about one system.
const PlaceRow = struct {
    system: SystemIndex,
    /// Muted after the system's name, cut short before `detail`; borrowed for the draw.
    place: []const u8,
    /// Against the line's right, or empty; borrowed for the draw.
    detail: []const u8 = "",
    /// Null for muted.
    detail_color: ?u32 = null,
};

/// What the cards read and draw with, for one render.
pub const Cards = struct {
    /// Borrowed for one render.
    state: *const MapState,
    /// Borrowed for one render.
    config: *const config_mod.Config,
    chrome: panel_chrome.Text,
    /// The cards' headings and a picked tab.
    strong_font: Font,

    /// The reports or kills its view shows, two lines each, under its tabs.
    pub fn drawIntelCard(self: *const Cards, bitmap: *const OverlayBitmap, writer: *Writer, card: *const look.IntelCard, entries: []const history.Entry, scene: Scene) void {
        look.drawIntelCard(bitmap.canvas(), writer.theme, card, self.state.hoveredRow(.intel_row) orelse self.state.hoveredRow(.kill_row), self.state.hover == .intel_header);

        const text = self.chrome;
        const left = card.box.left + look.INTEL_PADDING_X;
        const right = card.box.right - look.INTEL_PADDING_X;
        const header_top = look.centeredTop(card.header, text.name_height);
        if (card.hasTabs()) {
            for (std.enums.values(look.CardTab), card.tabs.values) |tab, box| {
                const is_picked = tab == card.tab;
                writer.select(if (is_picked) self.strong_font else text.name_font);
                const tab_color = if (is_picked or self.state.isHovered(.card_tab, tab)) writer.theme.colors.text else writer.theme.colors.muted;
                writer.draw(text_mod.cardTabName(tab), box.left, header_top, tab_color);
            }
        } else {
            writer.select(self.strong_font);
            writer.draw(text_mod.cardTabName(card.tab), left, header_top, writer.theme.colors.text);
        }
        writer.select(text.name_font);
        if (card.is_collapsed) return;
        if (card.placement.row_count == 0) {
            var empty_buffer: [panel_chrome.MAX_TEXT_LENGTH]u8 = undefined;
            const empty = switch (card.tab) {
                .intel => history_rows.INTEL_EMPTY_TEXT,
                .kills => std.mem.print(&empty_buffer, "No kills in the last {d}m", .{self.config.map_panel.kill_lifetime_min}) catch unreachable,
            };
            _ = writer.drawFitted(empty, left, card.header.bottom + look.INTEL_PADDING_Y, writer.theme.colors.muted, right - left);
            return;
        }
        var list_writer = writer.onCanvas(card.listCanvas(bitmap.canvas()));
        switch (card.tab) {
            .intel => self.drawReportRows(&list_writer, card, entries),
            .kills => self.drawKillRows(&list_writer, card, scene),
        }
        panel_chrome.drawScrollbar(bitmap.canvas(), writer.theme, card.view, self.state.isIntelScrollbarLit());
    }

    /// A tab per hub, then a line per connection: its system, region, largest ship and hours left.
    pub fn drawWormholeCard(self: *const Cards, bitmap: *const OverlayBitmap, writer: *Writer, card: *const look.ListCard, scene: Scene) void {
        look.drawListCard(bitmap.canvas(), writer.theme, card, self.state.hoveredRow(.wormhole_row), self.state.hover == .wormhole_header);

        const text = self.chrome;
        const left = card.box.left + look.INTEL_PADDING_X;
        const right = card.box.right - look.INTEL_PADDING_X;
        const header_top = look.centeredTop(card.header, text.name_height);
        for (std.enums.values(wormholes.Hub), card.tabs.values) |hub, box| {
            const is_picked = hub == self.state.wormhole_hub;
            writer.select(if (is_picked) self.strong_font else text.name_font);
            const tab_color = if (is_picked or self.state.isHovered(.wormhole_tab, hub)) writer.theme.colors.text else writer.theme.colors.muted;
            writer.draw(text_mod.hubName(hub), box.left, header_top, tab_color);
        }
        const connections = scene.shownWormholes(self.config);
        writer.select(text.name_font);
        if (card.is_collapsed) return;
        const listed = connections orelse {
            _ = writer.drawFitted("Waiting for EVE-Scout", left, card.header.bottom + look.INTEL_PADDING_Y, writer.theme.colors.muted, right - left);
            return;
        };
        if (card.row_count == 0) {
            _ = writer.drawFitted("No connections reported", left, card.header.bottom + look.INTEL_PADDING_Y, writer.theme.colors.muted, right - left);
            return;
        }
        for (card.rows[0..card.row_count], 0..) |box, row_index| {
            const item = self.state.wormholeEntryAt(row_index) orelse break;
            const top = look.centeredTop(box, text.name_height);
            const connection = &listed.connections[item.index];
            var detail_buffer: [DETAIL_TEXT_MAX]u8 = undefined;
            const detail = std.mem.print(&detail_buffer, "{s}  {d}h", .{ text_mod.shipSizeShort(connection.ship_size), connection.remaining_hours }) catch unreachable;
            self.drawPlaceRow(writer, left, right, top, .{
                .system = item.system,
                .place = universe.regionName(universe.systemInfo(item.system).region),
                .detail = detail,
            });
        }
    }

    /// A line per sov timer: its system, constellation, and its countdown or the defender's score.
    pub fn drawTimerCard(self: *const Cards, bitmap: *const OverlayBitmap, writer: *Writer, card: *const look.ListCard, scene: Scene) void {
        look.drawListCard(bitmap.canvas(), writer.theme, card, self.state.hoveredRow(.timer_row), self.state.hover == .timer_header);

        const text = self.chrome;
        const left = card.box.left + look.INTEL_PADDING_X;
        const right = card.box.right - look.INTEL_PADDING_X;
        writer.select(self.strong_font);
        writer.draw("Sov timers", left, look.centeredTop(card.header, text.name_height), writer.theme.colors.text);
        writer.select(text.name_font);
        if (card.is_collapsed) return;
        const campaigns = scene.shownCampaigns(self.config) orelse return;
        for (card.rows[0..card.row_count], 0..) |box, row_index| {
            const entry = self.state.timerEntryAt(row_index) orelse break;
            const campaign = &campaigns.slice()[entry.index];
            const top = look.centeredTop(box, text.name_height);
            const timer = text_mod.timerText(campaign, scene.now_seconds);
            self.drawPlaceRow(writer, left, right, top, .{
                .system = campaign.system,
                .place = universe.constellationName(universe.systemInfo(campaign.system).constellation),
                .detail = timer.slice(),
                .detail_color = self.config.map_panel.colors.sov_timer_color,
            });
        }
    }

    /// A line per pinned system: its system and region.
    pub fn drawPinnedCard(self: *const Cards, bitmap: *const OverlayBitmap, writer: *Writer, card: *const look.ListCard) void {
        look.drawListCard(bitmap.canvas(), writer.theme, card, self.state.hoveredRow(.pinned_row), self.state.hover == .pinned_header);

        const text = self.chrome;
        const left = card.box.left + look.INTEL_PADDING_X;
        const right = card.box.right - look.INTEL_PADDING_X;
        writer.select(self.strong_font);
        writer.draw("Pinned", left, look.centeredTop(card.header, text.name_height), writer.theme.colors.text);
        writer.select(text.name_font);
        if (card.is_collapsed) return;
        for (card.rows[0..card.row_count], 0..) |box, row_index| {
            const system = self.state.pinnedEntryAt(row_index) orelse break;
            self.drawPlaceRow(writer, left, right, look.centeredTop(box, text.name_height), .{
                .system = system,
                .place = universe.regionName(universe.systemInfo(system).region),
            });
        }
    }

    /// A line per route: "Fastest" or the system it goes via, then its jumps and kills.
    pub fn drawRouteCard(self: *const Cards, bitmap: *const OverlayBitmap, writer: *Writer, card: *const look.ListCard, scene: Scene) void {
        const routes = if (scene.destinations.routes) |*shown| shown else return;
        look.drawClosableCard(bitmap.canvas(), writer.theme, card, self.state.hoveredRow(.route_row), self.state.hover == .route_header);

        const text = self.chrome;
        const left = card.box.left + look.INTEL_PADDING_X;
        const right = card.box.right - look.INTEL_PADDING_X;
        var title_buffer: [panel_chrome.MAX_TEXT_LENGTH]u8 = undefined;
        const title = std.mem.print(&title_buffer, "Route to {s}", .{universe.systemName(routes.to)}) catch unreachable;
        writer.select(self.strong_font);
        _ = writer.drawFitted(title, left, look.centeredTop(card.header, text.name_height), writer.theme.colors.text, right - look.HEADER_GLYPH_ROOM - left);
        writer.select(text.name_font);
        for (card.rows[0..card.row_count], routes.slice()[0..card.row_count]) |box, *route| {
            const top = look.centeredTop(box, text.name_height);
            var detail_buffer: [ROUTE_DETAIL_MAX]u8 = undefined;
            const detail = std.mem.print(&detail_buffer, "{d} jumps, {d} kills", .{ route.jumps, route.kills_last_hour }) catch unreachable;
            const detail_width = writer.width(detail);
            writer.draw(detail, right - detail_width, top, writer.theme.colors.muted);
            var name_buffer: [panel_chrome.MAX_TEXT_LENGTH]u8 = undefined;
            const name = if (route.via) |via| std.mem.print(&name_buffer, "Via {s}", .{universe.systemName(via)}) catch unreachable else "Fastest";
            _ = writer.drawFitted(name, left, top, writer.theme.colors.text, right - detail_width - look.LEGEND_VALUE_GAP - left);
        }
    }

    /// Under their distances' headings while grouped; `writer` draws on the card's listCanvas.
    fn drawReportRows(self: *const Cards, writer: *Writer, card: *const look.IntelCard, entries: []const history.Entry) void {
        const text = self.chrome;
        const left = card.box.left + look.INTEL_PADDING_X;
        const right = card.box.right - look.INTEL_PADDING_X;
        writer.select(text.small_font);
        history_rows.drawDistanceHeadings(writer.pen.canvas, writer, &card.placement.headings, .{
            .left = left,
            .right = right,
            .offset = card.view.offset,
            .rule_color = writer.theme.controls.divider,
        });
        const now: clock.Ticks = .now();
        const intel_settings = &self.config.intel_panel;
        for (self.state.intel_rows.items[0..card.placement.row_count], 0..) |row, row_index| {
            const box = card.rowInList(row_index) orelse continue;
            history_rows.drawStacked(writer, text, entries, row, &self.config.notifications, .{
                .left = left,
                .top = box.top + look.INTEL_PADDING_Y,
                .right = right,
                .line_gap = look.TITLE_LINE_GAP,
                .shows_timestamp = intel_settings.show_timestamp,
                .shows_leads = intel_settings.color_system_names,
            }, now);
        }
    }

    /// The system in its security colour, or lit while selected.
    fn drawPlaceRow(self: *const Cards, writer: *Writer, left: i32, right: i32, top: i32, row: PlaceRow) void {
        const detail_width = if (row.detail.len > 0) writer.width(row.detail) else 0;
        if (row.detail.len > 0) writer.draw(row.detail, right - detail_width, top, row.detail_color orelse writer.theme.colors.muted);
        const system_name = universe.systemName(row.system);
        const is_lit = self.state.focus_system == row.system;
        writer.draw(system_name, left, top, if (is_lit) writer.theme.colors.text else security.securityTextColor(&self.config.map_panel.colors, universe.systemInfo(row.system).security_tenths));
        const place_left = left + writer.width(system_name) + look.LABEL_SUFFIX_GAP * 2;
        _ = writer.drawFitted(row.place, place_left, top, writer.theme.colors.muted, right - detail_width - look.LEGEND_VALUE_GAP - place_left);
    }

    /// Two lines per kill: its ship and value, then its system, victim and age; `writer` draws on the card's listCanvas.
    fn drawKillRows(self: *const Cards, writer: *Writer, card: *const look.IntelCard, scene: Scene) void {
        const left = card.box.left + look.INTEL_PADDING_X;
        const right = card.box.right - look.INTEL_PADDING_X;
        for (self.state.kill_rows[0..card.placement.row_count], 0..) |*kill, row_index| {
            const box = card.rowInList(row_index) orelse continue;
            const top = box.top + look.INTEL_PADDING_Y;
            const second_top = top + self.chrome.name_height + look.TITLE_LINE_GAP;
            const value = zkill.valueText(kill.value_isk);
            const value_width = writer.width(value.slice());
            writer.draw(value.slice(), right - value_width, top, writer.theme.colors.muted);
            _ = writer.drawFitted(text_mod.killShipName(scene.kill_names, kill), left, top, writer.theme.colors.text, right - value_width - look.LEGEND_VALUE_GAP - left);

            var age_buffer: [panel_look.TIME_TEXT_MAX]u8 = undefined;
            const age = text_mod.killAge(&age_buffer, kill, scene.now_seconds);
            const age_width = writer.width(age);
            writer.draw(age, right - age_width, second_top, writer.theme.colors.muted);
            const system_name = universe.systemName(kill.system);
            writer.draw(system_name, left, second_top, security.securityTextColor(&self.config.map_panel.colors, universe.systemInfo(kill.system).security_tenths));
            const victim_left = left + writer.width(system_name) + look.LABEL_SUFFIX_GAP * 2;
            _ = writer.drawFitted(text_mod.killVictimName(scene.kill_names, kill), victim_left, second_top, writer.theme.colors.muted, right - age_width - look.LEGEND_VALUE_GAP - victim_left);
        }
    }
};
