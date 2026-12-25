//! The Intel Panel's own window, for when it's detached from the Map Panel, which otherwise draws the same reports in a card.
const std = @import("std");
const clipboard = @import("../platform/clipboard.zig");
const clock = @import("../platform/clock.zig");
const text_mod = @import("../platform/text.zig");
const overlay_bitmap = @import("../platform/overlay_bitmap.zig");
const geometry = @import("../util/geometry.zig");
const config_mod = @import("../config.zig");
const types = @import("../config/types.zig");
const history = @import("../notifications/history.zig");
const universe = @import("../map/universe.zig");
const glyphs = @import("glyphs.zig");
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
const palette = @import("../palette.zig");
const segmented = @import("segmented.zig");
const pixel_buffer = @import("../util/pixel_buffer.zig");
const log = @import("../log.zig");

const Rect = geometry.Rect;
const OverlayBitmap = overlay_bitmap.OverlayBitmap;
const Font = text_mod.Font;
const Writer = panel_chrome.Writer;
const slog = log.Scoped("intel_panel");

pub const Window = history_window.HistoryWindow(Content);
pub const Links = Window.Links;

const ROW_ACTIONS = [_]RowAction{ .show_on_map, .copy_name };

/// Owns whether the Intel Panel shows: inside the map it shows with the map, and alone it has this window and its own settings.
pub const IntelPanel = struct {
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
        if (!intel_settings.show) return false;
        if (intel_settings.attached) return is_map_shown;
        return self.window != null and self.visibility.allowsFor(intel_settings, presence.any_character_logged_in, clock.Ticks.now().ms);
    }

    /// Keyed on isVisible(), not the window: a visible panel turns off, and a hidden one is forced on.
    pub fn toggle(self: *IntelPanel, context: panel_host.Context, presence: panel_look.Presence, is_map_shown: bool) void {
        panel_lifecycle.toggle(self, context, self.isVisible(&context.store.live, presence, is_map_shown));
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
        return config.allowsPanels() and config.intel_panel.show and !config.intel_panel.attached;
    }

    /// For panel_lifecycle.
    pub fn setShown(_: *const IntelPanel, store: *config_mod.ProfileStore, is_shown: bool) void {
        store.update(.{ .intel_panel = .{ .show = is_shown } });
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

/// The Intel Panel's part of its window: the range bar and the hovered row's buttons.
const Content = struct {
    pub const SECTION = "intel_panel";
    pub const NAME = "Intel Panel";
    pub const CLASS_NAME = "EVE_INTEL_PANEL_CLASS";
    pub const WINDOW_TITLE = "EVE Intel";
    pub const HEADER_TEXT = intel_look.HEADER_TEXT;
    pub const HEADER_ACTIONS = [_]panel_header.Action{ .mute, .pin, .menu };
    pub const SETTINGS_LABEL = "Intel Panel Settings\u{2026}";
    pub const History = *const history.NotificationHistory;

    /// Each row's system, for clicks after the history has moved on.
    row_systems: [history.CAPACITY]?universe.SystemIndex = undefined,
    /// From the last render, for clicks; null while the bar isn't drawn.
    range_layout: ?intel_look.RangeLayout = null,
    hovered_action: ?RowAction = null,
    hovered_range: ?types.IntelRange = null,
    /// The row whose action buttons were drawn last render, and where they went.
    action_row: ?usize = null,
    action_boxes: [ROW_ACTIONS.len]Rect = undefined,

    pub fn init() Content {
        return .{};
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
        for (window.rows[0..window.row_count], window.content.row_systems[0..window.row_count]) |row, *system| system.* = entries[row.first_index].system;
        return entries;
    }

    pub fn hash(window: *const Window, hasher: *std.hash.Wyhash) void {
        const hovered_action: u8 = if (window.content.hovered_action) |action| @as(u8, @backingInt(action)) + 1 else 0;
        hasher.update(std.mem.asBytes(&hovered_action));
        const hovered_range: u8 = if (window.content.hovered_range) |range| @as(u8, @backingInt(range)) + 1 else 0;
        hasher.update(std.mem.asBytes(&hovered_range));
    }

    /// A range segment filters the rows; a hovered row's button runs its action, and the rest of a row shows its system on the map.
    pub fn onLeftClick(window: *Window, x: i32, y: i32) void {
        if (window.content.range_layout) |layout| {
            if (layout.rangeAt(x, y)) |range| {
                window.store.update(.{ .intel_panel = .{ .range = range } });
                window.redraw();
                return;
            }
        }
        const row_index = window.rowAt(y) orelse return;
        const system = window.content.row_systems[row_index] orelse return;
        const action = actionAt(window, row_index, x, y) orelse .show_on_map;
        switch (action) {
            .show_on_map => window.host.run(.{ .show_system = system }),
            .copy_name => {
                if (!clipboard.setText(universe.systemName(system))) slog.warn("Failed to copy '{s}' to the clipboard", .{universe.systemName(system)});
            },
        }
    }

    pub fn onMouseMove(window: *Window, x: i32, y: i32) void {
        const row_index = window.rowAt(y);
        const action = if (row_index) |index| actionAt(window, index, x, y) else null;
        const range = if (window.content.range_layout) |layout| layout.rangeAt(x, y) else null;
        if (row_index == window.hovered_row and action == window.content.hovered_action and range == window.content.hovered_range) return;
        window.hovered_row = row_index;
        window.content.hovered_action = action;
        window.content.hovered_range = range;
        window.redraw();
    }

    pub fn onMouseLeave(window: *Window) void {
        window.hovered_row = null;
        window.content.hovered_action = null;
        window.content.hovered_range = null;
        window.redraw();
    }

    /// Only the row whose buttons were drawn has any.
    fn actionAt(window: *const Window, row_index: usize, x: i32, y: i32) ?RowAction {
        if (window.content.action_row != row_index) return null;
        for (window.content.action_boxes, ROW_ACTIONS) |action_box, action| {
            if (action_box.containsPoint(.{ .x = x, .y = y })) return action;
        }
        return null;
    }

    pub fn draw(window: *Window, frame: *panel_chrome.Frame, scene: history_window.Scene) void {
        window.content.range_layout = null;
        window.content.action_row = null;
        if (window.section().collapsed) return drawSummary(window, frame.canvas, &frame.writer, scene.entries, frame.summary_left, scene.summary_right);
        window.content.range_layout = drawRangeBar(window, frame.canvas, &frame.writer, scene.width, scene.entries.len, scene.total_count);
        const rows_top = if (window.content.range_layout) |layout| layout.bottom else panel_header.HEIGHT;
        drawRows(window, frame.bitmap, &frame.writer, scene.entries, scene.total_count, rows_top, scene.width, scene.height);
    }

    /// The newest report in range, after the title of a collapsed panel: its distance, its system in its colour, then the rest.
    fn drawSummary(window: *const Window, canvas: pixel_buffer.Canvas, writer: *Writer, entries: []const history.Entry, left: i32, right: i32) void {
        if (window.row_count == 0) return;
        const entry = &entries[window.rows[0].first_index];
        const parts = partsOf(window, entry);
        const jumps = if (entry.intel) |facts| facts.jumps else null;
        const swatch = intel_look.pillSwatch(jumps);
        var pill_buffer: [intel_look.TEXT_MAX]u8 = undefined;
        var time_buffer: [panel_look.TIME_TEXT_MAX]u8 = undefined;
        const runs = [_]panel_chrome.Run{
            .{ .text = intel_look.pillText(&pill_buffer, jumps), .color = swatch.text, .fill = swatch.fill },
            .{ .text = parts.system, .color = parts.system_color },
            .{ .text = if (parts.is_clear) intel_look.CLEAR_TEXT else parts.message, .color = palette.TEXT_SECONDARY },
            .{ .text = panel_look.relativeTime(&time_buffer, clock.Ticks.now().elapsedSince(entry.timestamp)), .color = palette.MUTED },
        };
        panel_chrome.drawSummary(canvas, writer, &window.header_fonts, left, right, &runs);
    }

    /// "Within", the range as the panels' segmented control, and how many reports it leaves; returns where they sit, or null without the fonts.
    fn drawRangeBar(window: *const Window, canvas: pixel_buffer.Canvas, writer: *Writer, panel_width: i32, shown_count: usize, total_count: usize) ?intel_look.RangeLayout {
        const small_font = window.header_fonts.small.font() orelse return null;
        const label_font = window.panel.font().font() orelse return null;
        // The header's title font is segmented.PICKED_FACE at its size.
        const picked_font = window.header_fonts.title.font() orelse label_font;
        const picked = window.section().range;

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
        const layout = intel_look.layOutRange(widths, intel_look.PADDING_X + label_width + intel_look.LABEL_GAP, panel_header.HEIGHT);

        const bar = layout.bar;
        segmented.drawBar(canvas, bar);
        const accent = window.config.accent_color;
        for (intel_look.RANGE_ORDER, layout.segments) |range, segment| {
            if (segmented.buttonFill(rangeState(window, range), accent)) |fill| segmented.fillButton(canvas, segment, fill);
        }
        const small_y = bar.top + @divTrunc(bar.height() - small_height, 2);
        writer.select(small_font);
        writer.draw(intel_look.RANGE_LABEL, intel_look.PADDING_X, small_y, palette.MUTED);
        const count_left = panel_width - intel_look.PADDING_X - count_width;
        if (count_left > bar.right + intel_look.LABEL_GAP) writer.draw(count_text, count_left, small_y, palette.MUTED);
        for (intel_look.RANGE_ORDER, layout.segments) |range, segment| {
            const is_picked = range == picked;
            writer.select(if (is_picked) picked_font else label_font);
            const label = intel_look.rangeLabel(range);
            const label_x = segment.left + @divTrunc(segment.width() - writer.width(label), 2);
            writer.draw(label, label_x, segment.top + @divTrunc(segment.height() - writer.lineHeight(), 2), segmented.labelColor(rangeState(window, range), accent));
        }
        pixel_buffer.fillBox(canvas, .{ .left = 0, .top = layout.bottom - 1, .right = panel_width, .bottom = layout.bottom }, list_look.DIVIDER);
        return layout;
    }

    fn rangeState(window: *const Window, range: types.IntelRange) segmented.State {
        if (range == window.section().range) return .picked;
        return if (window.content.hovered_range == range) .hovered else .idle;
    }

    /// From `top` down, as many as fit; records where each landed.
    fn drawRows(window: *Window, bitmap: *const OverlayBitmap, writer: *Writer, entries: []const history.Entry, total_count: usize, top: i32, panel_width: i32, panel_height: i32) void {
        const message_font = window.panel.font().font() orelse return;
        const small_font = window.panel.smallFont().font() orelse return;
        writer.select(message_font);
        const text: RowText = .{
            .system_font = window.bold_font.font() orelse message_font,
            .message_font = message_font,
            .small_font = small_font,
            .name_height = writer.lineHeight(),
        };
        const row_height = intel_look.rowHeight(window.section().font_size);
        const bottom = panel_height - list_look.BOTTOM_PADDING;
        var y = top + intel_look.ROWS_PADDING_TOP;
        if (window.row_count == 0) {
            var empty_buffer: [intel_look.TEXT_MAX]u8 = undefined;
            const empty = if (total_count == 0) history_rows.INTEL_EMPTY_TEXT else intel_look.emptyText(&empty_buffer, window.section().range);
            const empty_left = @max(intel_look.PADDING_X, @divTrunc(panel_width - writer.width(empty), 2));
            _ = writer.drawFitted(empty, empty_left, y + row_height, list_look.MUTED, panel_width - empty_left - intel_look.PADDING_X);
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

    /// Its distance pill, system, clear tag and message, any merged count, the hovered row's buttons, then its age.
    fn drawRow(window: *Window, bitmap: *const OverlayBitmap, writer: *Writer, text: RowText, entries: []const history.Entry, row: history_look.Row, index: usize, row_box: Rect, now: clock.Ticks) void {
        const canvas = bitmap.canvas();
        const entry = &entries[row.first_index];
        const is_hovered = window.hovered_row == index;
        if (is_hovered) pixel_buffer.fillBox(canvas, row_box, list_look.ROW_HOVER);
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
        const pill_left = row_box.left + intel_look.PADDING_X;
        const swatch = intel_look.pillSwatch(jumps);
        const pill_top = center_y - @divTrunc(intel_look.PILL_HEIGHT, 2);
        pixel_buffer.fillRoundedBox(canvas, .fromSized(.{
            .left = pill_left,
            .top = pill_top,
            .width = pill_width,
            .height = intel_look.PILL_HEIGHT,
        }), intel_look.PILL_RADIUS, intel_look.faded(swatch.fill, is_old));
        writer.draw(pill_text, pill_left + @divTrunc(pill_width - pill_text_width, 2), small_y, intel_look.faded(swatch.text, is_old));

        var content_right = row_box.right - intel_look.PADDING_X;
        if (window.section().show_timestamp) {
            var time_buffer: [panel_look.TIME_TEXT_MAX]u8 = undefined;
            const time_text = panel_look.relativeTime(&time_buffer, now.elapsedSince(entry.timestamp));
            content_right -= writer.width(time_text);
            writer.draw(time_text, content_right, small_y, intel_look.faded(palette.MUTED, is_old));
            content_right -= intel_look.ROW_GAP;
        }
        if (is_hovered) content_right = drawActions(window, canvas, index, content_right, center_y);
        if (row.count > 1) {
            var merged_buffer: [history_look.COUNT_TEXT_MAX]u8 = undefined;
            const merged = history_look.mergedText(&merged_buffer, row.count);
            content_right -= writer.width(merged);
            writer.draw(merged, content_right, small_y, intel_look.faded(palette.MUTED, is_old));
            content_right -= history_look.TEXT_GAP;
        }

        const parts = partsOf(window, entry);
        const name_y = center_y - @divTrunc(text.name_height, 2);
        var x = pill_left + pill_width + intel_look.ROW_GAP;
        writer.select(text.system_font);
        x += writer.drawFitted(parts.system, x, name_y, intel_look.faded(parts.system_color, is_old), content_right - x) + history_look.TEXT_GAP;
        if (parts.is_clear and x < content_right) {
            writer.select(text.small_font);
            const clear = intel_look.clearSwatch();
            const tag_width = @min(writer.width(intel_look.CLEAR_TEXT) + 2 * intel_look.TAG_PADDING_X, content_right - x);
            pixel_buffer.fillRoundedBox(canvas, .fromSized(.{
                .left = x,
                .top = small_y - 1,
                .width = tag_width,
                .height = small_height + 2,
            }), intel_look.TAG_RADIUS, intel_look.faded(clear.fill, is_old));
            _ = writer.drawFitted(intel_look.CLEAR_TEXT, x + intel_look.TAG_PADDING_X, small_y, intel_look.faded(clear.text, is_old), tag_width - 2 * intel_look.TAG_PADDING_X);
            x += tag_width + history_look.TEXT_GAP;
        }
        if (x >= content_right) return;
        writer.select(text.message_font);
        _ = writer.drawFitted(parts.message, x, name_y, intel_look.faded(palette.TEXT, is_old), content_right - x);
    }

    /// Ending at `right`; returns where they start, less a gap.
    fn drawActions(window: *Window, canvas: pixel_buffer.Canvas, index: usize, right: i32, center_y: i32) i32 {
        var left = right;
        var action_index = ROW_ACTIONS.len;
        while (action_index > 0) {
            action_index -= 1;
            const action = ROW_ACTIONS[action_index];
            left -= intel_look.ACTION_SIZE;
            const action_box: Rect = .fromSized(.{
                .left = left,
                .top = center_y - @divTrunc(intel_look.ACTION_SIZE, 2),
                .width = intel_look.ACTION_SIZE,
                .height = intel_look.ACTION_SIZE,
            });
            window.content.action_boxes[action_index] = action_box;
            const is_lit = window.content.hovered_action == action;
            if (is_lit) pixel_buffer.fillRoundedBox(canvas, action_box, intel_look.ACTION_RADIUS, palette.SURFACE);
            const inset = @divTrunc(intel_look.ACTION_SIZE - glyphs.SIZE, 2);
            glyphs.draw(canvas, actionGlyph(action), action_box.left + inset, action_box.top + inset, if (is_lit) palette.TEXT else palette.MUTED);
            left -= intel_look.ACTION_GAP;
        }
        window.content.action_row = index;
        return left + intel_look.ACTION_GAP - intel_look.ROW_GAP;
    }

    /// The system, in its colour while the panel colours them, and the rest of the message after its distance.
    fn partsOf(window: *const Window, entry: *const history.Entry) RowParts {
        const message = entry.text();
        const is_clear = if (entry.intel) |facts| facts.is_clear else false;
        if (entry.lead) |lead| {
            const system_color = if (window.section().color_system_names) lead.color else palette.TEXT;
            return .{
                .system = message[0..lead.length],
                .system_color = system_color,
                .message = history_look.splitAfterSystem(message[lead.length..]).message,
                .is_clear = is_clear,
            };
        }
        const system = if (entry.system) |index| universe.systemName(index) else "";
        return .{ .system = system, .system_color = palette.TEXT, .message = message, .is_clear = is_clear };
    }
};

/// What a hovered row's buttons do, left to right before its age.
const RowAction = enum { show_on_map, copy_name };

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
    /// Bold.
    system_font: Font,
    message_font: Font,
    small_font: Font,
    /// The message font's height.
    name_height: i32,
};

fn actionGlyph(action: RowAction) glyphs.Glyph {
    return switch (action) {
        .show_on_map => .map,
        .copy_name => .copy,
    };
}
