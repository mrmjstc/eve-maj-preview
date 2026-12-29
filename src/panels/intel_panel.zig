//! The Intel Panel's own window, for when it's detached from the Map Panel, which otherwise draws the same reports in a card.
const std = @import("std");
const clock = @import("../platform/clock.zig");
const input_state = @import("../platform/input_state.zig");
const text_mod = @import("../platform/text.zig");
const overlay_bitmap = @import("../platform/overlay_bitmap.zig");
const geometry = @import("../util/geometry.zig");
const config_mod = @import("../config.zig");
const types = @import("../config/types.zig");
const history = @import("../notifications/history.zig");
const evestars = @import("../map/evestars.zig");
const linked_names = @import("../map/linked_names.zig");
const pilots_feed = @import("../map/pilots_feed.zig");
const universe = @import("../map/universe.zig");
const destinations_mod = @import("destinations.zig");
const history_look = @import("history_look.zig");
const history_rows = @import("history_rows.zig");
const history_window = @import("history_window.zig");
const intel_look = @import("intel_look.zig");
const list_look = @import("list_look.zig");
const panel_chrome = @import("panel_chrome.zig");
const panel_header = @import("panel_header.zig");
const panel_look = @import("panel_look.zig");
const panel_host = @import("panel_host.zig");
const panel_lifecycle = @import("panel_lifecycle.zig");
const peek_wait_mod = @import("peek_wait.zig");
const popup_look = @import("popup_look.zig");
const segmented = @import("segmented.zig");
const system_menu = @import("system_menu.zig");
const system_menu_actions = @import("system_menu_actions.zig");
const system_menu_window = @import("system_menu_window.zig");
const theme_mod = @import("theme.zig");
const fixed_text = @import("../util/fixed_text.zig");
const pixel_buffer = @import("../util/pixel_buffer.zig");
const utf8 = @import("../util/utf8.zig");
const log = @import("../log.zig");

const Destinations = destinations_mod.Destinations;
const Rect = geometry.Rect;
const OverlayBitmap = overlay_bitmap.OverlayBitmap;
const Font = text_mod.Font;
const LinkedNames = linked_names.LinkedNames;
const PeekWait = peek_wait_mod.PeekWait;
const PilotsFeed = pilots_feed.PilotsFeed;
const SystemIndex = universe.SystemIndex;
const Writer = panel_chrome.Writer;
const slog = log.Scoped("intel_panel");

pub const Window = history_window.HistoryWindow(Content);
pub const Links = Window.Links;

/// Fires once the pointer has rested on a row.
const PEEK_TIMER_ID: usize = 1;

