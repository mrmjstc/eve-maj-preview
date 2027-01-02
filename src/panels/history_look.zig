//! The History Panel's sizes, category chips and row text, and the row merging it shares with the intel lists; no I/O.
const std = @import("std");
const window_id = @import("../platform/window_id.zig");
const geometry = @import("../util/geometry.zig");
const notification = @import("../notifications/notification.zig");
const panels = @import("../config/panels.zig");
const types = @import("../config/types.zig");
const notifications_mod = @import("../config/notifications.zig");
const history = @import("../notifications/history.zig");
const glyphs = @import("glyphs.zig");
const intel_look = @import("intel_look.zig");
const list_look = @import("list_look.zig");
const theme_mod = @import("theme.zig");
const color = @import("../util/color.zig");

const Rect = geometry.Rect;
const Theme = theme_mod.Theme;

pub const HEADER_TEXT = "Alerts";
/// Between a row's message, its count and its age.
pub const TEXT_GAP: i32 = 6;
/// The most of a row's text width a long name may take from its message.
pub const NAME_MAX_PERCENT = 50;
/// Fits mergedText's and clientsText's longest results, for any usize.
pub const COUNT_TEXT_MAX = 28;
/// Fits every character a merged row can name, ", " apart.
const NAMES_TEXT_MAX = history.MIN_KEPT * (history.CHARACTER_NAME_MAX + ", ".len);
/// The category glyph, inside its tile where it has one.
pub const TILE_GLYPH_SIZE = 12;
/// The divider between new rows and older ones.
pub const EARLIER_HEIGHT: i32 = 22;
pub const EARLIER_TEXT = "EARLIER";
/// In place of the rows while the category chips hide every alert.
pub const ALL_FILTERED_TEXT = "All alerts filtered";
/// Between the divider's text and its rule.
pub const EARLIER_RULE_GAP: i32 = 8;
/// Between the lines of an expanded row's names.
pub const NAME_LINE_GAP: i32 = 2;
/// Under an expanded row's names.
pub const NAMES_PADDING_BOTTOM: i32 = 4;
/// The most lines an expanded row's names take; the last is cut short.
pub const MAX_NAME_LINES = 4;
/// Inside a merged row's count.
pub const MERGED_PADDING_X: i32 = 4;
pub const CHIP_HEIGHT: i32 = 22;
pub const CHIP_PADDING_X: i32 = 8;
pub const CHIP_DOT_RADIUS: i32 = 3;
/// Between a chip's dot, label and count.
pub const CHIP_TEXT_GAP: i32 = 5;
/// Between chips, across and down.
pub const CHIP_GAP: i32 = 4;
pub const CHIPS_PADDING_TOP: i32 = 8;
pub const CHIPS_PADDING_BOTTOM: i32 = 6;
pub const CHIPS_PADDING_X: i32 = 8;
const TILE_PERCENT = 14;
const CHIP_COUNT_PERCENT = 75;
const DEFAULT_MESSAGE_COLOR = (notifications_mod.Notifications{}).color;

/// The chips, left to right.
pub const CATEGORY_ORDER = [_]notification.Category{ .fleet, .mining, .combat, .navigation, .chat, .general };
pub const CATEGORY_COUNT = CATEGORY_ORDER.len;

/// Where the category chips sit.
pub const ChipLayout = struct {
    /// In CATEGORY_ORDER.
    boxes: [CATEGORY_COUNT]Rect,
    /// Below the bar's divider, where the rows start.
    bottom: i32,

    pub fn categoryAt(self: *const ChipLayout, x: i32, y: i32) ?notification.Category {
        for (self.boxes, CATEGORY_ORDER) |chip, category| {
            if (chip.containsPoint(.{ .x = x, .y = y })) return category;
        }
        return null;
    }
};

