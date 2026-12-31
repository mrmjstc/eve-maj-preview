//! The History Panel: a draggable list of recent notifications, with category filter chips.
const std = @import("std");
const clock = @import("../platform/clock.zig");
const config_mod = @import("../config.zig");
const notification = @import("../notifications/notification.zig");
const history = @import("../notifications/history.zig");
const history_look = @import("history_look.zig");
const history_rows = @import("history_rows.zig");
const history_window = @import("history_window.zig");
const panel_chrome = @import("panel_chrome.zig");
const panel_header = @import("panel_header.zig");
const panel_look = @import("panel_look.zig");
const panel_host = @import("panel_host.zig");
const panel_lifecycle = @import("panel_lifecycle.zig");
const pixel_buffer = @import("../util/pixel_buffer.zig");
const log = @import("../log.zig");

const Writer = panel_chrome.Writer;
const slog = log.Scoped("history_panel");

pub const Window = history_window.HistoryWindow(Content);
pub const Links = Window.Links;

/// Owns the History Panel window and when it shows: history_panel.show and hidden, its auto-hide settings and the tray toggle.
pub const HistoryPanel = struct {
    pub const section = Content.section;

    window: ?Window = null,
    visibility: panel_look.Visibility = .{},
    /// Null until start.
    links: ?Links = null,
    /// What Panels last asked of the window, kept for the next one made.
    is_click_through: bool = false,

    /// Creates the window if the context's profile shows it; in place, as the window is linked to where it's stored.
    pub fn start(self: *HistoryPanel, context: panel_host.Context, links: Links) void {
        self.links = links;
        panel_lifecycle.sync(self, context);
    }

    pub fn deinit(self: *HistoryPanel) void {
        self.destroyWindow();
    }

    /// Accounts for history_panel.hidden, the panel's auto-hide settings and the tray-toggle override.
    pub fn isVisible(self: *const HistoryPanel, config: *const config_mod.Config, any_character_logged_in: bool) bool {
        return self.window != null and self.visibility.allowsFor(&config.history_panel, any_character_logged_in, clock.Ticks.now().ms);
    }

    /// Keyed on isVisible(), not the window: a visible panel hides, and any other is turned on and shown even with no character logged in.
    pub fn toggle(self: *HistoryPanel, context: panel_host.Context, any_character_logged_in: bool) void {
        panel_lifecycle.toggle(self, context, self.isVisible(&context.store.live, any_character_logged_in));
    }

    /// Unlike toggle, never hides it.
    pub fn open(self: *HistoryPanel, context: panel_host.Context, any_character_logged_in: bool) void {
        panel_lifecycle.open(self, context, self.isVisible(&context.store.live, any_character_logged_in));
    }

    /// Matches the window to history_panel.show and hidden, and its configured position, for a change made in the config dialog or by a new profile.
    pub fn sync(self: *HistoryPanel, context: panel_host.Context) void {
        panel_lifecycle.sync(self, context);
        const history_settings = &context.store.live.history_panel;
        if (self.window) |*window| window.panel.followPosition(history_settings.x, history_settings.y);
    }

    /// For panel_lifecycle.
    pub fn wantsWindow(_: *const HistoryPanel, config: *const config_mod.Config) bool {
        return config.allowsPanels() and panel_look.isWanted(&config.history_panel);
    }

    /// Per-tick: renders the panel from its history, or hides it.
    pub fn update(self: *HistoryPanel, config: *const config_mod.Config, presence: panel_look.Presence) void {
        self.visibility.note(presence, clock.Ticks.now().ms);

        const window = if (self.window) |*w| w else return;
        if (self.isVisible(config, presence.any_character_logged_in)) {
            window.render() catch |err| {
                slog.err("Failed to render History Panel window: {}", .{err});
            };
        } else {
            window.hide();
        }
    }

    pub fn followClickThrough(self: *HistoryPanel, is_click_through: bool) void {
        if (self.is_click_through == is_click_through) return;
        self.is_click_through = is_click_through;
        if (self.window) |*window| window.setClickThrough(is_click_through);
    }

    /// For panel_lifecycle.
    pub fn createWindow(self: *HistoryPanel, context: panel_host.Context) void {
        Window.create(&self.window, context, self.links);
        if (self.window) |*window| window.setClickThrough(self.is_click_through);
    }

    /// For panel_lifecycle.
    pub fn destroyWindow(self: *HistoryPanel) void {
        Window.destroy(&self.window);
    }

    /// For panel_lifecycle.
    pub fn hideWindow(self: *HistoryPanel) void {
        if (self.window) |*window| window.hide();
    }
};