/// Owns whether the Intel Panel shows: inside the map it shows with the map, and alone it has this window and its own settings.
pub const IntelPanel = struct {
    pub const section = Content.section;

    window: ?Window = null,
    visibility: panel_look.Visibility = .{},
    /// Last sync's intel_panel.attached, to catch the panel leaving the map.
    was_attached: bool = false,
    /// Null until start.
    links: ?Links = null,
    /// What Panels last asked of the window, kept for the next one made.
    is_click_through: bool = false,

    /// Creates the window if the context's profile shows it alone; call it where the panel will stay, as the window links back to it.
    pub fn start(self: *IntelPanel, context: panel_host.Context, links: Links) void {
        self.links = links;
        self.was_attached = context.store.live.intel_panel.attached;
        panel_lifecycle.sync(self, context);
    }

    pub fn deinit(self: *IntelPanel) void {
        self.destroyWindow();
    }

    /// `is_map_shown` decides it while the panel is inside the map.
    pub fn isVisible(self: *const IntelPanel, config: *const config_mod.Config, presence: panel_look.Presence, is_map_shown: bool) bool {
        const intel_settings = &config.intel_panel;
        if (!panel_look.isWanted(intel_settings)) return false;
        if (intel_settings.attached) return is_map_shown;
        return self.window != null and self.visibility.allowsFor(intel_settings, presence.any_character_logged_in, clock.Ticks.now().ms);
    }

    /// Keyed on isVisible(), not the window: a visible panel hides, and any other is turned on and shown.
    pub fn toggle(self: *IntelPanel, context: panel_host.Context, presence: panel_look.Presence, is_map_shown: bool) void {
        panel_lifecycle.toggle(self, context, self.isVisible(&context.store.live, presence, is_map_shown));
    }

    /// Unlike toggle, never hides it.
    pub fn open(self: *IntelPanel, context: panel_host.Context, presence: panel_look.Presence, is_map_shown: bool) void {
        panel_lifecycle.open(self, context, self.isVisible(&context.store.live, presence, is_map_shown));
    }

    /// Matches the window to the settings, for a change made in the config dialog or by a new profile.
    pub fn sync(self: *IntelPanel, context: panel_host.Context) void {
        const intel_settings = &context.store.live.intel_panel;
        const has_left_map = self.was_attached and !intel_settings.attached;
        self.was_attached = intel_settings.attached;
        panel_lifecycle.sync(self, context);
        // Detaching with no character logged in mustn't make it vanish; focus needs no override, as the dialog counts as EVE.
        if (has_left_map and self.window != null) self.visibility.is_forced_visible = true;
        if (self.window) |*window| window.panel.followPosition(intel_settings.x, intel_settings.y);
    }

    /// Per tick: renders the window from its history, or hides it.
    pub fn update(self: *IntelPanel, config: *const config_mod.Config, presence: panel_look.Presence) void {
        self.visibility.note(presence, clock.Ticks.now().ms);
        const window = if (self.window) |*w| w else return;
        if (!self.isVisible(config, presence, false)) {
            window.hide();
            return;
        }
        window.render() catch |err| {
            slog.err("Failed to render Intel Panel window: {}", .{err});
        };
    }

    /// For panel_lifecycle: only while it's out of the map.
    pub fn wantsWindow(_: *const IntelPanel, config: *const config_mod.Config) bool {
        return config.allowsPanels() and panel_look.isWanted(&config.intel_panel) and !config.intel_panel.attached;
    }

    pub fn followClickThrough(self: *IntelPanel, is_click_through: bool) void {
        if (self.is_click_through == is_click_through) return;
        self.is_click_through = is_click_through;
        if (self.window) |*window| window.setClickThrough(is_click_through);
    }

    /// For panel_lifecycle.
    pub fn createWindow(self: *IntelPanel, context: panel_host.Context) void {
        Window.create(&self.window, context, self.links);
        if (self.window) |*window| window.setClickThrough(self.is_click_through);
    }

    /// For panel_lifecycle.
    pub fn destroyWindow(self: *IntelPanel) void {
        Window.destroy(&self.window);
    }

    /// For panel_lifecycle.
    pub fn hideWindow(self: *IntelPanel) void {
        if (self.window) |*window| window.hide();
    }
};