/// What follows a stacked row's system: the distance intel's wording puts in brackets after it, and the message.
pub const AfterSystem = struct {
    /// Borrows from the text split; empty for none.
    distance: []const u8,
    /// Borrows from the text split.
    message: []const u8,
};

/// `first_index` and `last_index` are newest-first history indices, equal unless merged.
pub const Row = struct {
    window: window_id.WindowId,
    count: usize,
    first_index: usize,
    last_index: usize,
};

/// Which entries a panel lists.
pub const Filter = union(enum) {
    all,
    /// Those whose category chip is on.
    categories: *const panels.HistoryPanel,
    /// Those this close to the nearest client.
    range: types.IntelRange,

    pub fn allows(self: Filter, entry: *const history.Entry) bool {
        return switch (self) {
            .all => true,
            .categories => |history_settings| showsCategory(history_settings, notification.categoryOf(entry.notification_type)),
            .range => |range| intel_look.isWithin(range, entry.jumps()),
        };
    }
};

pub const BuildOptions = struct {
    filter: Filter = .all,
    merges: bool,
    merge_window_ms: u64,
    max_rows: usize = std.math.maxInt(usize),
};

/// The characters a merged row stands for, each once, ", " apart; newest first.
pub const Names = struct {
    buffer: [NAMES_TEXT_MAX]u8 = undefined,
    length: usize = 0,
    count: usize = 0,
    /// Borrows from the entries; the one name while `count` is 1.
    only: []const u8 = "",

    pub fn text(self: *const Names) []const u8 {
        return self.buffer[0..self.length];
    }
};

/// Rows grow with the font as the client list's do.
pub fn rowHeight(theme: *const Theme, history_settings: *const panels.HistoryPanel) i32 {
    return list_look.rowHeight(theme, history_settings.font_size);
}

/// A chip's width round its label and count, each `*_width` wide.
pub fn chipWidth(label_width: i32, count_width: i32) i32 {
    return 2 * CHIP_PADDING_X + 2 * CHIP_DOT_RADIUS + CHIP_TEXT_GAP + label_width + CHIP_TEXT_GAP + count_width;
}

/// `widths` are each chip's, in CATEGORY_ORDER; they wrap onto more lines as `panel_width` needs.
pub fn layOutChips(widths: [CATEGORY_COUNT]i32, panel_width: i32, top: i32) ChipLayout {
    var layout: ChipLayout = undefined;
    const right = panel_width - CHIPS_PADDING_X;
    var x = CHIPS_PADDING_X;
    var y = top + CHIPS_PADDING_TOP;
    for (widths, &layout.boxes) |width, *chip| {
        if (x > CHIPS_PADDING_X and x + width > right) {
            x = CHIPS_PADDING_X;
            y += CHIP_HEIGHT + CHIP_GAP;
        }
        chip.* = .fromSized(.{ .left = x, .top = y, .width = width, .height = CHIP_HEIGHT });
        x += width + CHIP_GAP;
    }
    layout.bottom = y + CHIP_HEIGHT + CHIPS_PADDING_BOTTOM + 1;
    return layout;
}

pub fn categoryLabel(category: notification.Category) []const u8 {
    return switch (category) {
        .fleet => "Fleet",
        .mining => "Mining",
        .combat => "Combat",
        .navigation => "Nav",
        .chat => "Chat",
        .general => "General",
    };
}

/// A chip's dot and a row's glyph; hues kept clear of style.ACCENT_PRESETS, so no category reads as the accent.
pub fn categoryColor(theme: *const Theme, category: notification.Category) u32 {
    return switch (category) {
        .fleet => 0xFF8B91E4,
        .mining => 0xFFC7CE64,
        .combat => 0xFFE0676F,
        .navigation => 0xFFD590D4,
        .chat => 0xFF80C775,
        .general => theme.colors.secondary,
    };
}

pub fn categoryGlyph(category: notification.Category) glyphs.Glyph {
    return switch (category) {
        .fleet => .group,
        .mining => .ore,
        .combat => .crosshair,
        .navigation => .arrow_right,
        .chat => .speech,
        .general => .bell,
    };
}