/// The History Panel's part of its window: the chips, which rows are new, and the expanded merged row.
const Content = struct {
    pub const section = "history_panel";
    pub const name = "History Panel";
    pub const class_name = "EVE_HISTORY_PANEL_CLASS";
    pub const window_title = "EVE Alert History";
    pub const header_text = history_look.HEADER_TEXT;
    pub const header_actions = [_]panel_header.Action{ .clear, .pin, .menu };
    pub const settings_label = "Alert History Settings\u{2026}";
    pub const History = *history.History;
    pub const Links = struct {};

    /// Each row's oldest entry's timestamp in ms, which newer repeats joining the row don't change.
    row_keys: [history.MIN_KEPT]u64 = undefined,
    /// Each drawn row's top and bottom from the last render, for clicks.
    row_spans: [history.MIN_KEPT][2]i32 = undefined,
    /// How many rows fitted at the last render.
    drawn_count: usize = 0,
    /// From the last render, for clicks; null while the chips aren't drawn.
    chip_layout: ?history_look.ChipLayout = null,
    /// Entries pushed after this, in ms since boot, are new; it moves on when the cursor leaves the panel.
    seen_ms: u64,
    /// The expanded merged row's key from row_keys.
    expanded_key: ?u64 = null,

    pub fn init(_: Content.Links) Content {
        return .{ .seen_ms = clock.Ticks.now().ms };
    }

    pub fn filter(window: *const Window) history_look.Filter {
        return .{ .categories = window.section() };
    }

    pub fn buildRows(window: *Window, entries: []const history.Entry) !void {
        const history_settings = window.section();
        var options = history_look.buildOptions(history_settings.merge_enabled, history_settings.merge_window_sec, filter(window));
        options.max_rows = @intCast(@max(1, history_settings.max_rows));
        try history_look.build(window.panel.panelAllocator(), &window.rows, entries, options);
        const rows = window.rows.items;
        for (rows, window.content.row_keys[0..rows.len]) |row, *key| key.* = entries[row.last_index].timestamp.ms;
    }

    pub fn hash(window: *const Window, hasher: *std.hash.Wyhash) void {
        hasher.update(std.mem.asBytes(&window.content.seen_ms));
        const expanded_key = window.content.expanded_key orelse 0;
        hasher.update(std.mem.asBytes(&expanded_key));
    }

    pub fn clear(window: *Window) void {
        window.history.clear();
        markSeen(window);
    }

    /// A chip filters its category; a merged row expands or folds, and any other row goes to its client.
    pub fn onLeftClick(window: *Window, x: i32, y: i32) void {
        if (window.content.chip_layout) |layout| {
            if (layout.categoryAt(x, y)) |category| {
                setCategoryEnabled(window.store, category, !history_look.isCategoryEnabled(window.section(), category));
                return;
            }
        }
        const row_index = rowAt(window, y) orelse return;
        const history_row = window.rows.items[row_index];
        if (history_row.count == 1) {
            window.host.run(.{ .activate = history_row.window });
            return;
        }
        const key = window.content.row_keys[row_index];
        window.content.expanded_key = if (window.content.expanded_key == key) null else key;
        window.redraw();
    }

    pub fn onMouseMove(window: *Window, _: i32, y: i32) void {
        const row_index = rowAt(window, y);
        if (row_index == window.hovered_row) return;
        window.hovered_row = row_index;
        window.redraw();
    }

    pub fn onMouseLeave(window: *Window) void {
        window.hovered_row = null;
        markSeen(window);
        window.redraw();
    }

    /// From the last render.
    fn rowAt(window: *const Window, y: i32) ?usize {
        const content = &window.content;
        for (content.row_spans[0..content.drawn_count], 0..) |span, index| {
            if (y >= span[0] and y < span[1]) return index;
        }
        return null;
    }

    /// Every row so far stops being new.
    fn markSeen(window: *Window) void {
        window.content.seen_ms = clock.Ticks.now().ms;
    }

    fn isNew(window: *const Window, entries: []const history.Entry, row: history_look.Row) bool {
        return entries[row.first_index].timestamp.ms > window.content.seen_ms;
    }

    pub fn draw(window: *Window, frame: *panel_chrome.Frame, scene: history_window.Scene) void {
        window.content.chip_layout = null;
        window.content.drawn_count = 0;
        if (window.section().collapsed) return drawSummary(window, frame.canvas, &frame.writer, scene.entries, frame.summary_left, scene.summary_right);
        var rows_top = frame.writer.theme.header.height;
        if (window.section().show_category_filters) {
            window.content.chip_layout = drawChips(window, frame.canvas, &frame.writer, scene.entries, scene.width);
            if (window.content.chip_layout) |layout| rows_top = layout.bottom;
        }
        drawRows(window, frame.canvas, &frame.writer, scene.entries, rows_top, scene.width, scene.height);
    }

    /// The newest row, after the title of a collapsed panel.
    fn drawSummary(window: *const Window, canvas: pixel_buffer.Canvas, writer: *Writer, entries: []const history.Entry, left: i32, right: i32) void {
        if (window.rows.items.len == 0) return;
        const row = window.rows.items[0];
        const entry = &entries[row.first_index];
        const colors = &writer.theme.colors;
        var count_buffer: [history_look.COUNT_TEXT_MAX]u8 = undefined;
        var time_buffer: [panel_look.TIME_TEXT_MAX]u8 = undefined;
        const runs = [_]panel_chrome.Run{
            .{ .text = if (row.count > 1) history_look.mergedText(&count_buffer, row.count) else entry.characterName(), .color = colors.secondary },
            .{ .text = entry.text(), .color = colors.secondary },
            .{ .text = panel_look.relativeTime(&time_buffer, clock.Ticks.now().elapsedSince(entry.timestamp)), .color = colors.muted },
        };
        panel_chrome.drawSummary(canvas, writer, &window.header_fonts, left, right, &runs);
    }

    /// The category chips under the header, each counting its entries; returns where they sit, or null without the header's font.
    fn drawChips(window: *const Window, canvas: pixel_buffer.Canvas, writer: *Writer, entries: []const history.Entry, panel_width: i32) ?history_look.ChipLayout {
        const font = window.header_fonts.small.font() orelse return null;
        writer.select(font);
        const text_height = writer.lineHeight();
        var counts: [history_look.CATEGORY_COUNT]usize = @splat(0);
        for (entries) |*entry| {
            const index = std.mem.findScalar(notification.Category, &history_look.CATEGORY_ORDER, notification.categoryOf(entry.notification_type)) orelse continue;
            counts[index] += 1;
        }
        var count_buffers: [history_look.CATEGORY_COUNT][history_look.COUNT_TEXT_MAX]u8 = undefined;
        var count_texts: [history_look.CATEGORY_COUNT][]const u8 = undefined;
        var widths: [history_look.CATEGORY_COUNT]i32 = undefined;
        for (history_look.CATEGORY_ORDER, counts, &count_buffers, &count_texts, &widths) |category, count, *count_buffer, *count_text, *width| {
            count_text.* = std.mem.print(count_buffer, "{d}", .{count}) catch unreachable;
            width.* = history_look.chipWidth(writer.width(history_look.categoryLabel(category)), writer.width(count_text.*));
        }

        const theme = writer.theme;
        const chips = &theme.chips;
        const layout = history_look.layOutChips(widths, panel_width, theme.header.height);
        for (history_look.CATEGORY_ORDER, layout.boxes, count_texts) |category, chip, count_text| {
            const is_on = history_look.isCategoryEnabled(window.section(), category);
            const fill = if (is_on) chips.fill else theme.colors.background;
            const label_color = if (is_on) theme.colors.text else theme.colors.muted;
            pixel_buffer.fillRoundedBox(canvas, chip, chips.radius, if (is_on) chips.border else chips.off_border);
            pixel_buffer.fillRoundedBox(canvas, chip.inset(1), chips.radius -| 1, fill);
            const dot_x = chip.left + history_look.CHIP_PADDING_X + history_look.CHIP_DOT_RADIUS;
            pixel_buffer.fillCircle(canvas, dot_x, chip.top + @divTrunc(history_look.CHIP_HEIGHT, 2), @floatFromInt(history_look.CHIP_DOT_RADIUS), if (is_on) history_look.categoryColor(theme, category) else chips.border);
            const text_y = chip.top + @divTrunc(history_look.CHIP_HEIGHT - text_height, 2);
            const label_x = dot_x + history_look.CHIP_DOT_RADIUS + history_look.CHIP_TEXT_GAP;
            const label = history_look.categoryLabel(category);
            writer.draw(label, label_x, text_y, label_color);
            writer.draw(count_text, label_x + writer.width(label) + history_look.CHIP_TEXT_GAP, text_y, history_look.chipCountColor(label_color, fill));
        }
        pixel_buffer.fillBox(canvas, .{ .left = 0, .top = layout.bottom - 1, .right = panel_width, .bottom = layout.bottom }, theme.colors.divider);
        return layout;
    }

    /// From `top` down, as many as fit, with "Earlier" between the new rows and the rest; records where each landed.
    fn drawRows(window: *Window, canvas: pixel_buffer.Canvas, writer: *Writer, entries: []const history.Entry, top: i32, panel_width: i32, panel_height: i32) void {
        const history_settings = window.section();
        const theme = writer.theme;
        const text = historyText(window, writer) orelse return;
        const line_height = history_look.rowHeight(theme, history_settings);
        const bottom = panel_height - theme.rows.bottom_gap;
        var y = top + theme.rows.filter_gap;
        if (window.rows.items.len == 0) {
            writer.select(text.message_font);
            writer.draw(if (entries.len == 0) "No alerts yet" else "All alerts filtered", theme.padding_x, y + @divTrunc(line_height - text.name_height, 2), theme.colors.muted);
            return;
        }

        const now: clock.Ticks = .now();
        const names_width = panel_width - 2 * theme.padding_x - theme.rows.tile_size - theme.rows.tile_gap;
        var follows_new = false;
        const rows = window.rows.items;
        for (rows, window.content.row_keys[0..rows.len], 0..) |row, key, index| {
            const is_new = isNew(window, entries, row);
            if (follows_new and !is_new) {
                if (y + history_look.EARLIER_HEIGHT > bottom) return;
                if (window.header_fonts.small.font()) |font| history_rows.drawEarlier(canvas, writer, font, y, panel_width);
                y += history_look.EARLIER_HEIGHT;
            }
            follows_new = is_new;

            var names: history_look.Names = undefined;
            var place: history_rows.HistoryPlace = .{
                .box = undefined,
                .line_height = line_height,
                .is_new = is_new,
                .is_hovered = window.hovered_row == index,
                .shows_timestamp = history_settings.show_timestamp,
            };
            if (row.count > 1) {
                names = history_look.mergedNames(entries, row);
                place.names = &names;
                if (window.content.expanded_key == key) {
                    writer.select(text.small_font);
                    place.name_lines = history_rows.wrapNames(writer, names.text(), names_width);
                }
            }
            const name_line_count = if (place.name_lines) |name_lines| name_lines.count else 0;
            const height = history_rows.historyRowHeight(line_height, text.small_height, name_line_count);
            if (y + height > bottom) return;
            place.box = .{ .left = 0, .top = y, .right = panel_width, .bottom = y + height };
            history_rows.drawHistoryRow(canvas, writer, text, entries, row, &window.config.notifications, place, now);
            window.content.row_spans[index] = .{ y, y + height };
            window.content.drawn_count = index + 1;
            y += height;
        }
    }

    /// Null if a font couldn't be created; a missing bold font falls back to the regular one.
    fn historyText(window: *const Window, writer: *Writer) ?history_rows.HistoryText {
        const message_font = window.panel.font().font() orelse return null;
        const small_font = window.panel.smallFont().font() orelse return null;
        const name_font = window.name_font.font() orelse message_font;
        writer.select(small_font);
        const small_height = writer.lineHeight();
        writer.select(name_font);
        return .{
            .name_font = name_font,
            .message_font = message_font,
            .small_font = small_font,
            .name_height = writer.lineHeight(),
            .small_height = small_height,
        };
    }
};

fn setCategoryEnabled(store: *config_mod.ProfileStore, category: notification.Category, is_enabled: bool) void {
    switch (category) {
        .fleet => store.update(.{ .history_panel = .{ .show_fleet = is_enabled } }),
        .mining => store.update(.{ .history_panel = .{ .show_mining = is_enabled } }),
        .combat => store.update(.{ .history_panel = .{ .show_combat = is_enabled } }),
        .navigation => store.update(.{ .history_panel = .{ .show_navigation = is_enabled } }),
        .chat => store.update(.{ .history_panel = .{ .show_chat = is_enabled } }),
        .general => store.update(.{ .history_panel = .{ .show_general = is_enabled } }),
    }
}