/// The Intel Panel's part of its window: the range bar, a row's menu and how its last pick turned out.
const Content = struct {
    pub const section = "intel_panel";
    pub const name = "Intel Panel";
    pub const class_name = "EVE_INTEL_PANEL_CLASS";
    pub const window_title = "EVE Intel";
    pub const header_text = intel_look.HEADER_TEXT;
    pub const header_actions = [_]panel_header.Action{ .mute, .pin, .menu };
    pub const settings_label = "Intel Panel Settings\u{2026}";
    pub const History = *const history.History;
    pub const Links = struct {
        /// Holds the Eve Stars token; borrowed, outlives the panel.
        global: *const config_mod.Global,
        /// Shared with the other panels; borrowed, outlives the panel.
        destinations: *Destinations,
        /// Shared with the map; borrowed, outlives the panel.
        pilots: *PilotsFeed,
    };

    links: Content.Links,
    /// Each row's system, for clicks after the history has moved on.
    row_systems: [history.CAPACITY]?SystemIndex = undefined,
    /// Each row's names that may be pilots', for its menu.
    row_names: [history.CAPACITY]LinkedNames = undefined,
    /// From the last render, for clicks; null while the bar isn't drawn.
    range_layout: ?intel_look.RangeLayout = null,
    hovered_range: ?types.IntelRange = null,
    peek_wait: PeekWait = .{},
    /// A row's right-click menu.
    menu: system_menu_window.SystemMenuWindow = .{},
    /// The notice up now came from this panel's menu rather than the map; cleared once it goes.
    follows_notice: bool = false,

    pub fn init(links: Content.Links) Content {
        return .{ .links = links };
    }

    pub fn deinit(window: *Window) void {
        followPeek(window, null);
        window.content.menu.deinit(window.panel.panelAllocator());
    }

    /// Ends a peek too, as a panel that's hidden may not be told the pointer left it.
    pub fn closeMenu(window: *Window) void {
        followPeek(window, null);
        window.content.menu.close();
    }

    /// Within the picked range.
    pub fn isListed(window: *const Window, entry: *const history.Entry) bool {
        const jumps = if (entry.intel) |facts| facts.jumps else null;
        return intel_look.isWithin(window.section().range, jumps);
    }

    /// Keeps the listed reports in `buffer`.
    pub fn buildRows(window: *Window, all_entries: []const history.Entry, buffer: *[history.CAPACITY]history.Entry) []const history.Entry {
        const intel_settings = window.section();
        var shown_count: usize = 0;
        for (all_entries) |*entry| {
            if (!isListed(window, entry)) continue;
            buffer[shown_count] = entry.*;
            shown_count += 1;
        }
        const entries = buffer[0..shown_count];
        window.row_count = history_look.build(&window.rows, entries, history.CAPACITY, history_look.buildOptions(intel_settings.merge_enabled, intel_settings.merge_window_sec, null));
        const content = &window.content;
        for (window.rows[0..window.row_count], content.row_systems[0..window.row_count], content.row_names[0..window.row_count]) |row, *system, *names| {
            const entry = &entries[row.first_index];
            system.* = entry.system;
            names.* = if (entry.intel) |facts| facts.linked_names else .{};
        }
        return entries;
    }

    pub fn hash(window: *const Window, hasher: *std.hash.Wyhash) void {
        const hovered_range: u8 = if (window.content.hovered_range) |range| @as(u8, @backingInt(range)) + 1 else 0;
        hasher.update(std.mem.asBytes(&hovered_range));
        const has_notice = shownNotice(window) != null;
        hasher.update(std.mem.asBytes(&has_notice));
        if (has_notice) hasher.update(std.mem.asBytes(&window.content.links.destinations.revision));
    }

    /// A range segment filters the rows, and a row shows its system on the map; with a row's menu open, a click only closes that.
    pub fn onLeftClick(window: *Window, x: i32, y: i32) void {
        if (window.content.menu.isOpen()) return window.content.menu.close();
        if (window.content.range_layout) |layout| {
            if (layout.rangeAt(x, y)) |range| {
                window.store.update(.{ .intel_panel = .{ .range = range } });
                window.redraw();
                return;
            }
        }
        const row_index = window.rowAt(y) orelse return;
        const system = window.content.row_systems[row_index] orelse return;
        // The click selects what the peek showed.
        window.panel.stopTimer(PEEK_TIMER_ID);
        window.content.peek_wait.settle();
        window.host.run(.{ .show_system = system });
    }

    /// Opens the menu of the row's system beside the cursor, in place of another row's; off the rows, it only closes one.
    pub fn onRightClick(window: *Window, _: i32, y: i32) void {
        const content = &window.content;
        closeMenu(window);
        const row_index = window.rowAt(y) orelse return;
        const system = content.row_systems[row_index] orelse return;
        const cursor = input_state.cursorPosition() orelse {
            slog.warn("Failed to read the cursor, so '{s}' gets no menu", .{universe.systemName(system)});
            return;
        };
        const links = &content.links;
        if (links.global.hasEveStars()) links.destinations.refreshTargets(window.panel.panelAllocator(), links.global.evestars_token, 0, clock.Ticks.now().ms);
        content.menu.open(window.panel.panelAllocator(), window.instance, menuOwner(window), .{
            .system = system,
            .anchor = cursor,
            .linked_names = system_menu_actions.menuNames(window.config, links.pilots, &content.row_names[row_index]),
        });
    }

    pub fn onMouseMove(window: *Window, x: i32, y: i32) void {
        const row_index = window.rowAt(y);
        followPeek(window, if (row_index) |index| window.content.row_systems[index] else null);
        const range = if (window.content.range_layout) |layout| layout.rangeAt(x, y) else null;
        if (row_index == window.hovered_row and range == window.content.hovered_range) return;
        window.hovered_row = row_index;
        window.content.hovered_range = range;
        window.redraw();
    }

    pub fn onMouseLeave(window: *Window) void {
        followPeek(window, null);
        window.hovered_row = null;
        window.content.hovered_range = null;
        window.redraw();
    }

    pub fn onTimer(window: *Window, id: usize) void {
        if (id != PEEK_TIMER_ID) return;
        window.panel.stopTimer(PEEK_TIMER_ID);
        const system = window.content.peek_wait.finish() orelse return;
        window.host.run(.{ .peek_at = system });
    }

    /// `system` is the one of the row under the pointer, or null off the rows.
    fn followPeek(window: *Window, system: ?SystemIndex) void {
        const can_peek = window.section().peek_on_hover and !window.content.menu.isOpen();
        switch (window.content.peek_wait.follow(if (can_peek) system else null)) {
            .none => {},
            .wait_ms => |delay_ms| window.panel.startTimer(PEEK_TIMER_ID, delay_ms) catch |err| slog.warn("Failed to start the timer for peeking at a row's system: {}", .{err}),
            .end => {
                window.panel.stopTimer(PEEK_TIMER_ID);
                window.host.run(.{ .peek_at = null });
            },
        }
    }

    /// The newest notice, if it's about this panel's menu: a pick from it, or what it waits on while it's open.
    fn shownNotice(window: *const Window) ?*const evestars.Notice {
        if (!window.content.follows_notice and !window.content.menu.isOpen()) return null;
        return if (window.content.links.destinations.notice) |*notice| notice else null;
    }

    pub fn draw(window: *Window, frame: *panel_chrome.Frame, scene: history_window.Scene) void {
        window.content.range_layout = null;
        if (window.content.links.destinations.notice == null) window.content.follows_notice = false;
        if (window.section().collapsed) return drawSummary(window, frame.canvas, &frame.writer, scene.entries, frame.summary_left, scene.summary_right);
        window.content.range_layout = drawRangeBar(window, frame.canvas, &frame.writer, scene.width, scene.entries.len, scene.total_count);
        const rows_top = if (window.content.range_layout) |layout| layout.bottom else frame.writer.theme.header.height;
        drawRows(window, frame.bitmap, &frame.writer, scene.entries, scene.total_count, rows_top, scene.width, scene.height);
        drawNotice(window, frame, .{ .width = scene.width, .height = scene.height });
    }

    /// The newest report in range, after the title of a collapsed panel: its distance, its system in its colour, then the rest.
    fn drawSummary(window: *const Window, canvas: pixel_buffer.Canvas, writer: *Writer, entries: []const history.Entry, left: i32, right: i32) void {
        if (window.row_count == 0) return;
        const entry = &entries[window.rows[0].first_index];
        const parts = partsOf(window, entry);
        const jumps = if (entry.intel) |facts| facts.jumps else null;
        const theme = writer.theme;
        const swatch = intel_look.pillSwatch(theme, jumps);
        var pill_buffer: [intel_look.TEXT_MAX]u8 = undefined;
        var time_buffer: [panel_look.TIME_TEXT_MAX]u8 = undefined;
        const runs = [_]panel_chrome.Run{
            .{ .text = intel_look.pillText(&pill_buffer, jumps), .color = swatch.text, .fill = swatch.fill },
            .{ .text = parts.system, .color = parts.system_color },
            .{ .text = if (parts.is_clear) intel_look.CLEAR_TEXT else parts.message, .color = theme.colors.secondary },
            .{ .text = panel_look.relativeTime(&time_buffer, clock.Ticks.now().elapsedSince(entry.timestamp)), .color = theme.colors.muted },
        };
        panel_chrome.drawSummary(canvas, writer, &window.header_fonts, left, right, &runs);
    }

    /// "Within", the range as the panels' segmented control, and how many reports it leaves; returns where they sit, or null without the fonts.
    fn drawRangeBar(window: *const Window, canvas: pixel_buffer.Canvas, writer: *Writer, panel_width: i32, shown_count: usize, total_count: usize) ?intel_look.RangeLayout {
        const small_font = window.header_fonts.small.font() orelse return null;
        const label_font = window.panel.font().font() orelse return null;
        // The header's title font is a picked button's too.
        const picked_font = window.header_fonts.title.font() orelse label_font;
        const picked = window.section().range;
        const theme = writer.theme;

        writer.select(small_font);
        const small_height = writer.lineHeight();
        const label_width = writer.width(intel_look.RANGE_LABEL);
        var count_buffer: [intel_look.TEXT_MAX]u8 = undefined;
        const count_text = intel_look.filterText(&count_buffer, shown_count, total_count);
        const count_width = writer.width(count_text);
        // Sized for the picked label, so the segments don't move as the pick does.
        writer.select(picked_font);
        var widths: [intel_look.RANGE_COUNT]i32 = undefined;
        for (intel_look.RANGE_ORDER, &widths) |range, *width| width.* = writer.width(intel_look.rangeLabel(range));
        const layout = intel_look.layOutRange(widths, theme.padding_x + label_width + intel_look.LABEL_GAP, theme.header.height);

        const bar = layout.bar;
        segmented.drawBar(canvas, theme, bar);
        const accent = window.config.accent_color;
        for (intel_look.RANGE_ORDER, layout.segments) |range, segment| {
            segmented.drawButton(canvas, theme, segment, rangeState(window, range), accent);
        }
        const small_y = bar.top + @divTrunc(bar.height() - small_height, 2);
        writer.select(small_font);
        writer.draw(intel_look.RANGE_LABEL, theme.padding_x, small_y, theme.colors.muted);
        const count_left = panel_width - theme.padding_x - count_width;
        if (count_left > bar.right + intel_look.LABEL_GAP) writer.draw(count_text, count_left, small_y, theme.colors.muted);
        for (intel_look.RANGE_ORDER, layout.segments) |range, segment| {
            const is_picked = range == picked;
            writer.select(if (is_picked) picked_font else label_font);
            const label = intel_look.rangeLabel(range);
            const label_x = segment.left + @divTrunc(segment.width() - writer.width(label), 2);
            writer.draw(label, label_x, segment.top + @divTrunc(segment.height() - writer.lineHeight(), 2), segmented.labelColor(theme, rangeState(window, range), accent));
        }
        pixel_buffer.fillBox(canvas, .{ .left = 0, .top = layout.bottom - 1, .right = panel_width, .bottom = layout.bottom }, theme.colors.divider);
        return layout;
    }

    fn rangeState(window: *const Window, range: types.IntelRange) segmented.State {
        if (range == window.section().range) return .picked;
        return if (window.content.hovered_range == range) .hovered else .idle;
    }

    /// From `top` down, as many as fit; records where each landed.
    fn drawRows(window: *Window, bitmap: *const OverlayBitmap, writer: *Writer, entries: []const history.Entry, total_count: usize, top: i32, panel_width: i32, panel_height: i32) void {
        const theme = writer.theme;
        const message_font = window.panel.font().font() orelse return;
        const small_font = window.panel.smallFont().font() orelse return;
        writer.select(message_font);
        const text: RowText = .{
            .system_font = window.name_font.font() orelse message_font,
            .message_font = message_font,
            .small_font = small_font,
            .name_height = writer.lineHeight(),
        };
        const row_height = intel_look.rowHeight(theme, window.section().font_size);
        const bottom = panel_height - theme.rows.bottom_gap;
        var y = top + theme.rows.filter_gap;
        if (window.row_count == 0) {
            var empty_buffer: [intel_look.TEXT_MAX]u8 = undefined;
            const empty = if (total_count == 0) history_rows.INTEL_EMPTY_TEXT else intel_look.emptyText(&empty_buffer, window.section().range);
            const empty_left = @max(theme.padding_x, @divTrunc(panel_width - writer.width(empty), 2));
            _ = writer.drawFitted(empty, empty_left, y + row_height, theme.colors.muted, panel_width - empty_left - theme.padding_x);
            return;
        }

        const now: clock.Ticks = .now();
        for (window.rows[0..window.row_count], 0..) |row, index| {
            if (y + row_height > bottom) return;
            drawRow(window, bitmap, writer, text, entries, row, index, .{ .left = 0, .top = y, .right = panel_width, .bottom = y + row_height }, now);
            window.row_spans[index] = .{ y, y + row_height };
            window.drawn_count = index + 1;
            y += row_height;
        }
    }

    /// Its distance pill, system, clear tag and message, any merged count, then its age.
    fn drawRow(window: *Window, bitmap: *const OverlayBitmap, writer: *Writer, text: RowText, entries: []const history.Entry, row: history_look.Row, index: usize, row_box: Rect, now: clock.Ticks) void {
        const theme = writer.theme;
        const canvas = bitmap.canvas();
        const entry = &entries[row.first_index];
        const is_hovered = window.hovered_row == index;
        if (is_hovered) pixel_buffer.fillBox(canvas, list_look.rowFill(theme, row_box), theme.colors.row_hover);
        const is_old = now.elapsedSince(entry.timestamp) > intel_look.OLD_AFTER_MS;
        const center_y = row_box.top + @divTrunc(row_box.height(), 2);

        writer.select(text.small_font);
        const small_height = writer.lineHeight();
        const small_y = center_y - @divTrunc(small_height, 2);
        const jumps = if (entry.intel) |facts| facts.jumps else null;
        var pill_buffer: [intel_look.TEXT_MAX]u8 = undefined;
        const pill_text = intel_look.pillText(&pill_buffer, jumps);
        const pill_text_width = writer.width(pill_text);
        const pill_width = @max(intel_look.PILL_MIN_WIDTH, pill_text_width + 2 * intel_look.PILL_PADDING_X);
        const pill_left = row_box.left + theme.rows.padding_x;
        const swatch = intel_look.pillSwatch(theme, jumps);
        const pill_height = theme.rows.pill_height;
        const pill_top = center_y - @divTrunc(pill_height, 2);
        pixel_buffer.fillRoundedBox(canvas, .fromSized(.{
            .left = pill_left,
            .top = pill_top,
            .width = pill_width,
            .height = pill_height,
        }), theme.radius, intel_look.faded(theme, swatch.fill, is_old));
        writer.draw(pill_text, pill_left + @divTrunc(pill_width - pill_text_width, 2), small_y, intel_look.faded(theme, swatch.text, is_old));

        var content_right = row_box.right - theme.rows.padding_x;
        if (window.section().show_timestamp) {
            var time_buffer: [panel_look.TIME_TEXT_MAX]u8 = undefined;
            const time_text = panel_look.relativeTime(&time_buffer, now.elapsedSince(entry.timestamp));
            content_right -= writer.width(time_text);
            writer.draw(time_text, content_right, small_y, intel_look.faded(theme, theme.colors.muted, is_old));
            content_right -= intel_look.ROW_GAP;
        }
        if (row.count > 1) {
            var merged_buffer: [history_look.COUNT_TEXT_MAX]u8 = undefined;
            const merged = history_look.mergedText(&merged_buffer, row.count);
            content_right -= writer.width(merged);
            writer.draw(merged, content_right, small_y, intel_look.faded(theme, theme.colors.muted, is_old));
            content_right -= history_look.TEXT_GAP;
        }

        const parts = partsOf(window, entry);
        const name_y = center_y - @divTrunc(text.name_height, 2);
        var x = pill_left + pill_width + intel_look.ROW_GAP;
        writer.select(text.system_font);
        x += writer.drawFitted(parts.system, x, name_y, intel_look.faded(theme, parts.system_color, is_old), content_right - x) + history_look.TEXT_GAP;
        if (parts.is_clear and x < content_right) {
            writer.select(text.small_font);
            const clear = intel_look.clearSwatch(theme);
            const tag_width = @min(writer.width(intel_look.CLEAR_TEXT) + 2 * intel_look.TAG_PADDING_X, content_right - x);
            pixel_buffer.fillRoundedBox(canvas, .fromSized(.{
                .left = x,
                .top = small_y - 1,
                .width = tag_width,
                .height = small_height + 2,
            }), theme.small_radius, intel_look.faded(theme, clear.fill, is_old));
            _ = writer.drawFitted(intel_look.CLEAR_TEXT, x + intel_look.TAG_PADDING_X, small_y, intel_look.faded(theme, clear.text, is_old), tag_width - 2 * intel_look.TAG_PADDING_X);
            x += tag_width + history_look.TEXT_GAP;
        }
        if (x >= content_right) return;
        writer.select(text.message_font);
        _ = writer.drawFitted(parts.message, x, name_y, intel_look.faded(theme, theme.colors.text, is_old), content_right - x);
    }

    /// Over the last rows, wrapped to the panel's width; hides the characters it names while names are hidden.
    fn drawNotice(window: *const Window, frame: *panel_chrome.Frame, size: geometry.Size) void {
        const notice = shownNotice(window) orelse return;
        const writer = &frame.writer;
        writer.select(window.header_fonts.small.font() orelse return);
        const text_width = intel_look.noticeTextWidth(size.width);
        var hidden_buffers: [evestars.NOTICE_MAX_LINES][fixed_text.MAX_LENGTH]u8 = undefined;
        var lines: [intel_look.NOTICE_MAX_LINES][]const u8 = undefined;
        var line_count: usize = 0;
        for (notice.lines[0..notice.line_count], hidden_buffers[0..notice.line_count]) |*line, *hidden_buffer| {
            var rest = window.config.withHiddenNames(line.slice(), hidden_buffer);
            while (rest.len > 0 and line_count < lines.len) {
                const length = utf8.lineLength(rest, writer, text_width);
                // Not even one character fits.
                if (length == 0) return;
                lines[line_count] = rest[0..length];
                line_count += 1;
                rest = std.mem.trimStart(u8, rest[length..], " ");
            }
        }
        const line_height = writer.lineHeight();
        const box = intel_look.noticeBox(size, @intCast(line_count), line_height);
        const theme = writer.theme;
        popup_look.drawPopupBox(frame.canvas, theme, box);
        var y = box.top + intel_look.NOTICE_PADDING;
        for (lines[0..line_count]) |line| {
            writer.draw(line, box.left + intel_look.NOTICE_PADDING, y, if (notice.is_failure) popup_look.NOTICE_FAILURE else theme.colors.text);
            y += line_height;
        }
    }

    /// The system, in its colour while the panel colours them, and the rest of the message after its distance.
    fn partsOf(window: *const Window, entry: *const history.Entry) RowParts {
        const plain_color = theme_mod.chosen(window.config.panel_theme).colors.text;
        const message = entry.text();
        const is_clear = if (entry.intel) |facts| facts.is_clear else false;
        if (entry.lead) |lead| {
            const system_color = if (window.section().color_system_names) lead.color else plain_color;
            return .{
                .system = message[0..lead.length],
                .system_color = system_color,
                .message = history_look.splitAfterSystem(message[lead.length..]).message,
                .is_clear = is_clear,
            };
        }
        const system = if (entry.system) |index| universe.systemName(index) else "";
        return .{ .system = system, .system_color = plain_color, .message = message, .is_clear = is_clear };
    }
};