/// Behind a row's glyph.
pub fn tileColor(theme: *const Theme, category: notification.Category) u32 {
    return color.mix(categoryColor(theme, category), theme.colors.background, TILE_PERCENT);
}

/// A chip's count, a little fainter than its label in `label_color` on `background`.
pub fn chipCountColor(label_color: u32, background: u32) u32 {
    return color.mix(label_color, background, CHIP_COUNT_PERCENT);
}

pub fn isCategoryEnabled(history_settings: *const panels.HistoryPanel, category: notification.Category) bool {
    return switch (category) {
        .fleet => history_settings.show_fleet,
        .mining => history_settings.show_mining,
        .combat => history_settings.show_combat,
        .navigation => history_settings.show_navigation,
        .chat => history_settings.show_chat,
        .general => history_settings.show_general,
    };
}

/// With the chips hidden every category shows, so none is dropped by a filter the user can't see or change.
pub fn showsCategory(history_settings: *const panels.HistoryPanel, category: notification.Category) bool {
    if (!history_settings.show_category_filters) return true;
    return isCategoryEnabled(history_settings, category);
}

/// The type's own text colour, else the notifications' own, or the theme's while nobody has picked one.
pub fn messageColor(theme: *const Theme, notifications: *const notifications_mod.Notifications, notification_type: notification.Kind) u32 {
    return notifications.alertFor(notification_type).text_color orelse theme.unlessDefault(notifications.color, DEFAULT_MESSAGE_COLOR, .text);
}

/// A merged row's count.
pub fn mergedText(buffer: *[COUNT_TEXT_MAX]u8, count: usize) []const u8 {
    return std.mem.print(buffer, "\u{00D7}{d}", .{count}) catch unreachable;
}

/// A merged row's name, when more than one character shares it.
pub fn clientsText(buffer: *[COUNT_TEXT_MAX]u8, count: usize) []const u8 {
    return std.mem.print(buffer, "{d} clients", .{count}) catch unreachable;
}

/// `text` is what follows the system's name, as in "(3 jumps): 5 hostiles".
pub fn splitAfterSystem(text: []const u8) AfterSystem {
    var rest = std.mem.trimStart(u8, text, " ");
    var distance: []const u8 = "";
    if (std.mem.startsWith(u8, rest, "(")) {
        if (std.mem.findScalar(u8, rest, ')')) |close| {
            distance = rest[1..close];
            rest = rest[close + 1 ..];
        }
    }
    return .{ .distance = distance, .message = std.mem.trimStart(u8, rest, ": ") };
}

/// From a panel's merge_enabled and merge_window_sec.
pub fn buildOptions(merges: bool, merge_window_sec: i32, filter: Filter) BuildOptions {
    return .{ .filter = filter, .merges = merges, .merge_window_ms = @as(u64, @intCast(@max(0, merge_window_sec))) * std.time.ms_per_s };
}

/// Replaces `rows` with one for each entry listed, merging repeats.
pub fn build(allocator: std.mem.Allocator, rows: *std.ArrayList(Row), entries: []const history.Entry, options: BuildOptions) !void {
    rows.clearRetainingCapacity();
    for (entries, 0..) |*entry, i| {
        if (!options.filter.allows(entry)) continue;

        if (options.merges and rows.items.len > 0) {
            const row = &rows.items[rows.items.len - 1];
            const previous = &entries[row.last_index];
            if (previous.notification_type == entry.notification_type and
                std.mem.eql(u8, previous.text(), entry.text()) and
                previous.timestamp.elapsedSince(entry.timestamp) <= options.merge_window_ms)
            {
                row.count += 1;
                row.last_index = i;
                continue;
            }
        }

        if (rows.items.len >= options.max_rows) break;
        try rows.append(allocator, .{ .window = entry.source_window, .count = 1, .first_index = i, .last_index = i });
    }
}

