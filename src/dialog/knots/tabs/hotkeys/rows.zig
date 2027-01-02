//! The Hotkeys tab's fixed hotkeys, drawn from a table: a row for each, a pair's two keys side by side; main thread only.
const std = @import("std");
const ui = @import("ui");
const config = @import("../../../../config.zig");
const session = @import("../../session.zig");
const labels = @import("../../labels.zig");
const style = @import("../../style.zig");
const widgets = @import("../../widgets.zig");
const lang = @import("../../../../lang/lang.zig");
const window_mod = @import("../../window.zig");

const Rect = ui.component.Rect;
const Window = window_mod.Window;

/// The columns of a card's pairs, in Row.pair's order.
const DIRECTIONS = [_][]const u8{ "Backward", "Forward" };
/// What a pair's label and hint keep beside its columns, so they only widen where there's room.
const PAIR_LABEL_WIDTH: f32 = 150;

/// A fixed hotkey setting, or a backward and forward pair, and the hint its row shows.
pub const Row = union(enum) {
    binding: struct { field: []const u8, hint: []const u8 },
    pair: struct { previous: []const u8, next: []const u8, hint: []const u8 },
};

/// The fixed hotkeys on one of the tab's cards.
pub const Card = struct {
    /// English.
    title: []const u8,
    /// Bound for every profile.
    is_global_setting: bool = false,
    rows: []const Row,
};

/// How a card's pairs lay out their two columns; its other hotkeys end where the second does.
const PairColumns = struct {
    /// Around a column's name.
    head_cell: *const ui.Style,
    /// Centres a name over the buttons at the end of its column.
    name: *const ui.Style,
    /// Around a hotkey, wide enough that recording its first key moves nothing where there's room.
    cell: *const ui.Style,

    fn init(window: *Window, context: *ui.Frame) !PairColumns {
        const buttons_width = window.hotkey.buttonsWidth();
        var name_width = buttons_width;
        for (DIRECTIONS) |direction| name_width = @max(name_width, @ceil(try widgets.textWidth(context, lang.text(direction), &style.hotkey_pair_head_text)));
        const inset = @round((name_width - buttons_width) / 2);
        const room = (window.widgets.columnRowRoom() - PAIR_LABEL_WIDTH - style.settings_row.gap.? - style.row_controls.gap.?) / DIRECTIONS.len;
        const width = @max(style.HOTKEY_PAIR_MIN_WIDTH, @min(@ceil(try window.hotkey.recordingWidth(context)) + inset, @floor(room)));
        const head_cell = try context.arena().create(ui.Style);
        head_cell.* = style.hotkey_pair_cell.with(.{ .width = .{ .kind = .fit, .min = width } });
        const cell = try context.arena().create(ui.Style);
        cell.* = head_cell.with(.{ .padding = .init(0, inset, 0, 0) });
        return .{ .head_cell = head_cell, .name = try widgets.withWidth(context, &style.hotkey_pair_name, name_width), .cell = cell };
    }
};

/// Leaves out what has no key while only set hotkeys show.
/// `ref`: session.Ref's get and set for every field in `table`.
pub fn show(window: *Window, context: *ui.Frame, ref: anytype, comptime table: []const Row) !void {
    const columns: PairColumns = try .init(window, context);
    const single_cell: ?*const ui.Style = if (comptime hasPairs(table)) columns.cell else null;
    var has_head = false;
    inline for (table) |row| switch (row) {
        .binding => |entry| if (isShown(window, ref, &.{entry.field})) try binding(window, context, ref, entry.field, entry.hint, single_cell),
        .pair => |entry| if (isShown(window, ref, &.{ entry.previous, entry.next })) {
            if (!has_head) try pairHead(context, .str("knots.hotkeys.pair.head:" ++ entry.previous), columns);
            has_head = true;
            try pair(window, context, ref, entry.previous, entry.next, entry.hint, columns.cell);
        },
    };
}

/// What `card`'s hotkeys are set in.
pub fn settingsOf(window: *Window, comptime card: Card) if (card.is_global_setting) session.Ref(config.Global) else session.Ref(config.Hotkeys) {
    return if (card.is_global_setting) window.session.global() else window.session.profile().child("hotkeys");
}