/// A row's text split for drawing.
const RowParts = struct {
    /// Borrows from the entry's text, or is the map's own name for its system.
    system: []const u8,
    system_color: u32,
    /// Borrows from the entry's text.
    message: []const u8,
    is_clear: bool,
};

const RowText = struct {
    system_font: Font,
    message_font: Font,
    small_font: Font,
    /// The message font's height.
    name_height: i32,
};

/// `window`'s, for the menu on one of its rows.
fn menuOwner(window: *Window) system_menu_window.Owner {
    return .{
        .context = window,
        .poll = pollMenu,
        .contents = menuContents,
        .run = runMenuAction,
        .theme = theme_mod.chosen(window.config.panel_theme),
        .check_color = window.config.accent_color,
    };
}

/// menuOwner's `context`.
fn windowOf(context: *anyopaque) *Window {
    return @ptrCast(@alignCast(context));
}

fn pollMenu(context: *anyopaque) void {
    const window = windowOf(context);
    const links = &window.content.links;
    const allocator = window.panel.panelAllocator();
    const now_ms = clock.Ticks.now().ms;
    links.destinations.pump(allocator, links.global.evestars_token, now_ms);
    links.pilots.pump(allocator, now_ms);
    if (links.global.hasEveStars()) links.destinations.refreshTargets(allocator, links.global.evestars_token, destinations_mod.TARGETS_STALE_MS, now_ms);
}

fn menuContents(context: *anyopaque, menu: *const system_menu.Menu) system_menu.Context {
    const window = windowOf(context);
    const links = &window.content.links;
    var shown = system_menu_actions.menuContext(window.config, links.destinations, links.pilots, links.global.hasEveStars(), menu);
    shown.panel = .intel;
    shown.is_map_on = window.config.map_panel.show;
    return shown;
}

fn runMenuAction(context: *anyopaque, action: system_menu.Action, system: SystemIndex) void {
    const window = windowOf(context);
    const links = &window.content.links;
    const actions: system_menu_actions.Actions = .{
        .allocator = window.panel.panelAllocator(),
        .store = window.store,
        .token = links.global.evestars_token,
        .destinations = links.destinations,
        .now_ms = clock.Ticks.now().ms,
    };
    const panel_action = actions.run(action, system);
    window.content.follows_notice = links.destinations.notice != null;
    // The next tick, which would also show the notice, can be a second away.
    defer window.redraw();
    switch (panel_action orelse return) {
        .show_on_map => window.host.run(.{ .show_system = system }),
        // Only the map's menu has these.
        .show_route, .toggle_pin, .show_range, .open_range_view, .open_jump_tree => {},
    }
}