/// The distinct characters of `row`'s entries, of which there may be history.MIN_KEPT at most, as in the History Panel.
pub fn mergedNames(entries: []const history.Entry, row: Row) Names {
    var names: Names = .{};
    const first = &entries[row.first_index];
    for (entries[row.first_index .. row.last_index + 1]) |*entry| {
        if (entry.notification_type != first.notification_type or !std.mem.eql(u8, entry.text(), first.text())) continue;
        const name = entry.characterName();
        if (containsName(names.text(), name)) continue;
        const separator = if (names.length == 0) "" else ", ";
        @memcpy(names.buffer[names.length..][0..separator.len], separator);
        names.length += separator.len;
        @memcpy(names.buffer[names.length..][0..name.len], name);
        names.length += name.len;
        names.count += 1;
        if (names.count == 1) names.only = name;
    }
    return names;
}

/// Whole names only, in a ", " list.
fn containsName(names: []const u8, name: []const u8) bool {
    var parts = std.mem.splitSequence(u8, names, ", ");
    while (parts.next()) |part| {
        if (std.mem.eql(u8, part, name)) return true;
    }
    return false;
}

const testing = std.testing;

/// Its window ID is made up.
fn testEntry(notification_type: notification.Kind, character_name: []const u8, text: []const u8, timestamp_ms: u64) history.Entry {
    var entry: history.Entry = .{ .source_window = .fromInt(1), .notification_type = notification_type, .timestamp = .{ .ms = timestamp_ms } };
    @memcpy(entry.character_name_buffer[0..character_name.len], character_name);
    entry.character_name_length = @intCast(character_name.len);
    @memcpy(entry.text_buffer[0..text.len], text);
    entry.text_length = @intCast(text.len);
    return entry;
}

test "repeats within the merge window merge into one row, and an older one starts its own" {
    const entries = [_]history.Entry{
        testEntry(.taking_damage, "Alpha", "Under fire", 10_000),
        testEntry(.taking_damage, "Beta", "Under fire", 9_000),
        testEntry(.taking_damage, "Gamma", "Under fire", 1_000),
    };
    var rows: std.ArrayList(Row) = .empty;
    defer rows.deinit(testing.allocator);
    try build(testing.allocator, &rows, &entries, .{ .merges = true, .merge_window_ms = 5_000 });
    try testing.expectEqual(2, rows.items.len);
    try testing.expectEqual(2, rows.items[0].count);
    try testing.expectEqual(1, rows.items[0].last_index);
    try testing.expectEqual(2, rows.items[1].first_index);
}

test "a filtered-out category is left out, and the rows stop at max_rows" {
    const entries = [_]history.Entry{
        testEntry(.mining_idle, "Alpha", "Idle", 3_000),
        testEntry(.taking_damage, "Alpha", "Under fire", 2_000),
        testEntry(.docking, "Alpha", "Docked", 1_000),
    };
    var filter: panels.HistoryPanel = .{};
    filter.show_category_filters = true;
    filter.show_mining = false;
    var rows: std.ArrayList(Row) = .empty;
    defer rows.deinit(testing.allocator);
    try build(testing.allocator, &rows, &entries, .{ .filter = .{ .categories = &filter }, .merges = false, .merge_window_ms = 0, .max_rows = 1 });
    try testing.expectEqual(1, rows.items.len);
    try testing.expectEqual(1, rows.items[0].first_index);
}

test "a range leaves out the reports past it, and what was listed before is replaced" {
    var entries: [3]history.Entry = @splat(testEntry(.chat_intel, "Alpha", "Jita: gang", 1_000));
    for (&entries, [_]?u8{ 9, 3, null }) |*entry, jumps| entry.intel = .{ .jumps = jumps, .is_clear = false };
    var rows: std.ArrayList(Row) = .empty;
    defer rows.deinit(testing.allocator);
    try build(testing.allocator, &rows, &entries, .{ .merges = false, .merge_window_ms = 0 });
    try testing.expectEqual(3, rows.items.len);
    try build(testing.allocator, &rows, &entries, .{ .filter = .{ .range = .five_jumps }, .merges = false, .merge_window_ms = 0 });
    try testing.expectEqual(1, rows.items.len);
    try testing.expectEqual(1, rows.items[0].first_index);
}