/// setCount over all of `cards`.
pub fn cardsSetCount(window: *Window, comptime cards: []const Card) usize {
    var count: usize = 0;
    inline for (cards) |card| count += setCount(settingsOf(window, card), card.rows);
    return count;
}

/// How many of `table`'s keys are set, each half of a pair counting once; `ref` has session.Ref's get for every field in it.
pub fn setCount(ref: anytype, comptime table: []const Row) usize {
    var count: usize = 0;
    inline for (table) |row| switch (row) {
        .binding => |entry| count += @intFromBool(isSet(ref, entry.field)),
        .pair => |entry| count += @as(usize, @intFromBool(isSet(ref, entry.previous))) + @intFromBool(isSet(ref, entry.next)),
    };
    return count;
}

/// `ref` has session.Ref's get for `field`, a KeyList.
pub fn isSet(ref: anytype, comptime field: []const u8) bool {
    return !ref.get(field).isEmpty();
}

/// `ref`: as in isSet, for each of `fields`.
fn isShown(window: *const Window, ref: anytype, comptime fields: []const []const u8) bool {
    if (!window.hotkeys.is_set_only) return true;
    inline for (fields) |field| {
        if (isSet(ref, field)) return true;
    }
    return false;
}

fn hasPairs(comptime table: []const Row) bool {
    for (table) |row| switch (row) {
        .binding => {},
        .pair => return true,
    };
    return false;
}

/// `ref`: a session.Ref, whose `field` is a KeyList.
/// `cell`: PairColumns', in a card that has pairs.
fn binding(window: *Window, context: *ui.Frame, ref: anytype, comptime field: []const u8, comptime hint: []const u8, cell: ?*const ui.Style) !void {
    const label = comptime labels.hotkeyLabel(field);
    comptime std.debug.assert(label.half == .none);
    try window.hotkey.describeRow(context, &.{ref.get(field)}, hint);
    const row = try window.widgets.openWrappingBinding(context, .str("knots.hotkeys.binding:" ++ field), label.text);
    const holder: ?Rect = if (cell) |cell_style| .{ .key = .str("knots.hotkeys.cell:" ++ field), .style = cell_style } else null;
    if (holder) |box| _ = try box.open(context);
    try window.hotkey.field(context, ref, field);
    if (holder) |box| try box.close(context);
    try row.close(context);
}

/// The names of the two columns under which every pair in the card has its keys.
fn pairHead(context: *ui.Frame, key: ui.Key, columns: PairColumns) !void {
    const head = Rect{ .key = key, .style = &style.hotkey_pair_head };
    _ = try head.open(context);
    for (DIRECTIONS, 1..) |direction, index| {
        const cell = Rect{ .key = key.indexed(index), .style = columns.head_cell };
        _ = try cell.open(context);
        try widgets.boxedText(context, cell.key.indexed(1), direction, columns.name, &style.hotkey_pair_head_text);
        try cell.close(context);
    }
    try head.close(context);
}

/// `ref`: a session.Ref, whose `previous` and `next` are `config.KeyList`s.
/// `cell_style`: PairColumns' cell.
fn pair(window: *Window, context: *ui.Frame, ref: anytype, comptime previous: []const u8, comptime next: []const u8, comptime hint: []const u8, cell_style: *const ui.Style) !void {
    const label = comptime labels.hotkeyLabel(previous);
    comptime std.debug.assert(label.half == .back and labels.hotkeyLabel(next).half == .forward and std.mem.eql(u8, label.text, labels.hotkeyLabel(next).text));
    try window.hotkey.describeRow(context, &.{ ref.get(previous), ref.get(next) }, hint);
    const row = try window.widgets.openWrappingBinding(context, .str("knots.hotkeys.pair:" ++ previous), label.text);
    window.widgets.splitRowRoom(2);
    inline for (.{ previous, next }, DIRECTIONS) |field, direction| {
        const cell = Rect{ .key = .str("knots.hotkeys.half:" ++ field), .style = cell_style };
        _ = try cell.open(context);
        window.widgets.useRowPart(lang.text(direction));
        try window.hotkey.field(context, ref, field);
        try cell.close(context);
    }
    try row.close(context);
}