test "a merged row names each character once, newest first" {
    const entries = [_]history.Entry{
        testEntry(.taking_damage, "Alpha", "Under fire", 3_000),
        testEntry(.taking_damage, "Beta", "Under fire", 2_000),
        testEntry(.taking_damage, "Alpha", "Under fire", 1_000),
    };
    const names = mergedNames(&entries, .{ .window = .fromInt(1), .count = 3, .first_index = 0, .last_index = 2 });
    try testing.expectEqualStrings("Alpha, Beta", names.text());
    try testing.expectEqual(2, names.count);
}

test "a merged row names and counts every character, however long their names" {
    var entries: [history.MIN_KEPT]history.Entry = undefined;
    for (&entries, 0..) |*entry, i| {
        var name: [history.CHARACTER_NAME_MAX]u8 = @splat('x');
        name[0] = @intCast('0' + i);
        entry.* = testEntry(.taking_damage, &name, "Under fire", 1_000);
    }
    const names = mergedNames(&entries, .{ .window = .fromInt(1), .count = entries.len, .first_index = 0, .last_index = entries.len - 1 });
    try testing.expectEqual(history.MIN_KEPT, names.count);
}

test "layOutChips keeps chips on one line while they fit, then wraps" {
    const widths: [CATEGORY_COUNT]i32 = @splat(60);
    const wide = layOutChips(widths, 1000, 34);
    try testing.expectEqual(wide.boxes[0].top, wide.boxes[CATEGORY_COUNT - 1].top);
    const narrow = layOutChips(widths, 200, 34);
    try testing.expect(narrow.boxes[CATEGORY_COUNT - 1].top > narrow.boxes[0].top);
    try testing.expect(narrow.bottom > wide.bottom);
    for (narrow.boxes) |chip| try testing.expect(chip.right <= 200);
}

test "categoryAt finds the chip under the cursor and misses the gaps" {
    const widths: [CATEGORY_COUNT]i32 = @splat(60);
    const layout = layOutChips(widths, 1000, 34);
    const first = layout.boxes[0];
    try testing.expectEqual(.fleet, layout.categoryAt(first.left, first.top));
    try testing.expectEqual(null, layout.categoryAt(first.right, first.top));
}

test "showsCategory ignores the filters while their chips are hidden" {
    var history_settings: panels.HistoryPanel = .{ .show_mining = false };
    try testing.expect(!showsCategory(&history_settings, .mining));
    history_settings.show_category_filters = false;
    try testing.expect(showsCategory(&history_settings, .mining));
}

test "mergedText marks the count with a multiplication sign" {
    var buffer: [COUNT_TEXT_MAX]u8 = undefined;
    try testing.expectEqualStrings("\u{00D7}10", mergedText(&buffer, 10));
}

test "splitAfterSystem takes the bracketed distance out of the message" {
    const split = splitAfterSystem("(3 jumps): 5 hostiles on gate");
    try testing.expectEqualStrings("3 jumps", split.distance);
    try testing.expectEqualStrings("5 hostiles on gate", split.message);
}

test "splitAfterSystem leaves a bare report with no message, and a nearby one with no distance" {
    const bare = splitAfterSystem("(1 jump)");
    try testing.expectEqualStrings("1 jump", bare.distance);
    try testing.expectEqualStrings("", bare.message);
    const here = splitAfterSystem(": neut in local");
    try testing.expectEqualStrings("", here.distance);
    try testing.expectEqualStrings("neut in local", here.message);
}
